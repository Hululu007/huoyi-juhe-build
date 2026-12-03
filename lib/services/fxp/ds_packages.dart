import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

/// 鸿蒙（DS）原生条目的包级工具（DS 插件支持第一批 DS-1/2/3）：
/// md5 校验口径、直播配置 JSON 解析、游戏资源包解压落盘。
/// 全部是可单测的纯函数 / 本地 IO，不碰平台通道——市场分发在
/// PluginMarketStore 里拿这些结果办事。

/// DS 条目的完整性校验口径（实证定版）：
/// - DS 登记格式只有 md5：条目带 md5 时 **md5 是硬关**，不符拒装。
/// - size 只作辅核：索引里的 size 字段实证有误（j2me-games 索引
///   size 16977345、真包 16991420，md5 却逐字一致）——md5 已对上
///   时 size 不符不拦；没有 md5 可验时才用 size 兜底把关。
/// 返回 null = 通过；返回字符串 = 拒装原因（中文，给人看）。
String? verifyDsPackageIntegrity(
  List<int> bytes, {
  required String md5Hex,
  required int size,
}) {
  final expectedMd5 = md5Hex.trim().toLowerCase();
  if (expectedMd5.isNotEmpty) {
    final digest = md5.convert(bytes).toString();
    if (digest != expectedMd5) return '文件校验没通过（MD5 不符），已放弃安装';
    return null;
  }
  if (size > 0 && bytes.length != size) {
    return '文件校验没通过（大小不符），已放弃安装';
  }
  return null;
}

/// DS 直播配置里的一条订阅（`{"lives":[{name,url,epg,ua}]}`）。
/// [ua] 本树订阅模型没有对应位，解析出来只为登记在案，落订阅时
/// 丢弃（见 DS_PLUGINS_L1 报告）。
class DsLiveEntry {
  const DsLiveEntry({
    required this.name,
    required this.url,
    this.epg = '',
    this.ua = '',
  });

  final String name;
  final String url;
  final String epg;
  final String ua;
}

/// 解析 DS 直播配置 JSON。格式不对 / 没有可用条目抛
/// FormatException（中文原因，调用方原样给用户看）。
List<DsLiveEntry> parseDsLiveConfig(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    throw const FormatException('直播配置不是合法的 JSON');
  }
  if (decoded is! Map) {
    throw const FormatException('直播配置格式不对（顶层不是对象）');
  }
  final rows = decoded['lives'];
  if (rows is! List) {
    throw const FormatException('直播配置里没有 lives 列表');
  }
  final entries = <DsLiveEntry>[];
  for (final row in rows) {
    if (row is! Map) continue;
    final url = '${row['url'] ?? ''}'.trim();
    if (url.isEmpty) continue;
    entries.add(
      DsLiveEntry(
        name: '${row['name'] ?? ''}'.trim(),
        url: url,
        epg: '${row['epg'] ?? ''}'.trim(),
        ua: '${row['ua'] ?? ''}'.trim(),
      ),
    );
  }
  if (entries.isEmpty) {
    throw const FormatException('直播配置里没有可用的订阅地址');
  }
  return entries;
}

/// 资源包解压结果：落盘文件数 + 顶层相对目录（卸载按它删）。
class DsResourceExtractResult {
  const DsResourceExtractResult({
    required this.fileCount,
    required this.topDirs,
    required this.manifestName,
  });

  final int fileCount;

  /// 落盘的顶层相对目录（如 `game/nes`、`game/j2me`），相对
  /// dsplayer 根目录；卸载时整目录删。
  final List<String> topDirs;

  /// source.json 改名留底后的文件名（`source-<包id>.json`），
  /// 落在 dsplayer 根目录下；卸载时一并删。
  final String manifestName;
}

/// 把路径按 `/` 切段后逐段查穿越：绝对路径、盘符、`..` 段一律
/// 拒。返回规范化后的相对段列表；不合法返回 null。
List<String>? safeZipSegments(String rawName) {
  var name = rawName.replaceAll('\\', '/');
  while (name.startsWith('/')) {
    name = name.substring(1);
  }
  if (name.isEmpty) return const [];
  if (RegExp(r'^[a-zA-Z]:').hasMatch(name)) return null;
  final segments = <String>[];
  for (final part in name.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') return null;
    segments.add(part);
  }
  return segments;
}

/// 解压 DS 游戏资源包到 [dsplayerRoot]（共享目录下的 dsplayer/
/// 根）：包内相对树原样落（`game/nes/**` → `<root>/game/nes/**`），
/// 根下的 source.json 改名 `source-<pluginId>.json` 留底（两包同
/// 名清单不互伤、卸载能精确清）。任何一条目路径穿越 → 整包拒收
/// （先全量校验再落盘，不落一半）。
Future<DsResourceExtractResult> extractDsResourcePack(
  List<int> bytes,
  Directory dsplayerRoot, {
  required String pluginId,
}) async {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes, verify: true);
  } catch (_) {
    throw const FormatException('资源包解压失败（不是合法的 zip 包）');
  }
  // 第一遍只校验路径与清单，一条不对整包不落。
  final planned = <(ArchiveFile file, List<String> segments)>[];
  var hasManifest = false;
  for (final file in archive) {
    final segments = safeZipSegments(file.name);
    if (segments == null) {
      throw FormatException('资源包里有不安全的路径（${file.name}），已拒收');
    }
    if (segments.isEmpty) continue;
    if (segments.length == 1 && segments.single == 'source.json') {
      hasManifest = true;
    }
    planned.add((file, segments));
  }
  if (!hasManifest) {
    throw const FormatException('资源包里没有 source.json 清单，已拒收');
  }
  final manifestName = 'source-$pluginId.json';
  final topDirs = <String>{};
  var fileCount = 0;
  for (final (file, segments) in planned) {
    if (!file.isFile) continue;
    final isManifest = segments.length == 1 && segments.single == 'source.json';
    final relSegments = isManifest ? [manifestName] : segments;
    if (!isManifest && segments.length >= 2) {
      topDirs.add(segments.take(2).join('/'));
    }
    final target = File(
      '${dsplayerRoot.path}/${relSegments.join('/')}',
    );
    await target.parent.create(recursive: true);
    await target.writeAsBytes(file.content as List<int>);
    if (!isManifest) fileCount++;
  }
  return DsResourceExtractResult(
    fileCount: fileCount,
    topDirs: topDirs.toList()..sort(),
    manifestName: manifestName,
  );
}
