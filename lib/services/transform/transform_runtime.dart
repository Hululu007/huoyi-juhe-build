import 'dart:async';

import 'package:flutter/foundation.dart';

import '../fxp/plugin_market_store.dart';
import 'core_gateway.dart';
import 'huoyi_pack.dart';
import 'transform_icon_switcher.dart';
import 'transform_manager.dart';
import 'transform_market_binding.dart';
import 'transform_pack.dart';
import 'transform_settings_store.dart';

/// 变身包生产运行时（S3 界面段接线）：全 App 唯一一份生产装配的
/// [TransformManager] 与它的设置账，宿主各面（主题、首页脸、底栏、
/// 开机屏、设置入口）都从这里取当前变身状态，不许各处另装一份。
///
/// S1/S2 只落了管理器与页面骨架（页面靠构造注入、生产从未装配）；
/// 本类把网关/设置账/市场绑定/图标切换四件按生产口径组装起来：
/// 网关用账本实现（[LocalTransformCoreGateway]）、图标走原生别名
/// 通道、已知包＝内置＋火蚁。manager 与 settingsStore 必须同源
/// （manager 内部切账用的就是 runtime 对外这本账，包面存取才对得
/// 上），故只开两个命名构造，杜绝分家。
///
/// 启动时由 main 的装配阶段调 [restore] 读变身账本；读账完成前
/// 一律按内置原样（状态默认即内置），读账失败也保持内置——不许
/// 一份坏账挡住启动或把界面卡在半变身态。
class TransformRuntime {
  TransformRuntime._(this._manager, this._settingsStore);

  /// 生产装配：四件同源组装。
  factory TransformRuntime.production() {
    final store = TransformSettingsStore();
    final marketBinding = TransformMarketBinding();
    // 市场分账/归属段接线（S4）：把管理器用的同一份市场绑定
    // 注入市场存储层——市场读哪本已装账、列哪个归属段、拉哪个
    // 索引都以这份绑定为准，与管理器共用一份、不许两处各记。
    PluginMarketStore.boundMarketBinding = marketBinding;
    return TransformRuntime._(
      TransformManager(
        coreGateway: LocalTransformCoreGateway(),
        settingsStore: store,
        marketBinding: marketBinding,
        iconSwitcher: MethodChannelTransformIconSwitcher(),
        knownPacks: [builtinPackManifest, huoyiPackManifest],
      ),
      store,
    );
  }

  /// 测试/特殊装配：manager 与它内部的设置账由调用方同源组装后
  /// 一起注入（settingsStore 必须就是 manager 用的那一本）。
  factory TransformRuntime.withParts({
    required TransformManager manager,
    required TransformSettingsStore settingsStore,
  }) => TransformRuntime._(manager, settingsStore);

  static final TransformRuntime instance = TransformRuntime.production();

  final TransformManager _manager;
  final TransformSettingsStore _settingsStore;

  TransformManager get manager => _manager;

  /// 变身设置账（与 manager 同一本）：包面（底栏/桌面）的存取都
  /// 走它，按当前生效包的命名空间落账，互不污染。
  TransformSettingsStore get settingsStore => _settingsStore;

  /// 当前变身状态（包 id/图标别名/暂存芯）。
  TransformState get state => _manager.currentState;

  /// 状态监听：宿主各面订阅它切面（主题/首页脸/底栏/开机屏）。
  ValueListenable<TransformState> get stateListenable => _manager.state;

  /// 当前生效包清单（内置包即原样形态）。
  TransformPackManifest get activePack =>
      _manager.packById(state.activePackId);

  /// 是否处于变身态（非内置包生效）。
  bool get isTransformed => state.isTransformed;

  /// 当前包的界面段：宿主按这两键选面（布局键/主题键）。
  TransformUiSpec get uiSpec => activePack.ui;

  /// 首页布局键（如 builtin / huoyi_win7_desktop）。
  String get homeLayoutKey => uiSpec.homeLayoutKey;

  /// 主题键（如 builtin / huoyi_neon）。
  String get themeKey => uiSpec.themeKey;

  bool _restored = false;
  Future<void>? _restoreFuture;

  /// 启动读账：把变身账本恢复到管理器（设置账切到生效包、市场
  /// 绑回账面段）。只跑一次，重复调用返回同一次的结果；失败吞掉
  /// 保持内置原样（管理器对坏账本就按内置处理，这里再兜一层，
  /// 保证启动链任何情况下都走得通）。
  Future<void> restore() {
    if (_restored) return Future.value();
    return _restoreFuture ??= () async {
      try {
        await _manager.restoreFromJournal();
      } catch (_) {
        // 读账失败＝按内置原样启动，变身页里仍可重新变身/恢复。
      } finally {
        _restored = true;
      }
    }();
  }
}
