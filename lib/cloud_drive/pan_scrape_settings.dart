/// 网盘刮削默认设置档（出厂预置，用户 2026-11-28 20:10 令
/// 「刮削设置你帮我设置好」）：全部取值按站点刮削开源调查
/// （xiuxian_scraper_survey_20261128/REPORT.md）口径预置，开
/// 箱即用——自动刮削默认开、成人链默认开、主链站点默认全
/// 勾、冷门站默认不勾、TMDB 中文。用户在设置页的勾选/排序/
/// 开关改动落 SharedPreferences 覆盖默认值，「恢复默认」一
/// 键回到本档。每一项的依据写在字段注释里（调查报告条目）。
///
/// 本文件只放「值」：站点链与启停、字段优先级、各站限速/
/// 重试、缓存时长、成功门槛、分类文件夹与归档口径。执行逻
/// 辑在 pan_scrape_service.dart，站点规格在
/// pan_scrape_adapter.dart，分类判定在 pan_scrape_archive.dart。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../services/transform/settings_account.dart';

/// 刮削设置（不可变值对象；改值走 [copyWith] 或设置页）。
class PanScrapeSettings {
  const PanScrapeSettings({
    required this.autoScrape,
    required this.adultChainEnabled,
    required this.chains,
    required this.enabledSites,
    required this.fieldPriority,
    required this.siteRate,
    required this.successNeedsCoverAndTitle,
    required this.preferHdCover,
    required this.preferVerticalPoster,
    required this.cacheTtl,
    required this.negativeCacheTtl,
    required this.maxCacheEntries,
    required this.concurrency,
    required this.perPageCap,
    required this.tmdbLanguage,
    required this.javdbCookie,
    required this.javdbImageCdnRewrite,
    required this.enabledCategories,
    required this.archiveViewEnabled,
    required this.realMoveEnabled,
    this.autoOrganize = true,
    this.guochanChainEnabled = true,
    this.requestTimeoutSeconds = 30,
    this.totalBudgetSeconds = 180,
    this.maxAdaptersPerScrape = 0,
    this.placeholderMinWidth = 700,
  });

  /// 进文件夹后台增量自动刮（不挡浏览/播放）。调查 §4.6：
  /// 刮削与播放解耦、后台进行。
  final bool autoScrape;

  /// 成人（番号）链总开关。默认开：网盘主场就是番号作品。
  final bool adultChainEnabled;

  /// 各分型的站点链（站点 id 有序表，逐站回退、刮成即停）。
  /// 键：coded / uncensored / fc2 / cid / amateur / zipai /
  /// film / domestic（amateur/zipai 为 S6 新增分型）。
  /// 番号主链口径＝调查 §4.3：本地女优库（零网络）→JavDB→
  /// DMM→JavBus→JavLibrary，其后接 MDCx 注册爬虫的同型站
  /// 点（2026-11-28 20:12 追加令：MDCx 爬虫成建制进表）。
  /// 设置页可上下移调序，改动落盘。
  final Map<String, List<String>> chains;

  /// 勾选启用的站点集合（设置页勾选式，2026-11-28 20:16
  /// 追加令）：链里未勾选的站自动跳过。出厂默认＝主链全
  /// 勾、冷门站不勾（见 PanScrapeDefaults）。
  final Set<String> enabledSites;

  /// 字段级合并优先级（字段名 → 站点 id 有序表）：调查
  /// §1.2 Javinizer 的 metadata.priority 与 §4.4 合并表。
  final Map<String, List<String>> fieldPriority;

  /// 各站限速与重试（站点 id → (最小间隔, 重试次数)）。
  /// JavDB 间隔 2 秒：AVDC README 实证只用 JavDB 刮约
  /// 30 部会被封 IP 一段时间（调查 §1.2），慢工防封。
  final Map<String, ({Duration minInterval, int maxRetries})> siteRate;

  /// 成功门槛＝封面＋标题齐才算刮成（调查 §1.2 JavSP 的
  /// required_keys=cover,title）。
  final bool successNeedsCoverAndTitle;

  /// 封面偏好：高清优先（DMM 高清升级链，调查 §3.3）。
  final bool preferHdCover;

