import 'transform_pack.dart';

/// 火蚁变身包清单（标的：火蚁TV，com.seku.huoyi）。
///
/// 取材：火蚁现行源树 ~/workspace/huoyi_new/tree_104（pubspec
/// 2026.11.29+64，现行主干工作树；20261130+7 发版自该树暂存副本出）。
/// 对差清单见报告 HUOYI_TRANSFORM_S1.md；本文件只登记包构成与
/// 子生态位，全套界面复刻按清单分段后续落。
final TransformPackManifest huoyiPackManifest = TransformPackManifest(
  id: 'huoyi',
  name: '火蚁',
  version: '20261130+7',
  kernel: const TransformKernelSpec(
    protocol: TransformKernelProtocol.moyiFfi,
    libraryFileName: 'libmoyi_core.so',
    // 火蚁芯是 Go 编的 FFI 芯（native/core，MoyiRequest/MoyiFree
    // 单入口 JSON 协议），没有 FRB 内容指纹——靠符号＋握手对号。
    requiredSymbols: ['MoyiRequest', 'MoyiFree'],
    // 握手动作＝coreInfo：芯侧唯一免引擎初始化就能问构建信息的
    // 动作（Go app_build.go 的 coreInfoData，S1 记的「app_build
    // 动态验」）；S2 实证芯侧并无 app_build 这个动作名，清单按
    // 线上真名改正（火蚁宿主 core_bridge.dart 的 coreInfo() 同口径）。
    handshakeAction: 'coreInfo',
  ),
  ui: const TransformUiSpec(
    // 火蚁界面全套：Win7/XP 桌面式首页＋霓虹主题（tree_104 的
    // win7_desktop.dart / xp_desktop.dart / neon 主题组）。
    homeLayoutKey: 'huoyi_win7_desktop',
    themeKey: 'huoyi_neon',
  ),
  market: const TransformMarketSpec(
    // 火蚁市场与本线现行同为 fanren-apk-plugins 索引（其
    // exe_plugin_repo.dart 同址），归属段按火蚁的 .exe 插件仓口径。
    indexUrl:
        'https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/index.json',
    section: 'huoyi',
    displayName: '火蚁插件市场',
  ),
  settings: const TransformSettingsSpec(
    namespace: 'huoyi',
    // 出厂默认（S5 对表）：首次变身火蚁账按火蚁出厂值种账，
    // 不从内置账抄值。键名用本壳设置键空间，值是火蚁出厂值
    // 换算后的形态（换算口径见报告 HUOYI_TRANSFORM_S5 对表）：
    // 弹幕滚动时长 7 秒（本壳默认 0=官方基准）、字重 6 档→600、
    // 描边 1.5、显示区域 50%、自动画中画开（火蚁默认开）、
    // 画面铺满关（火蚁默认关）、长按倍速 2.0、底部进度常显、
    // 预加载开。两边默认本就一致的项不在此列（缺键即默认值）。
    defaults: {
      'themeKey': 'huoyi_neon',
      'homeLayoutKey': 'huoyi_win7_desktop',
      'danmaku_config/key_scroll_duration_sec': 7.0,
      'danmaku_config/key_font_weight': 600,
      'danmaku_config/key_stroke_width': 1.5,
      'danmaku_config/key_display_area_percent': 50,
      'player_pip_auto_enter_enabled': true,
      'is_fill_screen': false,
      'player_long_press_boost_rate': 2.0,
      'player_persistent_progress_mode': 'always',
      'huoyi_playback_preload': true,
    },
  ),
  icon: const TransformIconSpec(
    aliasSuffix: 'IconHuoyiAlias',
    launcherLabel: '火蚁',
  ),
  subEcosystems: huoyiSubEcosystems,
);

/// 火蚁子生态位（用户完整性口径：它有什么就得有什么，含子生态）。
/// 每项标注在本壳的现状：equivalent＝本壳已有等价 / carry＝变身包
/// 须带（宿主已有承载位、内容随包）/ build＝须新造（后续分段）。
const List<String> huoyiSubEcosystems = [
  'haikuo_miniapp', // 海阔小程序宿主＋规则生态（tree_104 lib/miniapp/haikuo）
  'idj_plugins', // .idjplugin 插件生态（本壳已有 idj 运行时：equivalent 的承载、条目随包分账）
  'exe_plugin_repo', // .exe 单站插件仓（本壳 FXPK/installer 承载：carry）
  'cloud_drive', // 网盘（115 等）＋登录后成站（本壳已有网盘页签：equivalent）
  'cloud_scrape', // 网盘刮削媒体库（本壳刮削在另一形态：build 段后续对齐）
  'actress_library', // 女优库（本壳已有演员库模块：equivalent，数据跟随不隔离）
  'watchroom', // 一起看（本壳该功能已按用户令删除：变身包带回与否列待裁，不在本批）
  'game_zone', // 游戏区（本线保留游戏：equivalent）
  'tmdb_scrape', // TMDB 刮削补全（carry）
  'live_epg', // 直播＋EPG/回看（本壳直播区：equivalent 的承载）
];
