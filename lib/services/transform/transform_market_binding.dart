import 'package:flutter/foundation.dart';

import 'transform_pack.dart';

/// 市场随包绑定（用户定版：市场随包替换非并存）。
///
/// 变身后市场只认当前包的市场段（索引＋归属段），恢复内置即绑回
/// 内置段。本类是绑定的唯一持有者：市场页后续接线时读 [current]
/// 取索引与段，不许在页面里另记一份「现在是哪个市场」。
/// 已装插件按包分账只隔离不删除（DS 清单批定版口径）：分账键就是
/// 包 id，绑定切换只换「看哪本账」，不删任何一本账里的条目——
/// 分账存储已由 S4 落进 PluginMarketStore（物理键＝历史键＋本类
/// 的分账键后缀，内置包沿用历史键本身），本类只管键与切换语义。
class TransformMarketBinding {
  TransformMarketBinding({TransformMarketSpec? initial})
    : _current = initial ?? builtinPackManifest.market,
      _ownerPackId = builtinPackId;

  TransformMarketSpec _current;
  String _ownerPackId;

  final ValueNotifier<TransformMarketSpec> listenable = ValueNotifier(
    builtinPackManifest.market,
  );

  /// 当前绑定的市场段。
  TransformMarketSpec get current => _current;

  /// 当前市场归属的包 id（已装插件分账键）。
  String get ownerPackId => _ownerPackId;

  /// 已装插件分账键：条目记录必须带此键，按包隔离、互不删除。
  static String installedLedgerKey(String packId) => 'installed@$packId';

  void bind(TransformPackManifest pack) {
    _current = pack.market;
    _ownerPackId = pack.id;
    listenable.value = pack.market;
  }

  void restoreBuiltin() => bind(builtinPackManifest);
}
