import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'transform_pack.dart';

/// 变身设置双账（用户定版：设置随包切换、两套并存互不覆盖）。
///
/// 每包一份设置账：一只 JSON 文件（transform/settings/<命名空间>.json）。
/// [TransformSettingsStore] 只管「当前生效账」的读写；切包＝换当前账，
/// 另一包的账原样躺着不动，变回去读回它自己的值。宿主现行设置
/// （SharedPreferences/Hive 那些）不在本账内——本账是变身包自己的
/// 设置面，后续分段把包的设置项逐项接进来；内置包的账键就是
/// [builtinPackId]，恢复内置即切回它。
class TransformSettingsStore {
  TransformSettingsStore({
    Future<Directory> Function()? supportDirectory,
    String activeNamespace = builtinPackId,
  }) : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
       // 接缝参数名是公开口径，私有字段名有意不同，不用初始化形参。
       _activeNamespace = activeNamespace; // ignore: prefer_initializing_formals

  final Future<Directory> Function() _supportDirectory;
  String _activeNamespace;
  Map<String, dynamic>? _cache;

  /// 当前生效的设置命名空间。
  String get activeNamespace => _activeNamespace;

  Future<Directory> _settingsDir() async {
    final support = await _supportDirectory();
    final dir = Directory('${support.path}/transform/settings');
    await dir.create(recursive: true);
    return dir;
  }

  Future<File> _fileFor(String namespace) async =>
      File('${(await _settingsDir()).path}/$namespace.json');

  Future<Map<String, dynamic>> _load(String namespace) async {
    final file = await _fileFor(namespace);
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) return decoded;
    } on FileSystemException {
      // 账不存在＝空账。
    } on FormatException {
      // 账损坏按空账处理，不许拿坏账卡死变身。
    }
    return <String, dynamic>{};
  }

  Future<void> _save(String namespace, Map<String, dynamic> values) async {
    final file = await _fileFor(namespace);
    final temporary = File('${file.path}.tmp');
    if (await temporary.exists()) await temporary.delete();
    await temporary.writeAsString(jsonEncode(values), flush: true);
    await temporary.rename(file.path);
  }

  Future<Map<String, dynamic>> _active() async =>
      _cache ??= await _load(_activeNamespace);

  Future<T?> read<T>(String key) async {
    final value = (await _active())[key];
    return value is T ? value : null;
  }

  Future<void> write(String key, Object? value) async {
    final values = await _active();
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
    await _save(_activeNamespace, values);
  }

  /// 读某包的整本账（不切当前账，供变身页预览/诊断）。
  Future<Map<String, dynamic>> snapshotOf(String namespace) =>
      _load(namespace);

  /// 出厂默认回填（S5）：当前账里缺的默认键补上、已有的值一概
  /// 不动。[switchTo] 只在账文件不存在时整本种账；账已存在但
  /// 缺新版包清单新增的默认键时（老用户升级），靠这里补齐——
  /// 「首次变身按出厂默认起步」对缺键同样成立，用户改过的值
  /// 永远优先。
  Future<void> backfillDefaults(Map<String, dynamic> defaults) async {
    if (defaults.isEmpty) return;
    final values = await _active();
    var changed = false;
    for (final entry in defaults.entries) {
      if (!values.containsKey(entry.key)) {
        values[entry.key] = entry.value;
        changed = true;
      }
    }
    if (changed) await _save(_activeNamespace, values);
  }

  /// 切生效账：目标账不存在时以包清单的出厂默认值种账；存在则
  /// 原样用它自己的值。返回切过去后的整本账。
  Future<Map<String, dynamic>> switchTo(TransformSettingsSpec spec) async {
    if (spec.namespace == _activeNamespace && _cache != null) {
      return _cache!;
    }
    final file = await _fileFor(spec.namespace);
    if (await file.exists()) {
      _cache = await _load(spec.namespace);
    } else {
      _cache = Map<String, dynamic>.of(spec.defaults);
      await _save(spec.namespace, _cache!);
    }
    _activeNamespace = spec.namespace;
    return _cache!;
  }
}
