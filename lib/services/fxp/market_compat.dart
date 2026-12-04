/// 市场条目兼容判定（用户 2026-12-03 20:47 定版，凡人侧聊转达）：
/// 共享插件仓库（fanren-apk-plugins）的条目要区分鸿蒙（DS 底座）与
/// 鸿蒙影视（本应用）两家——能通用的标绿点，不能用的标红点并给中文
/// 原因。市场卡上的兼容点与点装时的拒装提示共用本判定，不许两处
/// 各说各话。
///
/// 判定只依据条目的格式/归属字段 + 本应用的真实支持矩阵（以
/// PluginMarketStore.install 的实际分发代码为准，不看 STATUS
/// 自述）：
/// - 带 `type` 字段的是鸿蒙（DS）原生条目。2026-12-03 DS 插件支持
///   第一批（DS-1/2/3）落地后按形态分：真·独立 APK（apk/app，
///   走系统安装器）、直播配置 JSON（live/app，落本树直播订阅）、
///   游戏资源包（source 中 nes-games/j2me-games 两条，解压落
///   dsplayer 游戏目录）、Python 二进制运行时（import 中
///   python 一条，解压消费 + 独立进程执行 + pip 依赖管理）为
///   绿点；其余 DS 形态（引擎/服务/其余运行时/源码库包）本应用
///   没有对应运行时，红点，原因按形态给；
///   platforms 只有 win32 的一律红点（平台原因优先）。
/// - FXPK 包（format=fxp1 / .exe）：形态看 pluginId 的结构段
///   （一站一包口径 `com.fanren.plugin.<形态>.<canon>`，见
///   fxp_package.dart）。2026-12-04 段二红点清零后：py/jar/
///   live/data/idj 五形态分发全通（jar 行落盘登记、直播行落
///   订阅、data 走模块数据通道、idj 载荷进 idj 仓库）为绿点；
///   module 按模块 id 分（判定集直引格式层白名单
///   [fxpKnownModuleIds] 单一事实源，不另立名单）：actress
///   绿、海阔模块与海阔规则包等海阔宿主（变身 S6 在飞）红。
/// - 其余条目只有 `.idjplugin` 文本包一种：idj 运行时在本应用内，
///   绿点。
library;

import 'fxp_package.dart' show fxpKnownModuleIds;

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

/// 模块条目的 moduleId（pluginId 尾段口径）：模块形态固定
/// `com.fanren.plugin.module.<moduleId>`，取形态段之后一段。
/// 结构对不上返回空串。
String fxpModuleIdOfPluginId(String pluginId) {
  final segments = pluginId.split('.');
  final anchor = segments.indexOf('plugin');
  if (anchor < 0 || anchor + 2 >= segments.length) return '';
  if (segments[anchor + 1].trim() != 'module') return '';
  return segments[anchor + 2].trim();
}

/// 模块条目判定：认领名单直引格式层白名单 [fxpKnownModuleIds]
/// （单一事实源——判定集与格式层不同步会把可装模块误判红，
/// 鸿蒙线 W1 实证的坑，本线不许另立名单）。名单内按模块分：
/// actress 消费端已落（段二）为绿；hiker 的规则消费端是海阔
/// 宿主（变身 S6 在飞）为红＋在飞原因。名单外红＋认领名单
/// 原因（与格式层 M2 同口径）。
MarketCompatVerdict classifyModuleCompat(String pluginId) {
  final moduleId = fxpModuleIdOfPluginId(pluginId);
  if (!fxpKnownModuleIds.contains(moduleId)) {
    return MarketCompatVerdict.unsupported(
        '模块「$moduleId」不在鸿蒙影视认领名单内（本版本只认 '
        '${fxpKnownModuleIds.join('/')} 模块）');
  }
  return switch (moduleId) {
    'actress' => const MarketCompatVerdict.universal(),
    _ => const MarketCompatVerdict.unsupported(
        '海阔模块的规则运行宿主正在立项施工（变身 S6），装上也跑不了，等宿主上线'),
  };
}

