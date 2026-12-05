// 外来库兼容读取（2026-12-05 接手批 HANDOFF_FOREIGN_DB）。
//
// 用户令（原话口径）：壳子要原生读外部工具爬出来的库，**不许转
// 库改文件**（「改数据库太大了」）；自家格式库的识别/挂载/读取
// 行为逐项与改前一致（硬验收线）；以后还会来不同格式，读取层做
// 成可扩展机制，新格式＝加一条「指纹＋字段映射」，认不出的库用
// 中文把实际表名报出来。
//
// 本文件只做三件事，全部只读或按用户明示改写链接域名：
//   1. 指纹识别：先认自家（schema_meta 标记 / 自家 videos 列），
//      不命中再走 [_foreignRegistry] 里的外来指纹；认不出时报
//      实际表名。
//   2. 字段映射：把外来列名映成壳子认的角色（标题/封面/播放/
//      番号/分类/女优）。
//   3. 播放域名批量替换：外来库里链接域名过期（实测扶桑丽影族
//      的 v-proxy.imgcaches.cc 已 502）时，按在线库的最新域名整
//      批换 host，路径与目录不动，可原样换回。

import 'package:sqflite/sqflite.dart';

import 'actress_generic_db.dart';

/// 已支持的外来库格式。新增格式只需在 [_foreignRegistry] 加一项
/// 指纹，读取面不用动。
enum ForeignLibraryFormat {
  /// 爬虫成果库：results 表 + fanhao/video_url/magnet_list 列。
  /// 一行一部片的多条线路会重复成几十上百行，读的时候必须按
  /// (fanhao, clean_title) 去重成作品、多行线路取并集。
  resultsCrawler,

  /// 苹果 CMS 六列族（扶桑丽影/东瀛丽库/全球丽影等 who's 爬的
  /// 库）：videos(vod_id, vod_name, vod_pic, vod_remarks,
  /// type_name, vod_play_url)，一行一作品，播放字段形如
  /// 「正片名$https://…m3u8」。
  appleCmsVideos,
}

/// 一套外来字段映射：表名＋各角色对应列（没有的列为 null）。
class ForeignColumnMap {
  const ForeignColumnMap({
    required this.table,
    required this.title,
    this.cover,
    this.playUrl,
    this.code,
    this.category,
    this.actress,
    this.date,
  });

  final String table;
  final String title;
  final String? cover;
  final String? playUrl;
  final String? code;
  final String? category;
  final String? actress;
  final String? date;

  Map<String, String> get columns => {
    'title': title,
    if (cover != null) 'cover': cover!,
    if (playUrl != null) 'playUrl': playUrl!,
    if (code != null) 'code': code!,
    if (category != null) 'category': category!,
    if (actress != null) 'actress': actress!,
    if (date != null) 'date': date!,
  };
}

/// 识别结果。
class ForeignLibraryProbe {
  const ForeignLibraryProbe({
    required this.format,
    required this.label,
    required this.map,
    this.dedupePerWork = false,
    this.magnetColumn,
    this.remarkColumn,
  });

  final ForeignLibraryFormat format;

  /// 中文格式名（界面直接显示）。
  final String label;

  final ForeignColumnMap map;

  /// 同一部片在库里多行（每条线路一行）时为真：读的时候要去重。
  final bool dedupePerWork;

  /// 磁力列（results 族的 magnet_list）。
  final String? magnetColumn;

  /// 备注列（丽影族的 vod_remarks，HD高清之类）。
  final String? remarkColumn;

  /// 女优名是不是「标题里带出来的」——映射里没有专列，需要从标题
  /// 或分类名（「XX专辑」）里提取。
  bool get actressFromText => map.actress == null;
}

/// 外来格式注册表：指纹（表名＋必备列）＋字段映射＋中文名。
///
/// 加新格式就加一条：`tables` 里写明指纹表与必备列（归一化后比），
/// `build` 里写列映射。识别按顺序走，命中即止。
class _ForeignFingerprint {
  const _ForeignFingerprint({
    required this.format,
    required this.label,
    required this.table,
    required this.requiredColumns,
    required this.dedupePerWork,
  });