  /// 竖版海报优先（海报墙卡片 5:7，调查 §4.4）。
  final bool preferVerticalPoster;

  /// 正缓存时长（历史字段）：2026-12-04 四端同修起正记录
  /// 不再按龄过期（刮过就算数），本字段只保留作设置存档
  /// 兼容、不再参与命中判定；负缓存仍走 negativeCacheTtl。
  final Duration cacheTtl;

  /// 负缓存时长：刮不到的条目隔这段时间才重试（§4.6
  /// 「失败负缓存」；取 6 小时兼顾新片入库节奏）。
  final Duration negativeCacheTtl;

  /// 缓存条数上限：0 = 不限（2026-12-04 用户令「网盘刮
  /// 削相关数据设置无限」）。正值时超出按淘汰顺序删（见
  /// PanScrapePrefsCache）。注：fromJson 不读存档里的这
  /// 个键，实际生效值恒为出厂默认。
  final int maxCacheEntries;

  /// 后台刮削并发数。
  final int concurrency;

  /// 单页最多自动刮条数。
  final int perPageCap;

  /// TMDB 语言：中文（调查 §4.3；凡人 TmdbConfig 缺省即
  /// zh-CN，此处钉死口径）。
  final String tmdbLanguage;

  /// JavDB 网页版 Cookie（默认空）：MDCx 口径——JavDB 无
  /// 码内容网页版要登录 Cookie（调查 §1.1）。凡人主路走
  /// JavDB App 接口（免 Cookie），此值只供网页兜底适配器
  /// 用；空＝不带 Cookie，刮不到走链上下一站，不挡链。
  final String javdbCookie;

  /// JavDB 图走 tp.spfcas.com 无水印原图通道（MDCx 五条
  /// 免 CF 通道之一，调查 §1.3）：默认关——本机未实证该
  /// 域名映射，贸然改写可能让封面全灭；通道实现已备，实
  /// 证后再开。JavDB App 接口（逆向签名）是另一条免 CF
  /// 通道，已实证通、默认在用，不受此开关影响。
  final bool javdbImageCdnRewrite;

  /// 勾选启用的分类文件夹（分类 id，定稿名单见
  /// pan_scrape_archive.dart）：刮后归档只归入已勾选分类，
  /// 未勾选分类的条目留在原视图不归档。
  final Set<String> enabledCategories;

  /// 刮后分类视图（多媒体页内的虚拟分类，多媒体页分类行
  /// 筛选）：默认开——不动网盘文件的归档层，与真实移动
  /// 互不依赖（能力账见报告）。
  final bool archiveViewEnabled;

  /// 真实建夹＋移动（改动用户网盘原文件）：**默认开**
  /// （2026-11-28 补移动批，五家引擎建夹/移动接口已逐家
  /// 点亮，「能力具备即按分类勾选生效」）。防误移口径不
  /// 变：只有刮成（封面＋标题齐）且分类明确（非「未识
  /// 别」）且分类已勾选的条目才可移；移动逐条记账、失
  /// 败不连坐、成功打归档标记防重复移（规划器与能力账
  /// 在 pan_scrape_archive，编排在 pan_scrape_archiver）。
  final bool realMoveEnabled;

  /// 刮成后自动整理到「媒体库」（2026-11-30 用户定版，
  /// 镜像火蚁同令）：**默认开**——识别成功（有番号）的视
  /// 频自动按女优专辑/番号夹归入媒体库，只移动不改名、
  /// 逐条留日志可回退（规划与账本在 pan_scrape_organize，
  /// 编排在后台队列尾部低优先）。与分类归档是两套结构，
  /// 互不替代。老存档缺此键按开处理。
  final bool autoOrganize;

  /// 国产链独立开关（S6 对齐火蚁 guochanChainEnabled）：
  /// 默认开。与成人链总开关是「与」门——任一关，国产型
  /// 都不刮（本壳既有口径：成人链关＝国产也不刮，不因对
  /// 齐火蚁改掉；火蚁侧两开关是分开门，差异登记在 S6
  /// 报告）。老存档缺此键按开处理。
  final bool guochanChainEnabled;

