/// 源按区域区分的切换决策（2026-12-01 用户定版，游戏版同批）。
///
/// 定版原话：影视、小说、听书、短剧源要区分，哪个区域就显示哪个
/// 区域的源；没有源的区，点头像切换源不弹列表。
///
/// 本文件只放两件**决策**（纯函数，可单测），不碰切换逻辑本身、
/// 当前源持久化与高亮（那些各调用点原样保留）：
/// 1. [shouldOpenZoneSourcePicker]——某区要不要弹切换列表：
///    可切换的源数为 0、或只有当前在用这一个时不弹（点按无反应、
///    不弹空列表）；≥2 才有「切」可言。
/// 2. [homeAvatarSiteActionForTabLabel]——首页头像点按按当前分类
///    分流到哪个区的切换面：只有影视 / 短剧两区有「当前站」切换面
///    （各自站表在数据源一处按分区字段过滤好，见 home_page 的
///    `videoZoneSiteEntries` 与 `_shortDramaPickerSites`）；小说 /
///    听书（及漫画）区是多源合并消费、没有单站切换面，它们的源在
///    详情页 / 阅读器「换源」里按 ContentType 过滤消费（见
///    `engineSwitchCandidates`），头像点按按定版不弹列表；推荐 /
///    漫剧的内容源就是短剧站，沿用短剧切换面。

/// 某区的切换列表要不要弹：可切换源数 ≥2 才弹。
///
/// 「可切换源数」由调用点按本区过滤后的站表长度传进来（影视走
/// `videoZoneSiteEntries`、短剧走 `_shortDramaPickerSites` 的结果），
/// 这里只做计数决策，不猜站名、不查登记表。
bool shouldOpenZoneSourcePicker(int switchableCount) => switchableCount > 1;

/// 首页头像点按的去向：切影视站 / 切短剧站 / 不弹（无切换面）。
enum HomeAvatarSiteAction { film, drama, none }

/// 按首页分类名决定头像点按去向（纯函数）。
///
/// - 影视 → 影视区切换面（影视站表）；
/// - 短剧、推荐、漫剧 → 短剧区切换面：推荐页短剧流与漫剧内容都
///   来自当前短剧站，头像切的就是它，不算混区；
/// - 小说、听书、漫画、网盘及其余（含 null / 未知标签）→ 不弹：
///   这些区没有单站切换面，按定版点头像不弹列表，绝不再误弹
///   短剧站表（旧实现除影视外一律弹短剧表，是混列根源）。
HomeAvatarSiteAction homeAvatarSiteActionForTabLabel(String? label) =>
    switch (label) {
      '影视' => HomeAvatarSiteAction.film,
      '短剧' || '推荐' || '漫剧' => HomeAvatarSiteAction.drama,
      _ => HomeAvatarSiteAction.none,
    };