  final ForeignLibraryFormat format;
  final String label;

  /// 指纹所在表名（小写）。
  final String table;

  /// 该表必须具备的列（归一化后的小写名）。
  final List<String> requiredColumns;

  final bool dedupePerWork;
}

const _foreignRegistry = <_ForeignFingerprint>[
  _ForeignFingerprint(
    format: ForeignLibraryFormat.resultsCrawler,
    label: '爬虫成果库',
    table: 'results',
    requiredColumns: ['fanhao', 'videourl'],
    dedupePerWork: true,
  ),
  _ForeignFingerprint(
    format: ForeignLibraryFormat.appleCmsVideos,
    label: '丽影库族（苹果CMS六列）',
    table: 'videos',
    requiredColumns: ['vodname', 'vodplayurl'],
    dedupePerWork: false,
  ),
];

/// 列名归一化，和通用探测同一口径（全小写、去下划线/中划线/空格）。
String normalizeForeignColumn(String name) =>
    name.trim().toLowerCase().replaceAll(RegExp(r'[_\-\s]'), '');

/// 自家库判定：有 schema_meta（合并库/瘦身库都写 format 标记）或
/// 自家 videos 列（title + pic_url）——命中即**不接管**，自家识别
/// 与读取行为一字不改。
bool looksLikeOwnLibrary(Map<String, List<String>> tables) {
  final normalized = {
    for (final entry in tables.entries)
      entry.key.toLowerCase(): entry.value
          .map(normalizeForeignColumn)
          .toSet(),
  };
  if (normalized.containsKey('schema_meta')) return true;
  final videos = normalized['videos'];
  if (videos == null) return false;
  // 自家 videos(title, pic_url, category/tags/stills)；外来丽影族是
  // vod_name/vod_pic，没有 title/pic_url，两者不重叠。
  return videos.contains('title') && videos.contains('picurl');
}

/// 读整库的表与列（只读一次 sqlite_master + PRAGMA）。
Future<Map<String, List<String>>> readForeignTables(Database db) async {
  final rows = await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = 'table' "
    "AND name NOT LIKE 'sqlite_%' ORDER BY name",
  );
  final out = <String, List<String>>{};
  for (final row in rows) {
    final name = row['name']?.toString() ?? '';
    if (name.isEmpty) continue;
    try {
      final cols = await db.rawQuery('PRAGMA table_info("$name")');
      out[name] = [
        for (final col in cols) col['name']?.toString() ?? '',
      ].where((c) => c.isNotEmpty).toList();
    } catch (_) {
      out[name] = const [];
    }
  }
  return out;
}

/// 认外来格式：自家优先（不接管），再走注册表指纹。
/// 认不出回 null，调用方用 [describeForeignTables] 报实际表名。
ForeignLibraryProbe? matchForeignLibrary(Map<String, List<String>> tables) {
  if (looksLikeOwnLibrary(tables)) return null;
  final normalized = {
    for (final entry in tables.entries)
      entry.key.toLowerCase(): entry.value
          .map(normalizeForeignColumn)
          .toSet(),
  };
  for (final fingerprint in _foreignRegistry) {
    final columns = normalized[fingerprint.table];
    if (columns == null) continue;
    if (!fingerprint.requiredColumns.every(columns.contains)) continue;
    return _buildProbe(fingerprint, tables);
  }
  return null;
}

