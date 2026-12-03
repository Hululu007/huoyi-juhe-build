/// 市场条目兼容判定（用户 2026-12-03 20:47 定版，凡人侧聊转达）：
/// 共享插件仓库（fanren-apk-plugins）的条目要区分鸿蒙（DS 底座）与
/// 鸿蒙影视（本应用）两家——能通用的标绿点，不能用的标红点并给中文
/// 原因。市场卡上的兼容点与点装时的拒装提示共用本判定，不许两处
/// 各说各话。
///
/// 判定只依据条目的格式/归属字段 + 本应用的真实支持矩阵（以
/// PluginMarketStore.install 的实际分发代码为准，不看 STATUS
/// 自述）：
/// - 带 `type` 字段的是鸿蒙（DS）原生条目（import/apk/server/
///   source/live 五种形态，zip/apk/json 包）：本应用没有 DS 插件
///   运行时，一律红点，原因按形态给。
/// - FXPK 包（format=fxp1 / .exe）：形态看 pluginId 的结构段
///   （一站一包口径 `com.fanren.plugin.<形态>.<canon>`，见
///   fxp_package.dart）。市场安装只落 pyImport 站行——py 包绿点；
///   jar 行被跳过、直播/模块/海阔行没有消费端、随包 JS 载荷被格式
///   层拒装，均为红点。
/// - 其余条目只有 `.idjplugin` 文本包一种：idj 运行时在本应用内，
///   绿点。
library;

/// 兼容判定结果：[universal] 为真 = 绿点（通用）；为假 = 红点，
/// [reason] 是给人看的中文原因（绿点时为空串）。
class MarketCompatVerdict {
  const MarketCompatVerdict.universal() : universal = true, reason = '';

  const MarketCompatVerdict.unsupported(String reasonText)
      : universal = false,
        reason = reasonText;

  final bool universal;
  final String reason;
}

/// FXPK 条目的载荷形态（pluginId 结构段）：`…plugin.<形态>.<canon>`
/// 里 `plugin` 段之后的一段（py/jar/live/module/idj/hiker）。结构
/// 对不上返回空串（判定走兜底红点，不猜形态）。
String fxpKindOfPluginId(String pluginId) {
  final segments = pluginId.split('.');
  final anchor = segments.indexOf('plugin');
  if (anchor < 0 || anchor + 1 >= segments.length) return '';
  return segments[anchor + 1].trim();
}

/// 条目兼容判定（纯函数）：入参是条目的格式/归属字段（见
/// MarketPluginEntry），不读条目名、不维护名单。
MarketCompatVerdict classifyMarketCompat({
  required String format,
  required String url,
  required String pluginId,
  required String entryType,
}) {
  // 鸿蒙（DS）原生条目：带 type 字段，本应用没有 DS 插件运行时。
  if (entryType.isNotEmpty) {
    return MarketCompatVerdict.unsupported(switch (entryType) {
      'import' => '这是鸿蒙的运行时组件，鸿蒙影视没有对应的插件运行时',
      'apk' => '这是鸿蒙的 APK 插件，鸿蒙影视不支持这种插件形态',
      'server' => '这是鸿蒙的服务插件，鸿蒙影视没有对应的服务宿主',
      'source' => '这是鸿蒙的源包，鸿蒙影视没有对应的加载入口',
      'live' => '这是鸿蒙的直播插件，鸿蒙影视没有对应的插件运行时',
      _ => '这是鸿蒙的插件，鸿蒙影视装不了',
    });
  }
  final isFxp = format == 'fxp1' || url.endsWith('.exe');
  if (!isFxp) {
    // 非 FXPK、无 DS 归属的条目只有 .idjplugin 文本包：idj 运行时
    // 在本应用内（IdjPluginStore），装完即由它接管，通用。
    return const MarketCompatVerdict.universal();
  }
  // FXPK 包：按载荷形态分（市场安装的实际分发见 PluginMarketStore：
  // 只落 pyImport 站行，其余行跳过；随包 JS 载荷在格式层拒装）。
  return switch (fxpKindOfPluginId(pluginId)) {
    'py' => const MarketCompatVerdict.universal(),
    'jar' => const MarketCompatVerdict.unsupported(
        '这是 jar 蜘蛛包，鸿蒙影视的市场安装只支持 Python 站点包'),
    'live' => const MarketCompatVerdict.unsupported(
        '直播包需要在「直播源管理」里导入 m3u，市场这里不代装'),
    'module' => const MarketCompatVerdict.unsupported(
        '这是模块包（演员库/海阔），本版没有对应页面'),
    'hiker' => const MarketCompatVerdict.unsupported(
        '这是海阔规则包，本版没有对应的运行入口'),
    'idj' => const MarketCompatVerdict.unsupported(
        '包里是 JS 载荷，本版暂不支持随包 JS 插件'),
    _ => const MarketCompatVerdict.unsupported('这类插件本版没有对应的运行入口'),
  };
}