/// DS 游戏资源包（source 形态中逐条圈定的两条，DS-3）：包内
/// source.json 的 target=dsplayer、dirs=["game"]，载荷是纯 ROM/
/// jar 数据，解压落共享目录 dsplayer/game/ 即有消费端（模拟器）。
/// 同为 source 的源码/库包（demo-sources 等）不在此列，不许按
/// type 一刀放行。
const Set<String> kDsGamePackIds = {'nes-games', 'j2me-games'};

/// 条目归属段判定（变身包市场段 S4，纯函数）：共享索引同址，
/// 变身包激活时市场按包清单市场段的归属段呈现条目——判定只看
/// 条目的格式/归属字段，与兼容判定同源，不另立名单：
/// - 火蚁段 `huoyi`：只列 .exe 插件仓口径的条目。与火蚁自家
///   exe_plugin_repo 对同一索引的取舍逐字一致（分发只用 .exe：
///   format=fxp1 或 url 以 .exe 结尾；声明了其它形态的不进
///   列表）。DS 原生条目（带 type）是鸿蒙（DS）那家的货，不进
///   火蚁段；.idjplugin 文本包在火蚁侧走它自己的 idj 索引
///   （不同址），也不进本段。
/// - 其余段（含内置段 `hongmeng`、空段与未登记段）：全量呈现
///   ——本壳市场现行形态就是两家同架、靠兼容点区分；未登记的
///   段名不把货架清空（认不出段时退回现行形态，不装作没货）。
bool marketEntryInSection({
  required String format,
  required String url,
  required String entryType,
  required String section,
}) {
  switch (section.trim()) {
    case 'huoyi':
      if (entryType.isNotEmpty) return false;
      return format == 'fxp1' || url.endsWith('.exe');
    default:
      return true;
  }
}