ForeignLibraryProbe _buildProbe(
  _ForeignFingerprint fingerprint,
  Map<String, List<String>> tables,
) {
  // 按指纹表找原始列名（大小写与分隔符都按库里的原样保留，查库
  // 时要用原名）。
  String? real(String tableName, String normalizedName) {
    for (final entry in tables.entries) {
      if (entry.key.toLowerCase() != tableName.toLowerCase()) continue;
      for (final column in entry.value) {
        if (normalizeForeignColumn(column) == normalizedName) return column;
      }
    }
    return null;
  }

  final table = fingerprint.table;
  switch (fingerprint.format) {
    case ForeignLibraryFormat.resultsCrawler:
      final map = ForeignColumnMap(
        table: 'results',
        title: real(table, 'cleantitle') ?? real(table, 'title') ?? 'title',
        cover: real(table, 'cover'),
        playUrl: real(table, 'videourl'),
        code: real(table, 'fanhao'),
        category: real(table, 'maincate'),
        date: real(table, 'time'),
      );
      return ForeignLibraryProbe(
        format: fingerprint.format,
        label: fingerprint.label,
        map: map,
        dedupePerWork: true,
        magnetColumn: real(table, 'magnetlist'),
        remarkColumn: real(table, 'subcate') ?? real(table, 'maincate'),
      );
    case ForeignLibraryFormat.appleCmsVideos:
      final map = ForeignColumnMap(
        table: 'videos',
        title: real(table, 'vodname') ?? 'vod_name',
        cover: real(table, 'vodpic'),
        playUrl: real(table, 'vodplayurl'),
        code: real(table, 'vodid'),
        category: real(table, 'typename'),
      );
      return ForeignLibraryProbe(
        format: fingerprint.format,
        label: fingerprint.label,
        map: map,
        remarkColumn: real(table, 'vodremarks'),
      );
  }
}

/// 认不出格式时的中文说明：把库里**实际**有哪些表报出来，用户能
/// 照着说「数据在哪张表」。
String describeForeignTables(Map<String, List<String>> tables) {
  if (tables.isEmpty) return '这个库里没有任何表，可能是空库或已损坏';
  final listing = tables.keys.take(8).join('、');
  final more = tables.length > 8 ? ' 等 ${tables.length} 张表' : '';
  return '认不出这个库的格式。库里实际有这些表：$listing$more';
}

/// 把外来字段映射翻成挂载读取器认的通用映射（角色 → 实际列名）。
/// 读层拿到它之后与自家库走同一套分类/分页/搜索查询，不改库。
GenericDbTableMapping buildForeignMapping(
  ForeignLibraryProbe probe,
  Map<String, List<String>> tables,
) {
  final allColumns = <String>[
    for (final entry in tables.entries)
      if (entry.key.toLowerCase() == probe.map.table.toLowerCase())
        ...entry.value,
  ];
  return GenericDbTableMapping(
    table: probe.map.table,
    columns: {
      GenericDbRole.title: probe.map.title,
      if (probe.map.cover != null) GenericDbRole.cover: probe.map.cover!,
      if (probe.map.playUrl != null)
        GenericDbRole.playUrl: probe.map.playUrl!,
      if (probe.map.code != null) GenericDbRole.code: probe.map.code!,
      if (probe.map.category != null)
        GenericDbRole.category: probe.map.category!,
      if (probe.map.actress != null)
        GenericDbRole.actress: probe.map.actress!,
      if (probe.map.date != null) GenericDbRole.date: probe.map.date!,
    },
    allColumns: allColumns,
    idColumn: null,
  );
}

/// 按文件路径认一次外来格式（只读结构，几毫秒）。认不出回 null。
Future<ForeignLibraryProbe?> probeForeignByPath(String filePath) async {
  Database? db;
  try {
    db = await openDatabase(
      filePath,
      readOnly: true,
      singleInstance: false,
    );
    return matchForeignLibrary(await readForeignTables(db));
  } catch (_) {
    return null;
  } finally {
    await db?.close();
  }
}

// —— 女优名提取（三方关联：番号↔标题↔女优）——

/// 从标题尾段取女优名：丽影族/爬虫库的标题常以「 - 名字」结尾
/// （如「… 性交 Bianka」「… Vol.8 - Linda」）。
String? actressNameFromTitle(String title) {
  final text = title.trim();
  if (text.isEmpty) return null;
  final dashed = text.lastIndexOf(RegExp(r'\s[-\u2013\u2014]\s'));
  if (dashed > 0) {
    final tail = text.substring(dashed + 3).trim();
    if (_looksLikeName(tail)) return tail;
  }
  return null;
}

