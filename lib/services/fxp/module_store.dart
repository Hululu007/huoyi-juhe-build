import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../utils/json_utils.dart';
import '../py_bridge.dart';
import 'fxp_package.dart';

/// 模块包消费端（统一市场段二·演员库模块化，用户 2026-12-04
/// 08:51 定版：演员库在共享市场定为模块包，标准件＝鸿蒙现行
/// actress 模块包，契约见《REPORT_ACTRESS_MODULE_STANDARD》）。
///
/// 本线原先只有格式层认 module 载荷、没有任何消费端：模块包在
/// 市场里恒红点。本文件按标准件契约补齐消费端（本线装载面是
/// 市场 store、无独立装载器，契约按等价面映射）：
///
/// - C-03 装前验明：落盘前解 module.json 按 moduleId 分流验明
///   （actress 走 [parseActressModuleDescriptor]＋描述 id 与包头
///   声明一致，不一致整包拒）；actress 的 py 源装时逐个过
///   PyBridge.validate（桥可用且验不过＝整包拒，不留装完假活；
///   桥不可用时无法验、照装，运行时再验）。
/// - C-05/C-06 落盘与账：文件先写 `<包目录>.staging/module/`，
///   installed.json 在 staging 内写齐后整目录改名就位；账字段
///   与标准件同形（pluginId/name/version/installedAt/stations/
///   lives/hikers/modules/idjPlugins），模块行＝{moduleId, name,
///   files[]}（name 取 module.json）。包目录根＝
///   `<appSupport>/fxp_plugins/<pluginId>/`。
/// - C-08/C-09/C-10 卸载与对账：管理器不自建账，只消费落盘账
///   折算（[reload] 扫盘重建）；记录消失即注销激活。
/// - C-11 actress 激活：源表 py 逐个登记模块域路径表，key＝
///   `actressmod_<文件主名净化>`，**不进站点表、不进扫描目录**；
///   描述读不出时降级用账内 files 的 py/*.py 段（页面不崩）。
/// - C-12 数据文件：[readDataFile] 读 `<包目录>/module/<relPath>`。
///
/// 露出面差异（标准件 C-13 不照搬，已在段二报告登记）：本线
/// 女优库页面是内置常驻功能，模块包在本线是源/数据载体而非
/// 导航激活钥匙。

/// module.json 里的一条模块源（py 蜘蛛文件 + 展示名）。
class ActressModuleSource {
  const ActressModuleSource({
    required this.file,
    required this.name,
    this.homeUrl = '',
  });

  /// py 文件（相对 module/ 子目录，如 py/missav.py）。
  final String file;
  final String name;
  final String homeUrl;

  /// py 运行时取文件用的 key：`actressmod_<文件主名净化>`
  /// （与标准件 C-11 同规）。
  String get pyKey => ActressModuleStore.pyKeyForFile(file);
}

/// module.json 描述（actress 模块包自带清单的内存形态）。
class ActressModuleDescriptor {
  const ActressModuleDescriptor({
    required this.id,
    required this.name,
    required this.sources,
    this.dataFiles = const [],
  });

  final String id;
  final String name;
  final List<ActressModuleSource> sources;

  /// 数据文件表（相对 module/ 子目录，如 data/categories.json）。
  final List<String> dataFiles;
}

/// 解析 module.json（纯函数，与标准件 parseActressModuleDescriptor
/// 同口径）：骨架不对（id 缺失/sources 不是列表/源行缺 file）
/// 返回 null——装载前先验（坏清单整包拒装），管理器读盘时再
/// 解析一遍，读不出按「已装但描述缺失」降级。
ActressModuleDescriptor? parseActressModuleDescriptor(String text) {
  final map = JsonUtils.parseMap(text);
  if (map == null) return null;
  final id = '${map['id'] ?? ''}'.trim();
  if (id.isEmpty) return null;
  final rawSources = map['sources'];
  if (rawSources is! List) return null;
  final sources = <ActressModuleSource>[];
  for (final raw in rawSources) {
    if (raw is! Map) return null;
    final file = '${raw['file'] ?? ''}'.trim();
    if (file.isEmpty) return null;
    sources.add(
      ActressModuleSource(
        file: file,
        name: '${raw['name'] ?? file}'.trim(),
        homeUrl: '${raw['homeUrl'] ?? ''}'.trim(),
      ),
    );
  }
  final rawData = map['data'];
  return ActressModuleDescriptor(
    id: id,
    name: '${map['name'] ?? id}'.trim(),
    sources: sources,
    dataFiles: [
      if (rawData is List)
        for (final item in rawData)
          if ('$item'.trim().isNotEmpty) '$item'.trim(),
    ],
  );
}

/// 落盘账折算出的一份模块记录（纯数据，管理器消费口径）。
class FxpModuleRecord {
  const FxpModuleRecord({
    required this.pluginId,
    required this.moduleId,
    required this.name,
    required this.version,
    required this.dirPath,
    required this.files,
  });

  /// 来源插件包 id（卸载/对账凭据）。
  final String pluginId;

  /// 模块 id（决定哪套预埋页面/消费面认领）。
  final String moduleId;