  /// 单站适配器级超时（秒，S6 对齐火蚁
  /// requestTimeoutSeconds）：一次 adapter.fetch 的整体
  /// 上限（站内多次串行请求合计），超时按本站抛错处理、
  /// 继续走链。0＝不限。本壳出厂 30（站内串行多请求，
  /// 比火蚁 12 宽；火蚁账种子按火蚁出厂 12 种）。
  final int requestTimeoutSeconds;

  /// 单次刮削总预算（秒，S6 对齐火蚁 totalBudgetSeconds）：
  /// 一条链从开始跑算起的总时长上限，超了停链（已收集
  /// 的结果照常合并落盘）。0＝不限。本壳出厂 180（有码
  /// 链 31 站带限速，全灭链耗时远超火蚁 45；火蚁账种子
  /// 按火蚁出厂 45 种）。
  final int totalBudgetSeconds;

  /// 单次刮削最多打的站数（S6 对齐火蚁
  /// maxAdaptersPerScrape）：0＝不限（本壳出厂口径——链
  /// 序由用户在设置页自排，硬砍站数会让排在后面的站永
  /// 远轮不到；火蚁账种子按火蚁出厂 8 种）。
  final int maxAdaptersPerScrape;

  /// 占位图最小宽度（S6 对齐火蚁 placeholderMinWidth，
  /// 落盘可调）：合并后封面校验与 DMM 适配器验宽共用此
  /// 值，出厂 700（与原常数 panMinRealCoverWidth 同值）。
  final int placeholderMinWidth;

  List<String> chainFor(String kind) => [
    for (final site in chains[kind] ?? const <String>[])
      if (enabledSites.contains(site)) site,
  ];

  List<String> priorityFor(String field) => fieldPriority[field] ?? const [];

  ({Duration minInterval, int maxRetries}) rateFor(String siteId) =>
      siteRate[siteId] ??
      (minInterval: const Duration(milliseconds: 1200), maxRetries: 1);

  PanScrapeSettings copyWith({
    bool? autoScrape,
    bool? adultChainEnabled,
    Map<String, List<String>>? chains,
    Set<String>? enabledSites,
    Map<String, List<String>>? fieldPriority,
    Duration? cacheTtl,
    Duration? negativeCacheTtl,
    int? concurrency,
    String? javdbCookie,
    bool? javdbImageCdnRewrite,
    Set<String>? enabledCategories,
    bool? archiveViewEnabled,
    bool? realMoveEnabled,
    bool? autoOrganize,
    bool? guochanChainEnabled,
    int? requestTimeoutSeconds,
    int? totalBudgetSeconds,
    int? maxAdaptersPerScrape,
    int? placeholderMinWidth,
  }) {
    return PanScrapeSettings(
      autoScrape: autoScrape ?? this.autoScrape,
      adultChainEnabled: adultChainEnabled ?? this.adultChainEnabled,
      chains: chains ?? this.chains,
      enabledSites: enabledSites ?? this.enabledSites,
      fieldPriority: fieldPriority ?? this.fieldPriority,
      siteRate: siteRate,
      successNeedsCoverAndTitle: successNeedsCoverAndTitle,
      preferHdCover: preferHdCover,
      preferVerticalPoster: preferVerticalPoster,
      cacheTtl: cacheTtl ?? this.cacheTtl,
      negativeCacheTtl: negativeCacheTtl ?? this.negativeCacheTtl,
      maxCacheEntries: maxCacheEntries,
      concurrency: concurrency ?? this.concurrency,
      perPageCap: perPageCap,
      tmdbLanguage: tmdbLanguage,
      javdbCookie: javdbCookie ?? this.javdbCookie,
      javdbImageCdnRewrite: javdbImageCdnRewrite ?? this.javdbImageCdnRewrite,
      enabledCategories: enabledCategories ?? this.enabledCategories,
      archiveViewEnabled: archiveViewEnabled ?? this.archiveViewEnabled,
      realMoveEnabled: realMoveEnabled ?? this.realMoveEnabled,
      autoOrganize: autoOrganize ?? this.autoOrganize,
      guochanChainEnabled: guochanChainEnabled ?? this.guochanChainEnabled,
      requestTimeoutSeconds:
          requestTimeoutSeconds ?? this.requestTimeoutSeconds,
      totalBudgetSeconds: totalBudgetSeconds ?? this.totalBudgetSeconds,
      maxAdaptersPerScrape: maxAdaptersPerScrape ?? this.maxAdaptersPerScrape,
      placeholderMinWidth: placeholderMinWidth ?? this.placeholderMinWidth,
    );
  }

