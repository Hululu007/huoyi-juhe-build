import 'package:flutter/foundation.dart';

import '../bottom_nav_prefs.dart';
import 'transform_settings_store.dart';

/// 变身包底栏账（S3 界面段）：底栏可编辑（排序/隐藏/恢复/重置，
/// 形态照火蚁 bottom_nav_config：order 全量排列＋hidden 集合、
/// 隐藏只进池不真删、至少留一个可见）在变身包生效时改落变身
/// 设置账，不碰内置的 SharedPreferences 底栏键——两套底栏布局
/// 随包并存：变身时用包账里的、恢复内置读回内置那套原样
/// （用户定版双账口径在底栏上的落点）。
///
/// 账键（落在生效包命名空间的设置账 JSON 里）：
/// - `bottomNavOrder`：页签 id 全量顺序（字符串数组）；
/// - `bottomNavHidden`：被隐藏的页签 id（字符串数组）。
/// 规整口径与内置账共用 [resolveBottomNavState]（未知 id 丢弃、
/// 缺项按默认顺序补末尾），保证两边行为一字不差。
class PackBottomNavController extends ChangeNotifier
    implements BottomNavStore {
  PackBottomNavController({required TransformSettingsStore store})
    // 接缝参数名是公开口径，私有字段名有意不同，不用初始化形参。
    : _store = store; // ignore: prefer_initializing_formals

  final TransformSettingsStore _store;

  static const String orderKey = 'bottomNavOrder';
  static const String hiddenKey = 'bottomNavHidden';

  BottomNavState _state = BottomNavState.defaults;
  bool _loaded = false;

  @override
  BottomNavState get state => _state;

  @override
  List<String> get visibleIds => visibleBottomNavIds(_state);

  bool get loaded => _loaded;

  /// 读账：每次调用都按当前生效账现读（切包后生效账已换，读回
  /// 的就是那个包自己的底栏布局；不做「已加载即返回」的缓存
  /// 短路，免得切包后还端着上一个包的布局）。
  @override
  Future<BottomNavState> load() async {
    final order = await _store.read<List<dynamic>>(orderKey);
    final hidden = await _store.read<List<dynamic>>(hiddenKey);
    _state = resolveBottomNavState(
      order?.cast<String>(),
      hidden?.cast<String>(),
    );
    _loaded = true;
    notifyListeners();
    return _state;
  }

  // 写入顺序口径（本类各编辑动作共用）：先改内存态发通知
  // （界面即时响应），落盘紧随——通知排在真实文件 IO 之后会让
  // 界面迟钝、控件测试区里 IO 不完成还会吞掉通知。账面结果
  // 与先落盘后通知一致。
  Future<void> _persist() async {
    await _store.write(orderKey, _state.order);
    // 隐藏集按全量 order 的相对顺序落账，读回稳定（与内置账同口径）。
    await _store.write(hiddenKey, <String>[
      for (final id in _state.order)
        if (_state.hidden.contains(id)) id,
    ]);
  }

  /// 在可见序列里移动页签：隐藏页签在全量 order 里占位不动，
  /// 可见槽位按移动后的可见序列依次填回（与内置账同算法）。
  @override
  Future<void> move(String id, int newVisibleIndex) async {
    final visible = visibleIds;
    final from = visible.indexOf(id);
    if (from < 0) return;
    final target = newVisibleIndex.clamp(0, visible.length - 1);
    if (target == from) return;
    final newVisible = [...visible]
      ..removeAt(from)
      ..insert(target, id);
    final visibleSet = visible.toSet();
    var cursor = 0;
    final newOrder = <String>[
      for (final slot in _state.order)
        visibleSet.contains(slot) ? newVisible[cursor++] : slot,
    ];
    _state = BottomNavState(order: newOrder, hidden: _state.hidden);
    notifyListeners();
    await _persist();
  }

  /// 隐藏页签（只进隐藏池）；最后一个可见页签守卫拦下。
  @override
  Future<bool> hide(String id) async {
    final visible = visibleIds;
    if (!visible.contains(id)) return false;
    if (visible.length <= 1) return false;
    _state = BottomNavState(
      order: _state.order,
      hidden: {..._state.hidden, id},
    );
    notifyListeners();
    await _persist();
    return true;
  }

  /// 恢复页签：从隐藏池移除，回到 order 里的原位置。
  @override
  Future<void> restore(String id) async {
    if (!_state.hidden.contains(id)) return;
    _state = BottomNavState(
      order: _state.order,
      hidden: {..._state.hidden}..remove(id),
    );
    notifyListeners();
    await _persist();
  }

  /// 恢复默认布局：账里两个键清掉，状态回默认。
  @override
  Future<void> reset() async {
    _state = BottomNavState.defaults;
    notifyListeners();
    await _store.write(orderKey, null);
    await _store.write(hiddenKey, null);
  }
}