/// 从分类名取女优名：who's 系库把女优做成「XX专辑」分类（扶桑丽
/// 影库里 1000+ 个这种分类，是白捡的女优索引）。只认「专辑」后
/// 缀——「综合合集」「素人专辑」这类是分区不是人，得排掉。
String? actressNameFromCategory(String category) {
  final text = category.trim();
  if (!text.endsWith('专辑') || text.length <= 2) return null;
  final name = text.substring(0, text.length - 2).trim();
  if (_notPersonNames.contains(name)) return null;
  if (!_looksLikeName(name)) return null;
  return name;
}

/// 分类里常见、但**不是**人名的分区词（这些做「XX专辑」时是标签
/// 或分区，不能当女优名挂上去）。
const _notPersonNames = {
  '综合',
  '素人',
  '国产',
  '日本',
  '韩国',
  '欧美',
  '无码',
  '有码',
  '高清',
  '中文字幕',
  '主播',
  '网红',
  '明星',
  '学生',
  '人妻',
  '熟女',
  '巨乳',
  '合集',
  '精选',
  '热门',
  '最新',
};

bool _looksLikeName(String text) {
  if (text.length < 2 || text.length > 24) return false;
  if (RegExp(r'^\d+$').hasMatch(text)) return false;
  // 纯符号/纯 ASCII 标点的不算人名。
  if (!RegExp(r'[\u4e00-\u9fa5A-Za-z\u3040-\u30ff]').hasMatch(text)) {
    return false;
  }
  return true;
}

// —— 播放域名：现状统计与整批替换 ——

/// 一个播放域名的现状：域名＋条数。
typedef ForeignHostStat = ({String host, int count});

String _hostExpr(String column) =>
    "CASE WHEN instr(substr($column, instr($column,'://')+3),'/')>0 "
    "THEN substr(substr($column, instr($column,'://')+3),1,"
    "instr(substr($column, instr($column,'://')+3),'/')-1) "
    "ELSE substr($column, instr($column,'://')+3) END";

/// 统计外来库里的播放域名（按条数倒序，最多 [limit] 个）。
/// 只读打开，不改文件。
Future<List<ForeignHostStat>> foreignPlayHosts(
  String filePath, {
  int limit = 30,
}) async {
  final db = await openDatabase(filePath, readOnly: true, singleInstance: false);
  try {
    final tables = await readForeignTables(db);
    final probe = matchForeignLibrary(tables);
    if (probe == null) return const [];
    final column = probe.map.playUrl;
    if (column == null) return const [];
    final rows = await db.rawQuery(
      'SELECT ${_hostExpr('"$column"')} AS host, COUNT(*) AS c '
      'FROM "${probe.map.table}" WHERE "$column" LIKE \'%://%\' '
      'GROUP BY 1 ORDER BY c DESC LIMIT ?',
      [limit],
    );
    return [
      for (final row in rows)
        if ((row['host']?.toString() ?? '').trim().isNotEmpty)
          (
            host: row['host']!.toString().trim(),
            count: (row['c'] as num?)?.toInt() ?? 0,
          ),
    ];
  } finally {
    await db.close();
  }
}

/// 换域名的结果：改了多少行、涉及哪些老域名、失败原因。
class ForeignHostRewrite {
  const ForeignHostRewrite({
    required this.rowsChanged,
    required this.fromHosts,
    required this.toHost,
    this.error,
  });

  final int rowsChanged;
  final List<String> fromHosts;
  final String toHost;
  final String? error;

  bool get ok => error == null && rowsChanged > 0;
}