  Map<String, dynamic> toJson() => {
    'autoScrape': autoScrape,
    'adultChainEnabled': adultChainEnabled,
    'chains': chains,
    'enabledSites': enabledSites.toList(),
    // S6 起落盘（此前内置定值、消费点在但不可调）：字段
    // 优先级/并发/正负缓存时长/占位最小宽/国产链开关/
    // 超时三件。siteRate 仍内置（对表 A19 本壳更优、落
    // 盘不在本批范围）。
    'fieldPriority': fieldPriority,
    'concurrency': concurrency,
    'cacheTtlHours': cacheTtl.inHours,
    'negativeCacheTtlMinutes': negativeCacheTtl.inMinutes,
    'placeholderMinWidth': placeholderMinWidth,
    'guochanChainEnabled': guochanChainEnabled,
    'requestTimeoutSeconds': requestTimeoutSeconds,
    'totalBudgetSeconds': totalBudgetSeconds,
    'maxAdaptersPerScrape': maxAdaptersPerScrape,
    'javdbCookie': javdbCookie,
    'javdbImageCdnRewrite': javdbImageCdnRewrite,
    'enabledCategories': enabledCategories.toList(),
    'archiveViewEnabled': archiveViewEnabled,
    'realMoveEnabled': realMoveEnabled,
    'autoOrganize': autoOrganize,
  };

  factory PanScrapeSettings.fromJson(
    Map<String, dynamic> json, {
    required PanScrapeSettings defaults,
  }) {
    Set<String> setOf(Object? v, Set<String> fallback) => v is List
        ? {
            for (final e in v)
              if (e != null) e.toString(),
          }
        : fallback;
    Map<String, List<String>> chainsOf(Object? v) {
      if (v is! Map) return defaults.chains;
      final out = <String, List<String>>{};
      for (final entry in defaults.chains.entries) {
        final raw = v[entry.key];
        out[entry.key] = raw is List
            ? [
                for (final e in raw)
                  if (e != null && entry.value.contains(e.toString()))
                    e.toString(),
              ]
            : entry.value;
        // 链里出厂后新增的站（版本升级）补到链尾，不丢站。
        for (final site in entry.value) {
          if (!out[entry.key]!.contains(site)) out[entry.key]!.add(site);
        }
      }
      return out;
    }

    Map<String, List<String>> prioritiesOf(Object? v) {
      if (v is! Map) return defaults.fieldPriority;
      final out = <String, List<String>>{};
      for (final entry in defaults.fieldPriority.entries) {
        final raw = v[entry.key];
        // 优先级表可引用链外站（如 gfriends 头像源），不按
        // 链名单过滤，存什么读什么；缺字段回出厂表。
        out[entry.key] = raw is List
            ? [
                for (final e in raw)
                  if (e != null) e.toString(),
              ]
            : entry.value;
      }
      return out;
    }

    int intOr(Object? v, int fallback) =>
        v is num ? v.toInt() : (int.tryParse('${v ?? ''}') ?? fallback);

    return defaults.copyWith(
      autoScrape: json['autoScrape'] as bool? ?? defaults.autoScrape,
      adultChainEnabled:
          json['adultChainEnabled'] as bool? ?? defaults.adultChainEnabled,
      chains: chainsOf(json['chains']),
      fieldPriority: prioritiesOf(json['fieldPriority']),
      concurrency: intOr(json['concurrency'], defaults.concurrency),
      cacheTtl: json['cacheTtlHours'] == null
          ? defaults.cacheTtl
          : Duration(hours: intOr(json['cacheTtlHours'], 0)),
      negativeCacheTtl: json['negativeCacheTtlMinutes'] == null
          ? defaults.negativeCacheTtl
          : Duration(minutes: intOr(json['negativeCacheTtlMinutes'], 0)),
      placeholderMinWidth: intOr(
        json['placeholderMinWidth'],
        defaults.placeholderMinWidth,
      ),
      guochanChainEnabled:
          json['guochanChainEnabled'] as bool? ?? defaults.guochanChainEnabled,
      requestTimeoutSeconds: intOr(
        json['requestTimeoutSeconds'],
        defaults.requestTimeoutSeconds,
      ),
      totalBudgetSeconds: intOr(
        json['totalBudgetSeconds'],
        defaults.totalBudgetSeconds,
      ),
      maxAdaptersPerScrape: intOr(
        json['maxAdaptersPerScrape'],
        defaults.maxAdaptersPerScrape,
      ),
      // S6 一次性迁移：老存档没有 guochanChainEnabled 键，
      // 说明从没存过 S6 字段——把 S6 新增的链上站
      // （avwiki/guochan，出厂默认启用）并入启用集，否则
      // 升级用户的素人/国产链会被启用集挡住、形同没加。
      // S6 之后存过的档以用户勾选为准，不再并入。
      enabledSites:
          setOf(json['enabledSites'], defaults.enabledSites).union(
            json.containsKey('guochanChainEnabled')
                ? const <String>{}
                : const {'avwiki', 'guochan'},
          ),
      javdbCookie: json['javdbCookie'] as String? ?? defaults.javdbCookie,
      javdbImageCdnRewrite:
          json['javdbImageCdnRewrite'] as bool? ??
          defaults.javdbImageCdnRewrite,
      enabledCategories: setOf(
        json['enabledCategories'],
        defaults.enabledCategories,
      ),
      archiveViewEnabled:
          json['archiveViewEnabled'] as bool? ?? defaults.archiveViewEnabled,
      realMoveEnabled:
          json['realMoveEnabled'] as bool? ?? defaults.realMoveEnabled,
      autoOrganize: json['autoOrganize'] as bool? ?? defaults.autoOrganize,
    );
  }
}

