import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'jav_code_meta.dart';
import 'whos_json_index.dart';

/// 女优库索引数据的外置落点（K-5 三端 data 标准件，凡人现行路
/// 即标准——2026-12-04 对表钉死，本线照此实现不自创）：
///
/// - 落点钉死 `<appSupport>/apk_plugins/<pluginId>/data/`＋同级
///   `data_manifest.json`（逐文件 sha256 登记）；
/// - 只认规范名白名单（[knownFileNames]）：包里同名文件才落，
///   认不出的名字不落盘、回执点名；
/// - 加载器每次读都复算 sha256 与登记对不上即视为没有（回
///   内置资产兜底）——落盘文件被改坏不会喂出脏索引；
/// - 装/卸后失效三加载器缓存（新数据立刻被读到、卸后立刻回
///   内置），与「装完读出计数」验收同链。
///
/// 消费面只有三加载器（WhosJsonIndex/JavCodeMeta/统一分类）：
/// 它们先问 [readFileBytes]，拿到已验明的字节才解码，拿不到
/// 走各自的内置资产路——外置优先、内置兜底。
class ActressIndexDataStore {
  ActressIndexDataStore._();

  /// 索引包在本线的 pluginId（白名单口径与凡人 K-5 同名）。
  static const String indexPluginId = 'com.fanren.plugin.data.actress_index';

  /// 规范文件名全集（与仓库索引包载荷、内置资产一一对应）。
  static const List<String> knownFileNames = [
    'whos_video_catalog.txt.gz',
    'whos_actress_map.txt.gz',
    'jav_code_meta.txt.gz',
    'unified_video_categories.json',
  ];

  /// 包内载荷名 → 规范名：仓库里索引文件历史上以 `.txtgz`
  /// 后缀登记（资产改名口径），包内名与规范名都认。
  static String? canonicalNameOf(String payloadName) {
    final name = payloadName.split('/').last.trim();
    if (knownFileNames.contains(name)) return name;
    if (name.endsWith('.txtgz')) {
      final gz = '${name.substring(0, name.length - '.txtgz'.length)}.txt.gz';
      if (knownFileNames.contains(gz)) return gz;
    }
    return null;
  }

  /// 测试钩子：替换 appSupport 根目录。
  static Directory? supportDirectoryForTest;

  static Map<String, String>? _manifestCache;
  static String? _manifestPluginId;

  static Future<Directory> _dataDir(String pluginId) async {
    final support =
        supportDirectoryForTest ?? await getApplicationSupportDirectory();
    return Directory('${support.path}/apk_plugins/$pluginId/data');
  }

  static Future<File> _manifestFile(String pluginId) async {
    final support =
        supportDirectoryForTest ?? await getApplicationSupportDirectory();
    return File('${support.path}/apk_plugins/$pluginId/data_manifest.json');
  }

  /// 落盘一批索引文件（市场 data 通道与模块数据通道共用同一
  /// 落点函数＝同链）。返回 (已落规范名, 认不出的原名)。
  static Future<({List<String> installed, List<String> unknownNames})>
      installFiles({
    required String pluginId,
    required Map<String, List<int>> files,
  }) async {
    final installed = <String>[];
    final unknown = <String>[];
    final byCanonical = <String, List<int>>{};
    for (final entry in files.entries) {
      final canonical = canonicalNameOf(entry.key);
      if (canonical == null) {
        unknown.add(entry.key);
      } else {
        byCanonical[canonical] = entry.value;
      }
    }
    if (byCanonical.isNotEmpty) {
      final dir = await _dataDir(pluginId);
      await dir.create(recursive: true);
      final hashes = <String, String>{};
      for (final entry in byCanonical.entries) {
        await File('${dir.path}/${entry.key}')
            .writeAsBytes(entry.value, flush: true);
        hashes[entry.key] = sha256.convert(entry.value).toString();
        installed.add(entry.key);
      }
      final manifestFile = await _manifestFile(pluginId);
      await manifestFile.writeAsString(
        jsonEncode({'pluginId': pluginId, 'files': hashes}),
        flush: true,
      );
      _manifestCache = hashes;
      _manifestPluginId = pluginId;
      invalidateLoaderCaches();
    }
    return (installed: installed, unknownNames: unknown);
  }

  static Future<Map<String, String>> _manifest(String pluginId) async {
    if (_manifestCache != null && _manifestPluginId == pluginId) {
      return _manifestCache!;
    }
    try {
      final file = await _manifestFile(pluginId);
      if (!await file.exists()) return const {};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return const {};
      final files = decoded['files'];
      if (files is! Map) return const {};
      final result = <String, String>{
        for (final e in files.entries) '${e.key}': '${e.value}',
      };
      _manifestCache = result;
      _manifestPluginId = pluginId;
      return result;
    } catch (_) {
      return const {};
    }
  }

  /// 读一个索引文件的外置字节：登记在账＋文件在盘＋**每次读
  /// 复算 sha256 与登记一致**才返回；任一不满足返回 null
  /// （加载器走内置兜底）。[pluginId] 缺省为索引包标准 id。
  static Future<Uint8List?> readFileBytes(
    String canonicalName, {
    String pluginId = indexPluginId,
  }) async {
    try {
      final manifest = await _manifest(pluginId);
      final expected = manifest[canonicalName];
      if (expected == null) return null;
      final dir = await _dataDir(pluginId);
      final file = File('${dir.path}/$canonicalName');
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (sha256.convert(bytes).toString() != expected) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// 卸载数据包落点：删整包目录＋失效清单缓存与三加载器
  /// 缓存。返回是否真删掉了落点。
  static Future<bool> uninstall(String pluginId) async {
    var removed = false;
    try {
      final support =
          supportDirectoryForTest ?? await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/apk_plugins/$pluginId');
      if (await dir.exists()) {
        await dir.delete(recursive: true);
        removed = true;
      }
    } catch (_) {
      // 删不掉不假报成功：落点还在就如实返回 false。
    }
    if (_manifestPluginId == pluginId) {
      _manifestCache = null;
      _manifestPluginId = null;
    }
    if (removed) invalidateLoaderCaches();
    return removed;
  }

  /// 装/卸后让加载器丢掉已建索引，下次读走新落点/内置兜底。
  /// （统一分类加载器本线无缓存、每次现读，不在此列。）
  static void invalidateLoaderCaches() {
    WhosJsonIndex.invalidateCache();
    JavCodeMeta.invalidateCache();
  }

  /// 测试钩子：清本 store 的清单缓存。
  static void resetForTest() {
    _manifestCache = null;
    _manifestPluginId = null;
    supportDirectoryForTest = null;
  }
}
