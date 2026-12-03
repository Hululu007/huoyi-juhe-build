import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'transform_pack.dart';
import 'transform_settings_store.dart';

/// 设置「当前账」层（S5 设置段）：被变身包接管的设置项不再各自直摸
/// SharedPreferences，而是统一经本层的 [SettingsValueStore] 读写——
/// 同一组键、两个物理账本：
///
/// - 内置账＝SharedPreferences（[SharedPreferencesSettingsStore]），
///   与变身机制出现之前逐键一致，老值原样保留；
/// - 包账＝变身设置账（[TransformLedgerSettingsStore]，即
///   [TransformSettingsStore] 当前生效命名空间的 JSON 文件），
///   首次变身时由包清单出厂默认种账。
///
/// [SettingsAccountHub] 是唯一的当前账持有者：变身管理器每次切账
/// （应用/恢复/启动读账/回滚）后由 TransformRuntime 回调
/// [SettingsAccountHub.syncWithSettingsStore]，hub 换后端并让所有
/// 登记过的消费方重读（各偏好类的 reload），消费方自此读到的就是
/// 当前账的值——读账口径收敛在这一层，不许消费方自己判断包态。
///
/// 未被 S5 对表接管的设置项不经本层，行为一字不变。
abstract interface class SettingsValueStore {
  /// 原始值（bool/int/double/String/List/Map 或 null）。
  Future<Object?> get(String key);

  Future<bool?> getBool(String key);
  Future<int?> getInt(String key);
  Future<double?> getDouble(String key);
  Future<String?> getString(String key);
  Future<List<String>?> getStringList(String key);

  /// 写键，返回是否落盘成功（SharedPreferences 的原生口径；
  /// 包账写完成即 true，IO 失败以异常上抛，与内置账抛错口径一致）。
  Future<bool> setBool(String key, bool value);
  Future<bool> setInt(String key, int value);
  Future<bool> setDouble(String key, double value);
  Future<bool> setString(String key, String value);
  Future<bool> setStringList(String key, List<String> value);
  Future<void> remove(String key);
}

/// 内置账后端：SharedPreferences，与历史逐键一致。
class SharedPreferencesSettingsStore implements SettingsValueStore {
  const SharedPreferencesSettingsStore();

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  @override
  Future<Object?> get(String key) async => (await _prefs).get(key);

  @override
  Future<bool?> getBool(String key) async => (await _prefs).getBool(key);

  @override
  Future<int?> getInt(String key) async => (await _prefs).getInt(key);

  @override
  Future<double?> getDouble(String key) async => (await _prefs).getDouble(key);

  @override
  Future<String?> getString(String key) async => (await _prefs).getString(key);

  @override
  Future<List<String>?> getStringList(String key) async =>
      (await _prefs).getStringList(key);

  @override
  Future<bool> setBool(String key, bool value) async =>
      (await _prefs).setBool(key, value);

  @override
  Future<bool> setInt(String key, int value) async =>
      (await _prefs).setInt(key, value);

  @override
  Future<bool> setDouble(String key, double value) async =>
      (await _prefs).setDouble(key, value);

  @override
  Future<bool> setString(String key, String value) async =>
      (await _prefs).setString(key, value);

  @override
  Future<bool> setStringList(String key, List<String> value) async =>
      (await _prefs).setStringList(key, value);

  @override
  Future<void> remove(String key) async => (await _prefs).remove(key);
}

/// 包账后端：变身设置账当前生效命名空间。读写都委托
/// [TransformSettingsStore] 本身（它自带当前账缓存），hub 不复制
/// 命名空间状态——切账由管理器先行，本后端读到的永远是切后的账。
class TransformLedgerSettingsStore implements SettingsValueStore {
  TransformLedgerSettingsStore(this._store);

  final TransformSettingsStore _store;

  @override
  Future<Object?> get(String key) => _store.read<dynamic>(key);

  @override
  Future<bool?> getBool(String key) async {
    final value = await _store.read<dynamic>(key);
    return value is bool ? value : null;
  }

  @override
  Future<int?> getInt(String key) async {
    final value = await _store.read<dynamic>(key);
    return value is num ? value.toInt() : null;
  }

  @override
  Future<double?> getDouble(String key) async {
    final value = await _store.read<dynamic>(key);
    return value is num ? value.toDouble() : null;
  }

  @override
  Future<String?> getString(String key) async {
    final value = await _store.read<dynamic>(key);
    return value is String ? value : null;
  }

  @override
  Future<List<String>?> getStringList(String key) async {
    final value = await _store.read<dynamic>(key);
    if (value is List) return value.whereType<String>().toList();
    return null;
  }

  @override
  Future<bool> setBool(String key, bool value) async {
    await _store.write(key, value);
    return true;
  }

  @override
  Future<bool> setInt(String key, int value) async {
    await _store.write(key, value);
    return true;
  }

  @override
  Future<bool> setDouble(String key, double value) async {
    await _store.write(key, value);
    return true;
  }