/// 出厂默认档（测试逐项断言钉死，防后续批次手滑改动）。
abstract final class PanScrapeDefaults {
  /// 默认勾选站点：主链全勾（本地/JavDB/DMM/JavBus/
  /// JavLibrary/r18dev/thejavdb/无码主站/FC2 主站/TMDB/
  /// 豆瓣/Bangumi/国产三站/mgstage），冷门站（厂商官网群、
  /// 小众聚合站）默认不勾——链里留位、勾上即生效。
  static const Set<String> defaultEnabledSites = {
    'local',
    'javdb',
    'dmm',
    'javbus',
    'javlibrary',
    'r18dev',
    'thejavdb',
    'jav321',
    'mgstage',
    'airav',
    'avsox',
    'avsex',
    'fc2ppvdb',
    'fc2club',
    'fc2hub',
    'fc2',
    'tmdb',
    'douban',
    'bangumi',
    'cnmdb',
    'madouqu',
    'mdtv',
    // S6 新增链上站（素人链 avwiki、国产/自拍链 guochan
    // 站）：与各链第一梯队同列默认启用。
    'avwiki',
    'guochan',
  };

  /// 默认勾选分类：定稿 12 类全开（用户可在设置里关）；
  /// S6 起加自拍类（名单 13 类），新装默认开。老存档的
  /// 启用集以存档为准（缺自拍类时在设置页勾上即生效，
  /// 与既有分类同口径，不做强制并入）。
  static const Set<String> defaultEnabledCategories = {
    'movie',
    'tv',
    'anime',
    'documentary',
    'variety',
    'coded',
    'uncensored',
    'fc2',
    'domestic_adult',
    'western',
    'amateur',
    'zipai',
    'unidentified',
  };