/// 把外来库里播放链接的 host 整批换成 [toHost]（路径、参数、目录
/// 一律不动）。
///
/// [fromHosts] 为空＝按库里出现的全部域名换（「都换成最新域名」）；
/// 传了就只换这几家——用来精确替换，不误伤别家 CDN。
///
/// 库内链接字段可能带「正片名$」前缀，替换只动 `://host/` 段。
Future<ForeignHostRewrite> rewriteForeignPlayHost(
  String filePath, {
  required String toHost,
  List<String> fromHosts = const [],
}) async {
  final target = normalizeHost(toHost);
  final hostInvalid = validateHostInput(target);
  if (hostInvalid != null) {
    return ForeignHostRewrite(
      rowsChanged: 0,
      fromHosts: fromHosts,
      toHost: target,
      error: hostInvalid,
    );
  }
  final db = await openDatabase(filePath, singleInstance: false);
  var changed = 0;
  final touched = <String>[];
  try {
    final tables = await readForeignTables(db);
    final probe = matchForeignLibrary(tables);
    if (probe == null) {
      return const ForeignHostRewrite(
        rowsChanged: 0,
        fromHosts: [],
        toHost: '',
        error: '这不是已支持的外来库，换域名只对外来库开放',
      );
    }
    final column = probe.map.playUrl;
    if (column == null) {
      return ForeignHostRewrite(
        rowsChanged: 0,
        fromHosts: const [],
        toHost: target,
        error: '这个库没有播放链接列，不需要换域名',
      );
    }
    final hosts = fromHosts.isEmpty
        ? [for (final stat in await foreignPlayHosts(filePath)) stat.host]
        : fromHosts;
    await db.transaction((txn) async {
      for (final host in hosts) {
        final clean = normalizeHost(host);
        if (clean.isEmpty || clean == target) continue;
        final like = '%://$clean/%';
        final updated = await txn.rawUpdate(
          'UPDATE "${probe.map.table}" '
          'SET "$column" = replace("$column", ?, ?) '
          'WHERE "$column" LIKE ?',
          ['://$clean/', '://$target/', like],
        );
        if (updated > 0) {
          changed += updated;
          touched.add(clean);
        }
      }
    });
  } catch (e) {
    return ForeignHostRewrite(
      rowsChanged: changed,
      fromHosts: touched,
      toHost: target,
      error: '换域名失败：$e',
    );
  } finally {
    await db.close();
  }
  return ForeignHostRewrite(
    rowsChanged: changed,
    fromHosts: touched,
    toHost: target,
  );
}

/// 去掉用户输入里的协议/路径/空格，只留域名。
String normalizeHost(String input) {
  var text = input.trim().toLowerCase();
  text = text.replaceAll(RegExp(r'^https?://'), '');
  final slash = text.indexOf('/');
  if (slash >= 0) text = text.substring(0, slash);
  final colon = text.indexOf(':');
  if (colon >= 0) text = text.substring(0, colon);
  return text.trim();
}

/// 域名合法性自检（中文原因；合法回 null）。
String? validateHostInput(String host) {
  if (host.isEmpty) return '请填新域名，例如 v.hersav.me';
  if (host.length > 100) return '域名太长，不像是域名';
  if (!RegExp(r'^[a-z0-9]([a-z0-9\-\.]*[a-z0-9])?$').hasMatch(host)) {
    return '域名只能有字母、数字、点和中划线，不要带 http:// 和路径';
  }
  if (!host.contains('.')) return '域名要带后缀，例如 v.hersav.me';
  return null;
}

/// 从在线库（已导入的女优库/瘦身库）读出当前最新的播放域名：取
/// http(s) 播放链接里出现最多的一家。
///
/// 「在线数据库就是最新播放链接域名」——用户口径：本地库域名过
/// 期时，照在线库现用的域名换。
Future<String?> latestOnlinePlayHost(String onlineDbPath) async {
  try {
    final db = await openDatabase(
      onlineDbPath,
      readOnly: true,
      singleInstance: false,
    );
    try {
      final rows = await db.rawQuery(
        "SELECT ${_hostExpr('play_url')} AS host, COUNT(*) AS c "
        "FROM video_play_urls WHERE play_url LIKE 'http%' "
        "GROUP BY 1 ORDER BY c DESC LIMIT 1",
      );
      if (rows.isEmpty) return null;
      final host = rows.first['host']?.toString().trim() ?? '';
      return host.isEmpty ? null : host;
    } finally {
      await db.close();
    }
  } catch (_) {
    // 在线库没导入/结构不同：不给默认域名，让用户手填。
    return null;
  }
}