  @override
  Future<bool> setString(String key, String value) async {
    await _store.write(key, value);
    return true;
  }

  @override
  Future<bool> setStringList(String key, List<String> value) async {
    await _store.write(key, value);
    return true;
  }

  @override
  Future<void> remove(String key) => _store.write(key, null);
}

/// 当前账中枢：持有当前后端、登记消费方重读回调、随变身切账同步。
class SettingsAccountHub {
  SettingsAccountHub._();

  static final SettingsAccountHub instance = SettingsAccountHub._();

  static const SettingsValueStore _builtinStore =
      SharedPreferencesSettingsStore();

  SettingsValueStore _current = _builtinStore;
  TransformLedgerSettingsStore? _ledgerStore;
  bool _onLedger = false;
  String _namespace = builtinPackId;
  final List<Future<void> Function()> _reloaders = [];

  /// 当前账后端：被接管的设置项一律经它读写。
  SettingsValueStore get current => _current;

  /// 当前是否在包账上（变身包生效且其命名空间不是内置）。
  bool get onLedger => _onLedger;

  /// 生产装配时由 TransformRuntime 挂上变身设置账（与管理器同源
  /// 的那一本）。测试可直接调 [useLedgerStore]/[useBuiltinStore]。
  void attachLedger(TransformSettingsStore store) {
    _ledgerStore = TransformLedgerSettingsStore(store);
    if (_onLedger) _current = _ledgerStore!;
  }

  /// 登记消费方：切账后 hub 逐个调它重读当前账（顺序＝登记序）。
  void registerReloader(Future<void> Function() reloader) {
    _reloaders.add(reloader);
  }

  /// 与变身设置账对齐：命名空间是内置包 → 回 SharedPreferences；
  /// 是某个变身包 → 切到包账。后端换完逐个通知消费方重读；
  /// 单个消费方重读失败不连累其余（各家 load 本就吞错，这里再兜）。
  Future<void> syncWithSettingsStore(TransformSettingsStore store) async {
    attachLedger(store);
    final namespace = store.activeNamespace;
    final onLedger = namespace != builtinPackId;
    if (onLedger == _onLedger && namespace == _namespace) return;
    _onLedger = onLedger;
    _namespace = namespace;
    _current = _targetStore();
    await _reloadAll();
  }

  SettingsValueStore _targetStore() =>
      _onLedger ? (_ledgerStore ?? _builtinStore) : _builtinStore;

  Future<void> _reloadAll() async {
    for (final reloader in List.of(_reloaders)) {
      try {
        await reloader();
      } catch (_) {
        // 单个消费方重读失败不许卡住切账与其余消费方。
      }
    }
  }

  /// 测试缝：直接切到包账（须先 attachLedger 或经 sync）。
  @visibleForTesting
  Future<void> useLedgerStore() async {
    _onLedger = true;
    _current = _targetStore();
    await _reloadAll();
  }

  /// 测试缝：切回内置账。
  @visibleForTesting
  Future<void> useBuiltinStore() async {
    _onLedger = false;
    _current = _builtinStore;
    await _reloadAll();
  }

  /// 测试缝：复位到出厂（内置账、无包账、无消费方登记）。
  @visibleForTesting
  void resetForTest() {
    _current = _builtinStore;
    _ledgerStore = null;
    _onLedger = false;
    _namespace = builtinPackId;
    _reloaders.clear();
  }
}

/// 火蚁包专属设置（对表②类：本壳原本没有、只在变身语境成立的项）。
///
/// 这类项不进内置账：内置态恒按「功能原样」处理（门控只在包账
/// 生效时才介入），值只存包账命名空间。当前落一项：
/// - 预加载（playback.preload）：关时变身态下不再预取下一集源；
///   内置态预取行为一字不变。
class PackPlaybackSettings {
  PackPlaybackSettings._();

  static const String preloadKey = 'huoyi_playback_preload';

  /// 预加载开关（默认开＝火蚁出厂默认）。只在包账生效时被读。
  static final ValueNotifier<bool> preloadEnabled = ValueNotifier<bool>(true);

  /// 切账重读（登记进 hub）：回内置账时复位默认开（门控不介入）。
  static Future<void> reloadForAccountSwitch() async {
    final hub = SettingsAccountHub.instance;
    if (!hub.onLedger) {
      preloadEnabled.value = true;
      return;
    }
    preloadEnabled.value =
        await hub.current.getBool(preloadKey) ?? true;
  }

  static Future<void> setPreloadEnabled(bool value) async {
    preloadEnabled.value = value;
    try {
      await SettingsAccountHub.instance.current.setBool(preloadKey, value);
    } catch (_) {
      // 落盘失败不掀设置页：内存值已改，本次运行内生效（与各偏好类同口径）。
    }
  }

  /// 预取门控的统一判定：只有「包账生效且预加载被关」才拦。
  static bool get prefetchBlocked =>
      SettingsAccountHub.instance.onLedger && !preloadEnabled.value;

  @visibleForTesting
  static void resetForTest() {
    preloadEnabled.value = true;
  }
}