  static const PanScrapeSettings settings = PanScrapeSettings(
    autoScrape: true,
    adultChainEnabled: true,
    chains: {
      // 有码主链：本地→JavDB→DMM→JavBus→JavLibrary（调查
      // §4.3），其后 MDCx 有码/综合站按可靠性排。
      'coded': [
        'local',
        'javdb',
        'dmm',
        'javbus',
        'javlibrary',
        'r18dev',
        'thejavdb',
        'jav321',
        'mgstage',
        'airav',
        'airav_cc',
        'xcity',
        'getchu_dmm',
        'getchu',
        'official',
        'dahlia',
        'faleno',
        'prestige',
        'fantastica',
        'mywife',
        'giga',
        'hdouban',
        'javday',
        'iqqtv',
        'mmtv',
        'lulubar',
        'love6',
        'hscangku',
        'cableav',
        'cnmdb',
      ],
      // 无码专链：本地→JavDB（App 接口免 Cookie）→AVSOX→
      // avsex→JavBus 无码区→freejavbt→kin8→theporndb→
      // cableav→lulubar（调查 §4.3＋MDCx 无码专站）。
      'uncensored': [
        'local',
        'javdb',
        'avsox',
        'avsex',
        'javbus',
        'freejavbt',
        'kin8',
        'theporndb',
        'cableav',
        'lulubar',
      ],
      // FC2 专链：本地→JavDB→fc2ppvdb→fc2club→fc2hub→
      // fc2 官网（调查 §4.3＋MDCx FC2 四爬虫）。
      'fc2': ['local', 'javdb', 'fc2ppvdb', 'fc2club', 'fc2hub', 'fc2'],
      // 连写 cid：多为 FANZA 素人/同人，DMM 直查优先。
      'cid': ['local', 'dmm', 'r18dev', 'javdb', 'thejavdb', 'mgstage'],
      // 素人（S6 新增分型）：MGStage 数字标签与素人厂牌
      // 前缀——本地→MGStage→舞ワイフ→JavDB→thejavdb→
      // avwiki→DMM→厂商官网（对齐火蚁 amateur 链）。
      'amateur': [
        'local',
        'mgstage',
        'mywife',
        'javdb',
        'thejavdb',
        'avwiki',
        'dmm',
        'official',
      ],
      // 自拍（S6 新增分型）：无番号、中文标题检索——链头
      // JavDB 是标题检索位（与国产链同构的本壳口径），其
      // 后国产标题检索四站（对齐火蚁 zipai 链）。
      'zipai': ['javdb', 'cnmdb', 'madouqu', 'mdtv', 'guochan'],
      // 普通影视：TMDB 主查→豆瓣→Bangumi 中文回退（§4.3）。
      'film': ['tmdb', 'douban', 'bangumi'],
      // 国产成人：标题检索为主——JavDB 标题搜→cnmdb→
      // madouqu→mdtv→TMDB 兜底（2026-11-28 20:16 追加令）；
      // S6 补挂火蚁国产链的标题检索站（guochan 站本体与
      // hdouban/lulubar/love6/mmtv，TMDB 仍兜底在尾）。
      'domestic': [
        'javdb',
        'cnmdb',
        'madouqu',
        'mdtv',
        'guochan',
        'hdouban',
        'lulubar',
        'love6',
        'mmtv',
        'tmdb',
      ],
    },
    enabledSites: defaultEnabledSites,
    fieldPriority: {
      // 封面：DMM 高清升级优先（调查 §4.4/§3.3）。
      'cover': [
        'dmm',
        'javdb',
        'r18dev',
        'local',
        'javbus',
        'javlibrary',
        'thejavdb',
        'avsox',
        'fc2ppvdb',
        'tmdb',
        'douban',
      ],
      // 竖版海报：r18dev 优先（Javinizer 默认口径，§1.2）。
      'poster': ['r18dev', 'dmm', 'javdb', 'local', 'tmdb'],
      // 标题：中文标题 JavDB 优先、airav 次之（§4.4）。
      'title': [
        'javdb',
        'airav',
        'dmm',
        'local',
        'r18dev',
        'javbus',
        'javlibrary',
        'tmdb',
        'douban',
      ],
      // 简介：DMM 剧情最全；JavDB 不提供剧情（§1.1）。
      'overview': ['dmm', 'r18dev', 'local', 'tmdb', 'douban'],
      'actress': ['dmm', 'javdb', 'local', 'r18dev', 'javbus'],
      // 女优头像：gFriends 现成头像仓优先、JavDB 次之。
      'actressAvatar': ['gfriends', 'javdb', 'dmm'],
      // 评分：JavDB 评分人数最多（§1.1）。
      'rating': ['javdb', 'dmm', 'tmdb', 'douban'],
      // 剧照：整组回退（MDCx 口径：一组图只取一个站）。
      'stills': ['dmm', 'javdb', 'local'],
      'releaseDate': ['dmm', 'javdb', 'local', 'javbus', 'javlibrary'],
      'series': ['dmm', 'javdb', 'local'],
      'maker': ['dmm', 'javdb', 'local'],
    },
    siteRate: {
      'local': (minInterval: Duration.zero, maxRetries: 0),
      'javdb': (minInterval: Duration(milliseconds: 2000), maxRetries: 1),
      'dmm': (minInterval: Duration(milliseconds: 1000), maxRetries: 1),
      'javbus': (minInterval: Duration(milliseconds: 1500), maxRetries: 1),
      'javlibrary': (minInterval: Duration(milliseconds: 2000), maxRetries: 1),
      'r18dev': (minInterval: Duration(milliseconds: 1000), maxRetries: 2),
      'thejavdb': (minInterval: Duration(milliseconds: 1000), maxRetries: 1),
      'tmdb': (minInterval: Duration(milliseconds: 500), maxRetries: 1),
      'douban': (minInterval: Duration(milliseconds: 1000), maxRetries: 1),
      'bangumi': (minInterval: Duration(milliseconds: 1000), maxRetries: 1),
      'avsox': (minInterval: Duration(milliseconds: 1500), maxRetries: 1),
      'fc2ppvdb': (minInterval: Duration(milliseconds: 1500), maxRetries: 1),
    },
    successNeedsCoverAndTitle: true,
    preferHdCover: true,
    preferVerticalPoster: true,
    cacheTtl: Duration(days: 30),
    negativeCacheTtl: Duration(hours: 6),
    maxCacheEntries: 0,
    concurrency: 3,
    perPageCap: 60,
    tmdbLanguage: 'zh-CN',
    javdbCookie: '',
    javdbImageCdnRewrite: false,
    enabledCategories: defaultEnabledCategories,
    archiveViewEnabled: true,
    realMoveEnabled: true,
    autoOrganize: true,
  );
}