/// 条目兼容判定（纯函数）：入参是条目的格式/归属字段（见
/// MarketPluginEntry），不读条目名、不维护名单（DS-3 的两条游戏
/// 包按 pluginId 逐条圈定，是施工书定版的例外）。
MarketCompatVerdict classifyMarketCompat({
  required String format,
  required String url,
  required String pluginId,
  required String entryType,
  String category = '',
  List<String> platforms = const [],
}) {
  // 鸿蒙（DS）原生条目：带 type 字段，按形态 + 本应用的实际
  // 安装分发分绿/红（分发实现见 PluginMarketStore 的 DS 分支）。
  if (entryType.isNotEmpty) {
    // 平台先行：只给 Windows 的包安卓上没有任何装法。
    if (platforms.isNotEmpty && !platforms.contains('android')) {
      return const MarketCompatVerdict.unsupported(
          '这是 Windows 专用的插件，安卓上装不了');
    }
    return switch (entryType) {
      // 真·独立 APK：与 DS 无进程耦合，市场点装走系统安装器。
      'apk' when category == 'app' =>
        const MarketCompatVerdict.universal(),
      // py-legacy 是 DS 侧自述的回滚备用档（不在市场展示口径）：
      // 本应用 Python 引擎已内置，这个包用不上。
      'apk' when pluginId == 'py-legacy' =>
        const MarketCompatVerdict.unsupported(
            '这是鸿蒙旧版 Python 引擎的回滚备用包，鸿蒙影视的 Python 引擎已内置，用不上'),
      // DS 的 Python 爬虫引擎 APK：1.2.2 起绑定时校验调用方包名
      // （只认鸿蒙本体），装进鸿蒙影视也绑不上，是身份锁不是缺
      // 宿主；鸿蒙影视的 py 站走内置 Chaquopy 引擎，独立进程的
      // 运行时走 import 的「Python 运行时」条目（已翻绿）。
      'apk' when pluginId == 'py' || pluginId == 'py-arm32' =>
        const MarketCompatVerdict.unsupported(
            '这是鸿蒙的 Python 爬虫引擎包，绑定时只认鸿蒙本体，鸿蒙影视装上也用不了；鸿蒙影视的 Python 引擎已内置，独立进程版在「Python 运行时」条目里'),
      'apk' => const MarketCompatVerdict.unsupported(
          '这是鸿蒙的引擎插件包，要装进鸿蒙本体才有用，鸿蒙影视用不了'),
      // 直播配置 JSON：落本树直播订阅，装完直播区可见。
      'live' when category == 'app' =>
        const MarketCompatVerdict.universal(),
      'live' => const MarketCompatVerdict.unsupported(
          '这是鸿蒙的直播插件，鸿蒙影视没有对应的插件运行时'),
      // 游戏资源包逐条圈定翻绿；源码/库包逐条给实情原因。
      'source' when kDsGamePackIds.contains(pluginId) =>
        const MarketCompatVerdict.universal(),
      'source' when pluginId == 'demo-sources' =>
        const MarketCompatVerdict.unsupported(
            '整包装不了：包里的 JS/Web 源本版没有对应引擎；其中的 Python 源（阿B听书）可拆包后在「源管理 → 导入 Python」里逐个添加'),
      'source' when pluginId == 'web-rules' =>
        const MarketCompatVerdict.unsupported(
            '这是鸿蒙的 Web 源包，鸿蒙影视没有 Web 源桥，装不了'),
      'source' when pluginId == 'catlib' =>
        const MarketCompatVerdict.unsupported(
            '这是鸿蒙 JS 引擎的库包，鸿蒙影视的 JS 引擎没有这套库协议，装不了'),
      'source' => const MarketCompatVerdict.unsupported(
          '这是鸿蒙的源包，鸿蒙影视没有对应的加载入口'),
      // DS 二进制运行时：python 一条已建消费端（解压消费 + 独立
      // 进程执行桥 + pip 依赖管理，见 ds_python_runtime.dart），
      // 逐条圈定翻绿；其余运行时（nodejs/php/proot…）还没有对口
      // 的执行面，保持红点给实情。
      'import' when pluginId == 'python' =>
        const MarketCompatVerdict.universal(),
      'import' => const MarketCompatVerdict.unsupported(
          '这是鸿蒙的运行时组件，鸿蒙影视没有对应的插件运行时'),
      'server' => const MarketCompatVerdict.unsupported(
          '这是鸿蒙的服务插件，鸿蒙影视没有对应的服务宿主'),
      _ => const MarketCompatVerdict.unsupported('这是鸿蒙的插件，鸿蒙影视装不了'),
    };
  }
  final isFxp = format == 'fxp1' || url.endsWith('.exe');
  if (!isFxp) {
    // 非 FXPK、无 DS 归属的条目只有 .idjplugin 文本包：idj 运行时
    // 在本应用内（IdjPluginStore），装完即由它接管，通用。
    return const MarketCompatVerdict.universal();
  }
  // FXPK 包：按载荷形态分（市场安装的实际分发见
  // PluginMarketStore._installFxpPackage：py/jar/直播行全分发、
  // 模块段进模块消费端、idj 载荷进 idj 仓库、data 走模块数据
  // 通道——判定与分发同源，绿点必须真有路）。
  return switch (fxpKindOfPluginId(pluginId)) {
    'py' => const MarketCompatVerdict.universal(),
    'jar' => const MarketCompatVerdict.universal(),
    'live' => const MarketCompatVerdict.universal(),
    'data' => const MarketCompatVerdict.universal(),
    'idj' => const MarketCompatVerdict.universal(),
    'module' => classifyModuleCompat(pluginId),
    'hiker' => const MarketCompatVerdict.unsupported(
        '海阔规则包的运行宿主正在立项施工（变身 S6），装上也跑不了，等宿主上线'),
    _ => const MarketCompatVerdict.unsupported('这类插件本版没有对应的运行入口'),
  };
}