  /// 模块展示名（module.json 的 name）。
  final String name;

  /// 包版本。
  final String version;

  /// 包落盘目录绝对路径（模块文件在其 module/ 子目录下）。
  final String dirPath;

  /// 模块载荷文件名表（相对 module/ 子目录，可带子路径）。
  final List<String> files;
}

/// 模块包消费端：落盘账＋actress 管理器折算面。
class ActressModuleStore {
  ActressModuleStore({Future<Directory> Function()? supportDirectory})
      : _supportDirectory = supportDirectory;

  static final ActressModuleStore instance = ActressModuleStore();

  final Future<Directory> Function()? _supportDirectory;

  /// 测试注入：py 蜘蛛校验器（缺省 PyBridge.validate）。
  @visibleForTesting
  static Future<PyValidation?> Function(String source)? pyValidatorForTest;

  List<FxpModuleRecord> _records = const [];
  bool _loaded = false;

  /// actress 模块当前记录（多份同 id 只认第一份，标准件同口径）。
  FxpModuleRecord? get actressRecord {
    for (final record in _records) {
      if (record.moduleId == 'actress') return record;
    }
    return null;
  }

  bool get actressInstalled => actressRecord != null;

  List<FxpModuleRecord> get records => _records;

  Future<Directory> _root() async {
    final support = await (_supportDirectory?.call() ??
        getApplicationSupportDirectory());
    final root = Directory('${support.path}/fxp_plugins');
    await root.create(recursive: true);
    return root;
  }

  /// pyKey 规则（标准件 C-11）：`actressmod_<文件主名>`，主名取
  /// basename 去扩展名，非 [A-Za-z0-9_] 字符折成 _。
  static String pyKeyForFile(String file) {
    var base = file.split('/').last;
    final dot = base.lastIndexOf('.');
    if (dot > 0) base = base.substring(0, dot);
    final cleaned = base.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
    return 'actressmod_$cleaned';
  }

  /// 扫盘重建账（C-06/C-09）：读每个包目录内的 installed.json，
  /// 只认带 modules 行的账；目录被外部删掉的记录自然消失。
  Future<List<FxpModuleRecord>> reload() async {
    final root = await _root();
    final records = <FxpModuleRecord>[];
    if (await root.exists()) {
      final dirs = await root
          .list()
          .where((entity) => entity is Directory)
          .cast<Directory>()
          .toList();
      dirs.sort((a, b) => a.path.compareTo(b.path));
      for (final dir in dirs) {
        final record = await _readRecord(dir);
        if (record != null) records.add(record);
      }
    }
    records.sort((a, b) => a.pluginId.compareTo(b.pluginId));
    _records = records;
    _loaded = true;
    return _records;
  }