/// 设置存取：单键 JSON 全量覆盖档。默认走设置当前账（S5）——
/// 内置态即本机偏好存储、变身态即包账，键名不变；刮削设置里
/// 对表①类的字段（自动刮削/整理/成人链/封面升级/归档/站点与
/// 分类启停/链与字段优先级/并发/缓存 TTL/TMDB 语言）都随这本
/// 账走。显式传 prefsProvider 的调用方（测试缝）仍走原路。
class PanScrapeSettingsStore {
  PanScrapeSettingsStore({Future<SharedPreferences> Function()? prefsProvider})
    // 接缝参数名是公开口径，私有字段名有意不同，不用初始化形参。
    : _prefsProvider = prefsProvider; // ignore: prefer_initializing_formals

  static const String storageKey = 'fanren_pan_scrape_settings_v1';

  final Future<SharedPreferences> Function()? _prefsProvider;

  Future<String?> _readRaw() async {
    final provider = _prefsProvider;
    if (provider != null) return (await provider()).getString(storageKey);
    return SettingsAccountHub.instance.current.getString(storageKey);
  }

  Future<void> _writeRaw(String? value) async {
    final provider = _prefsProvider;
    if (provider != null) {
      final prefs = await provider();
      if (value == null) {
        await prefs.remove(storageKey);
      } else {
        await prefs.setString(storageKey, value);
      }
      return;
    }
    final account = SettingsAccountHub.instance.current;
    if (value == null) {
      await account.remove(storageKey);
    } else {
      await account.setString(storageKey, value);
    }
  }

  Future<PanScrapeSettings> load() async {
    try {
      final raw = await _readRaw();
      if (raw == null || raw.isEmpty) return PanScrapeDefaults.settings;
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return PanScrapeDefaults.settings;
      return PanScrapeSettings.fromJson(
        json,
        defaults: PanScrapeDefaults.settings,
      );
    } catch (_) {
      return PanScrapeDefaults.settings;
    }
  }

  Future<void> save(PanScrapeSettings settings) async {
    await _writeRaw(jsonEncode(settings.toJson()));
  }

  Future<void> reset() async {
    await _writeRaw(null);
  }
}