  Future<FxpModuleRecord?> _readRecord(Directory dir) async {
    try {
      final file = File('${dir.path}/installed.json');
      if (!await file.exists()) return null;
      final decoded = JsonUtils.parseMap(await file.readAsString());
      if (decoded == null) return null;
      final modules = decoded['modules'];
      if (modules is! List || modules.isEmpty) return null;
      final first = modules.first;
      if (first is! Map) return null;
      final moduleId = '${first['moduleId'] ?? ''}'.trim();
      if (moduleId.isEmpty) return null;
      return FxpModuleRecord(
        pluginId: '${decoded['pluginId'] ?? ''}'.trim(),
        moduleId: moduleId,
        name: '${first['name'] ?? moduleId}'.trim(),
        version: '${decoded['version'] ?? ''}'.trim(),
        dirPath: dir.path,
        files: [
          for (final item in first['files'] as List? ?? const [])
            if ('$item'.trim().isNotEmpty) '$item'.trim(),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _ensureLoaded() async {
    if (!_loaded) await reload();
  }

  /// 安装一个模块包（市场分发调用）：验明 → staging 落盘 →
  /// 改名就位 → 重建账。验明不过抛 FormatException（中文原因，
  /// 与格式层同口径），旧版目录与旧账不动。
  Future<FxpModuleRecord> installModule({
    required FxpManifest manifest,
    required Map<String, List<int>> files,
    String packageSha256 = '',
  }) async {
    final moduleId = manifest.moduleId;
    final moduleJsonBytes = files['$fxpModuleDir/module.json'];
    if (moduleJsonBytes == null) {
      throw const FormatException('模块包缺少 module.json 清单');
    }
    final moduleJsonText = utf8.decode(moduleJsonBytes);
    // C-03 装前验明（按 moduleId 分流）。
    String moduleName;
    ActressModuleDescriptor? actressDescriptor;
    if (moduleId == 'actress') {
      actressDescriptor = parseActressModuleDescriptor(moduleJsonText);
      if (actressDescriptor == null) {
        throw const FormatException('模块包的 module.json 清单读不出来');
      }
      if (actressDescriptor.id != moduleId) {
        throw FormatException(
            '模块清单 id（${actressDescriptor.id}）与包头声明（$moduleId）对不上');
      }
      moduleName = actressDescriptor.name;
      // py 源逐个验（桥可用才验；验不过整包拒，不留装完假活）。
      final validate = pyValidatorForTest ?? PyBridge.validate;
      for (final source in actressDescriptor.sources) {
        final payload = files['$fxpModuleDir/${source.file}'];
        if (payload == null) {
          throw FormatException('模块包缺少文件：${source.file}');
        }
        final result = await validate(utf8.decode(payload));
        if (result != null && !result.ok) {
          throw FormatException(
              '模块源「${source.name}」的蜘蛛校验没通过：${result.error}');
        }
      }
    } else {
      // 其余模块（hiker）：清单只验 id 一致（规则逐条验在海阔
      // 宿主侧，见段二报告登记）；骨架读不出同样整包拒。
      final map = JsonUtils.parseMap(moduleJsonText);
      final declaredId = '${map?['id'] ?? ''}'.trim();
      if (declaredId.isEmpty) {
        throw const FormatException('模块包的 module.json 清单读不出来');
      }
      if (declaredId != moduleId) {
        throw FormatException(
            '模块清单 id（$declaredId）与包头声明（$moduleId）对不上');
      }
      moduleName = '${map?['name'] ?? moduleId}'.trim();
    }

    final root = await _root();
    final target = Directory('${root.path}/${manifest.pluginId}');
    final staging = Directory('${root.path}/${manifest.pluginId}.staging');
    try {
      if (await staging.exists()) await staging.delete(recursive: true);
      await staging.create(recursive: true);
      for (final name in manifest.moduleFiles) {
        final payload = files['$fxpModuleDir/$name'];
        if (payload == null) {
          throw FormatException('插件包缺少文件：$name');
        }
        final targetFile = File('${staging.path}/module/$name');
        await targetFile.parent.create(recursive: true);
        await targetFile.writeAsBytes(payload, flush: true);
      }
      final account = <String, dynamic>{
        'pluginId': manifest.pluginId,
        'name': manifest.name,
        'version': manifest.version,
        'installedAt': DateTime.now().toIso8601String(),
        if (packageSha256.isNotEmpty) 'packageSha256': packageSha256,
        'stations': const [],
        'lives': const [],
        'hikers': const [],
        'modules': [
          {
            'moduleId': moduleId,
            'name': moduleName,
            'files': manifest.moduleFiles,
          },
        ],
        'idjPlugins': const [],
      };
      await File('${staging.path}/installed.json')
          .writeAsString(JsonUtils.encode(account), flush: true);
      if (await target.exists()) await target.delete(recursive: true);
      await staging.rename(target.path);
    } catch (_) {
      try {
        if (await staging.exists()) await staging.delete(recursive: true);
      } catch (_) {}
      rethrow;
    }
    await reload();
    return _records.firstWhere(
      (record) => record.pluginId == manifest.pluginId,
      orElse: () => FxpModuleRecord(
        pluginId: manifest.pluginId,
        moduleId: moduleId,
        name: moduleName,
        version: manifest.version,
        dirPath: target.path,
        files: manifest.moduleFiles,
      ),
    );
  }

  /// 卸载模块包（C-08）：删包目录后重建账，记录消失即注销。
  /// 未装返回 false（幂等不抛）。
  Future<bool> uninstallModule(String pluginId) async {
    final root = await _root();
    final target = Directory('${root.path}/$pluginId');
    if (!await target.exists()) {
      await reload();
      return false;
    }
    await target.delete(recursive: true);
    await reload();
    return true;
  }

  /// actress 描述（读盘现解析）：未装/读不出返回 null（页面按
  /// 未装降级，不崩；C-11 降级口径）。
  Future<ActressModuleDescriptor?> actressDescriptor() async {
    await _ensureLoaded();
    final record = actressRecord;
    if (record == null) return null;
    try {
      final text = await File(
        '${record.dirPath}/module/module.json',
      ).readAsString();
      return parseActressModuleDescriptor(text);
    } catch (_) {
      return null;
    }
  }

  /// actress 模块 py 登记表（C-11）：pyKey → 落盘绝对路径。
  /// 描述读不出时降级用账内文件表的 py/*.py 段（标准件同口径）。
  Future<Map<String, String>> actressPyPaths() async {
    await _ensureLoaded();
    final record = actressRecord;
    if (record == null) return const {};
    final descriptor = await actressDescriptor();
    final sourceFiles = descriptor != null
        ? [for (final source in descriptor.sources) source.file]
        : [
            for (final name in record.files)
              if (name.startsWith('py/') && name.endsWith('.py')) name,
          ];
    return {
      for (final file in sourceFiles)
        pyKeyForFile(file): '${record.dirPath}/module/$file',
    };
  }

  /// 读模块数据文件（C-12）：未装/不存在返回 null。
  Future<List<int>?> readDataFile(String moduleId, String relPath) async {
    await _ensureLoaded();
    FxpModuleRecord? record;
    for (final candidate in _records) {
      if (candidate.moduleId == moduleId) {
        record = candidate;
        break;
      }
    }
    if (record == null) return null;
    if (relPath.startsWith('/') || relPath.split('/').contains('..')) {
      return null;
    }
    final file = File('${record.dirPath}/module/$relPath');
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }
}
