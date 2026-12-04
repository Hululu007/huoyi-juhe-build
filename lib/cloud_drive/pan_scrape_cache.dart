/// 网盘刮削持久缓存（调查 §4.6：结果落库缓存、增量刮、
/// 失败负缓存）：SharedPreferences 单键 JSON，按「网盘条
/// 目 ID」存一份、按「刮后番号/TMDB 标识」再索引一份——
/// 同一番号换个文件夹出现直接命中，不重复打站点。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'pan_scrape_models.dart';

/// 一条缓存记录：meta 为 null 表示负缓存（刮过但没刮到）。
class PanScrapeCacheRecord {
  const PanScrapeCacheRecord({
    required this.atMs,
    required this.identityKey,
    this.meta,
    this.archivedCategory = '',
    this.fileName = '',
    this.folderId = '',
    this.folderPath = '',
    this.categoryId = '',
  });

  final int atMs;
  final String identityKey;
  final PanScrapedMeta? meta;

  /// 刮削当次判定的归档分类 id（S6 新增）：代次失效判
  /// 「无证据默认电视剧」要用它（见
  /// [panApplyScrapeInvalidation]）。老记录无此字段为空
  /// 串，失效判定对空分类一律保守保留。
  final String categoryId;

  /// 原始文件名（2026-11-30 镜像批件①）：海报墙点卡直达
  /// 靠它给引擎种条目（引擎详情/播放只认文件名重建的条
  /// 目）。老记录没有这个字段、读回为空串，点卡时如实提
  /// 示、进文件夹打开一次即由重刮补上。
  final String fileName;

  /// 归档标记（2026-11-28 补移动批）：本条目已被真实移动
  /// 归入的分类 id；空 = 未归档。归档幂等靠它：标记与目
  /// 标分类一致时重复执行直接跳过、不重复移。
  final String archivedCategory;

  /// 条目当前所在文件夹 id（2026-11-30 自动整理批）：刮
  /// 削发现时按发现位置写入、整理移动成功后按新位置改
  /// 写——「移动后同步更新刮削记录的位置」的落点。空 =
  /// 还没记过位置（老存档兼容）。播放/海报墙凭条目键取
  /// 数、不依赖本字段，位置只作记账与整理规划的依据。
  final String folderId;

  /// 条目当前所在文件夹全路径（根下相对、段以 / 连，根
  /// 目录为空串），与 [folderId] 同步维护。
  final String folderPath;

  bool get isNegative => meta == null;

  PanScrapeCacheRecord withArchivedCategory(String categoryId) =>
      PanScrapeCacheRecord(
        atMs: atMs,
        identityKey: identityKey,
        meta: meta,
        archivedCategory: categoryId,
        fileName: fileName,
        folderId: folderId,
        folderPath: folderPath,
        categoryId: this.categoryId,
      );

  PanScrapeCacheRecord withLocation(String folderId, String folderPath) =>
      PanScrapeCacheRecord(
        atMs: atMs,
        identityKey: identityKey,
        meta: meta,
        archivedCategory: archivedCategory,
        fileName: fileName,
        folderId: folderId,
        folderPath: folderPath,
        categoryId: categoryId,
      );

  Map<String, dynamic> toJson() => {
    'at': atMs,
    'idk': identityKey,
    'meta': meta?.toJson(),
    if (archivedCategory.isNotEmpty) 'arc': archivedCategory,
    if (fileName.isNotEmpty) 'fn': fileName,
    if (folderId.isNotEmpty) 'fid': folderId,
    if (folderPath.isNotEmpty) 'fpath': folderPath,
    if (categoryId.isNotEmpty) 'cat': categoryId,
  };

  factory PanScrapeCacheRecord.fromJson(Map<String, dynamic> json) {
    final rawMeta = json['meta'];
    return PanScrapeCacheRecord(
      atMs: (json['at'] as num?)?.toInt() ?? 0,
      identityKey: json['idk']?.toString() ?? '',
      meta: rawMeta is Map<String, dynamic>
          ? PanScrapedMeta.fromJson(rawMeta)
          : null,
      archivedCategory: json['arc']?.toString() ?? '',
      fileName: json['fn']?.toString() ?? '',
      folderId: json['fid']?.toString() ?? '',
      folderPath: json['fpath']?.toString() ?? '',
      categoryId: json['cat']?.toString() ?? '',
    );
  }
}

/// 刮削缓存当前代次（S6，对齐火蚁 scrape_store 的代次制
/// 度）：落盘信封带 generation。刮削口径大改（分类误判修
/// 复等）时递增——老代次（含无信封的旧格式，视为代次 0）
/// 加载时按误判类别失效（见 [panApplyScrapeInvalidation]）：
/// 只清刮错的，刮好的成人记录逐字保留，不许因代次切换
/// 整体清库（火蚁 2026-12-01 定版，本壳同口径）。
const int panScrapeCacheGeneration = 1;

/// 容器/分类夹名：这类文件夹是拿来装东西的分类容器、不
/// 是作品本身——夹名恰好是分类词/归档分类名/广告集中夹
/// 名时判容器（对齐火蚁 containerFolderNames，按本壳分
/// 类名单适配）。命中即不出作品记录。
const Set<String> panScrapeContainerFolderNames = {
  '全部',
  '未识别',
  '高清有码',
  '高清无码',
  '有码',
  '无码',
  '国产',
  '国产成人',
  '欧美',
  '素人',
  '自拍',
  'FC2',
  '电影',
  '电视剧',
  '动漫',
  '动画',
  '综艺',
  '纪录片',
  '广告',
  '广告·未识别',
  '媒体库',
};

bool panIsContainerFolderName(String rawName) {
  final name = rawName
      .trim()
      .replaceAll(RegExp(r'[\[\]【】()（）]'), '')
      .trim();
  if (name.isEmpty) return false;
  return panScrapeContainerFolderNames.contains(name);
}

/// 一次按误判类别失效的结果计数。
class PanScrapeInvalidationResult {
  const PanScrapeInvalidationResult({
    this.kept = 0,
    this.deletedPseudoWorks = 0,
    this.deletedDefaultTv = 0,
    this.fieldCleansed = 0,
  });

  final int kept;
  final int deletedPseudoWorks;
  final int deletedDefaultTv;
  final int fieldCleansed;

  int get deleted => deletedPseudoWorks + deletedDefaultTv;
}

String _panTitleKeyForMatch(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

/// 标题对账（代次失效的年份清洗用）：候选标题与文件名归
/// 一钥匙互含才算对得上（口径对齐火蚁 scrapeTitleMatches）。
bool _panTitleMatchesKey(String title, String normalizedKey) {
  final candidate = _panTitleKeyForMatch(title);
  if (candidate.isEmpty || normalizedKey.length < 2) return false;
  return candidate.contains(normalizedKey) ||
      normalizedKey.contains(candidate);
}

/// 按误判类别失效（纯函数，代次切换时对老代次记录跑一
/// 次；判定对齐火蚁 applyScrapeInvalidation，按本壳记录
/// 形态适配）：
/// 1. 文件名命中容器夹名的记录＝伪作品，直接删；
/// 2. 成人记录（稳定钥匙 code:/cid: 前缀——番号正路与国
///    产/素人/自拍等关键词＋站点证据自洽的）逐字保留；
/// 3. film 记录里分类落「电视剧」但稳定钥匙里没有季号
///    证据的＝无证据默认电视剧，删记录待重刮（分类字段
///    缺失的老记录判不了，保守保留）；
/// 4. film 记录元数据标题与文件名对不上（错配落账）且带
///    裸年份的，只清年份（releaseDate 是裸年份时清空）
///    并标过期（atMs 归零，下轮按新规重取），本体保留。
/// 其余记录（负缓存、电影、动漫、有季号证据的电视剧等）
/// 原样保留。
(Map<String, PanScrapeCacheRecord>, PanScrapeInvalidationResult)
panApplyScrapeInvalidation(Map<String, PanScrapeCacheRecord> input) {
  final out = <String, PanScrapeCacheRecord>{};
  var kept = 0;
  var pseudo = 0;
  var defaultTv = 0;
  var cleansed = 0;
  final bareYear = RegExp(r'^(?:19|20)\d{2}$');
  for (final entry in input.entries) {
    final record = entry.value;
    if (record.fileName.isNotEmpty &&
        panIsContainerFolderName(record.fileName)) {
      pseudo++;
      continue;
    }
    final key = record.identityKey;
    if (key.startsWith('code:') || key.startsWith('cid:')) {
      out[entry.key] = record;
      kept++;
      continue;
    }
    if (key.startsWith('film:')) {
      // film 稳定钥匙：film:<归一剧名>|<年份>|<季>。
      final segments = key.substring(5).split('|');
      final season = segments.length >= 3 ? segments[2] : '';
      if (record.categoryId == 'tv' && season.isEmpty) {
        defaultTv++;
        continue;
      }
      final meta = record.meta;
      if (meta != null &&
          meta.title.isNotEmpty &&
          bareYear.hasMatch(meta.releaseDate.trim()) &&
          segments.isNotEmpty &&
          !_panTitleMatchesKey(meta.title, segments[0])) {
        out[entry.key] = PanScrapeCacheRecord(
          atMs: 0,
          identityKey: record.identityKey,
          meta: PanScrapedMeta(
            title: meta.title,
            originalTitle: meta.originalTitle,
            cover: meta.cover,
            poster: meta.poster,
            coverNoWatermark: meta.coverNoWatermark,
            stills: meta.stills,
            overview: meta.overview,
            actresses: meta.actresses,
            actressAvatars: meta.actressAvatars,
            rating: meta.rating,
            releaseDate: '',
            series: meta.series,
            maker: meta.maker,
            director: meta.director,
            durationMinutes: meta.durationMinutes,
            code: meta.code,
            tmdbId: meta.tmdbId,
            sourceSite: meta.sourceSite,
            fieldSources: meta.fieldSources,
          ),
          archivedCategory: record.archivedCategory,
          fileName: record.fileName,
          folderId: record.folderId,
          folderPath: record.folderPath,
          categoryId: record.categoryId,
        );
        cleansed++;
        kept++;
        continue;
      }
    }
    out[entry.key] = record;
    kept++;
  }
  return (
    out,
    PanScrapeInvalidationResult(
      kept: kept,
      deletedPseudoWorks: pseudo,
      deletedDefaultTv: defaultTv,
      fieldCleansed: cleansed,
    ),
  );
}

/// 缓存存取（可整体注入内存实现供测试）。
abstract class PanScrapeCache {
  Future<PanScrapeCacheRecord?> byItem(String itemKey);
  Future<PanScrapeCacheRecord?> byIdentity(String identityKey);

  /// 全部记录快照（条目键 → 记录），只读。媒体库海报墙
  /// 枚举刮削成果组墙用；不改任何既有读写语义。
  Future<Map<String, PanScrapeCacheRecord>> allRecords();

  /// 写一条记录。[fileName] 是原始文件名（海报墙直达种子
  /// 用）；为空时保留旧记录已有的文件名，不冲掉。
  /// [categoryId] 是当次判定分类（代次失效判定用）；为空
  /// 时同钥匙旧记录的分类保留。
  Future<void> put(
    String itemKey,
    String identityKey,
    PanScrapedMeta? meta, {
    String fileName = '',
    String categoryId = '',
  });

  /// 给条目打归档标记（记录不存在时不动）。同一条目重复
  /// 刮削（put 覆盖）时，只要识别钥匙没变，标记保留——
  /// 幂等不因重刮失效；钥匙变了（改名/换内容）标记作废。
  Future<void> markArchived(String itemKey, String categoryId);

  /// 同步条目的当前位置（记录不存在时不动）：刮削发现
  /// 时按发现位置对齐、整理移动成功后按新位置改写。put
  /// 覆盖时与归档标记同口径——钥匙没变保留位置（位置的
  /// 权威更新走本方法，put 不猜位置）。
  Future<void> markLocation(String itemKey, String folderId, String folderPath);
  Future<void> remove(String itemKey);
}

/// SharedPreferences 实现：容量上限淘汰（maxEntries 为
/// 正值时）；maxEntries <= 0 = 不限、永不淘汰（2026-12-04
/// 用户令刮削数据无限，出厂默认走这条）。
class PanScrapePrefsCache implements PanScrapeCache {
  PanScrapePrefsCache({
    Future<SharedPreferences> Function()? prefsProvider,
    this.maxEntries = 0,
    int Function()? nowMs,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance,
       _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  static const String storageKey = 'fanren_pan_scrape_cache_v1';

  final Future<SharedPreferences> Function() _prefsProvider;

  /// 容量上限：<= 0 表示不限。
  final int maxEntries;
  final int Function() _nowMs;

  Map<String, PanScrapeCacheRecord>? _items;
  Map<String, String>? _identityIndex;

  Future<void> _ensureLoaded() async {
    if (_items != null) return;
    _items = {};
    _identityIndex = {};
    try {
      final prefs = await _prefsProvider();
      final raw = prefs.getString(storageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      // 代次校验：无 generation 键的旧信封视为代次 0；代
      // 次低于当前时先全量读入、再按误判类别失效（刮好
      // 的成人记录保留），失效后以当前代次信封落盘，升
      // 级只发生一次。代次不低于当前的原样读入。
      final storedGeneration = (decoded['generation'] as num?)?.toInt() ?? 0;
      final items = decoded['items'];
      if (items is Map) {
        for (final entry in items.entries) {
          final value = entry.value;
          if (value is Map<String, dynamic>) {
            final record = PanScrapeCacheRecord.fromJson(value);
            _items![entry.key.toString()] = record;
            if (record.identityKey.isNotEmpty) {
              _identityIndex![record.identityKey] = entry.key.toString();
            }
          }
        }
      }
      if (storedGeneration < panScrapeCacheGeneration) {
        final (survivors, _) = panApplyScrapeInvalidation(_items!);
        _items = survivors;
        _identityIndex = {
          for (final entry in survivors.entries)
            if (entry.value.identityKey.isNotEmpty)
              entry.value.identityKey: entry.key,
        };
        await _persist();
      }
    } catch (_) {
      _items = {};
      _identityIndex = {};
    }
  }

  Future<void> _persist() async {
    try {
      final prefs = await _prefsProvider();
      await prefs.setString(
        storageKey,
        jsonEncode({
          'generation': panScrapeCacheGeneration,
          'items': {
            for (final entry in _items!.entries)
              entry.key: entry.value.toJson(),
          },
        }),
      );
    } catch (_) {
      // 缓存写失败不挡刮削主流程。
    }
  }

  @override
  Future<Map<String, PanScrapeCacheRecord>> allRecords() async {
    await _ensureLoaded();
    return Map.unmodifiable(_items!);
  }

  @override
  Future<PanScrapeCacheRecord?> byItem(String itemKey) async {
    await _ensureLoaded();
    return _items![itemKey];
  }

  @override
  Future<PanScrapeCacheRecord?> byIdentity(String identityKey) async {
    await _ensureLoaded();
    final itemKey = _identityIndex![identityKey];
    if (itemKey == null) return null;
    return _items![itemKey];
  }

  @override
  Future<void> put(
    String itemKey,
    String identityKey,
    PanScrapedMeta? meta, {
    String fileName = '',
    String categoryId = '',
  }) async {
    await _ensureLoaded();
    final previous = _items![itemKey];
    _items![itemKey] = PanScrapeCacheRecord(
      atMs: _nowMs(),
      identityKey: identityKey,
      meta: meta,
      // 归档标记保留：同一条目、同一识别钥匙的重刮不冲掉
      // 已归档标记（幂等）；钥匙变了标记自然作废。
      archivedCategory:
          previous != null && previous.identityKey == identityKey
          ? previous.archivedCategory
          : '',
      fileName: fileName.isNotEmpty ? fileName : (previous?.fileName ?? ''),
      // 位置同口径保留：put 不知道条目现在在哪，位置由
      // markLocation 按发现/移动事实维护。
      folderId: previous != null && previous.identityKey == identityKey
          ? previous.folderId
          : '',
      folderPath: previous != null && previous.identityKey == identityKey
          ? previous.folderPath
          : '',
      // 分类记账同口径：本次给了就用本次的，没给且钥匙
      // 没变保留旧分类（代次失效判定靠它）。
      categoryId: categoryId.isNotEmpty
          ? categoryId
          : (previous != null && previous.identityKey == identityKey
                ? previous.categoryId
                : ''),
    );
    if (identityKey.isNotEmpty) _identityIndex![identityKey] = itemKey;
    while (maxEntries > 0 && _items!.length > maxEntries) {
      final victim = _evictionVictim();
      _items!.remove(victim.key);
      if (victim.value.identityKey.isNotEmpty) {
        _identityIndex!.remove(victim.value.identityKey);
      }
    }
    await _persist();
  }

  /// 容量淘汰顺序（2026-12-04 四端同修）：负记录先走（本
  /// 来就会到期重试），其次未归档的正记录按最旧，已归档
  /// （进了媒体库）的正记录最后才动——媒体库条目的刮削
  /// 记录不许被容量淘汰悄悄抹掉、日后又整条重刮。
  MapEntry<String, PanScrapeCacheRecord> _evictionVictim() {
    MapEntry<String, PanScrapeCacheRecord>? oldestNegative;
    MapEntry<String, PanScrapeCacheRecord>? oldestUnarchived;
    MapEntry<String, PanScrapeCacheRecord>? oldestAny;
    for (final entry in _items!.entries) {
      if (oldestAny == null || entry.value.atMs < oldestAny.value.atMs) {
        oldestAny = entry;
      }
      if (entry.value.isNegative) {
        if (oldestNegative == null ||
            entry.value.atMs < oldestNegative.value.atMs) {
          oldestNegative = entry;
        }
      } else if (entry.value.archivedCategory.isEmpty) {
        if (oldestUnarchived == null ||
            entry.value.atMs < oldestUnarchived.value.atMs) {
          oldestUnarchived = entry;
        }
      }
    }
    return (oldestNegative ?? oldestUnarchived ?? oldestAny)!;
  }

  @override
  Future<void> markArchived(String itemKey, String categoryId) async {
    await _ensureLoaded();
    final previous = _items![itemKey];
    if (previous == null) return;
    _items![itemKey] = previous.withArchivedCategory(categoryId);
    await _persist();
  }

  @override
  Future<void> markLocation(
    String itemKey,
    String folderId,
    String folderPath,
  ) async {
    await _ensureLoaded();
    final previous = _items![itemKey];
    if (previous == null) return;
    if (previous.folderId == folderId && previous.folderPath == folderPath) {
      return;
    }
    _items![itemKey] = previous.withLocation(folderId, folderPath);
    await _persist();
  }

  @override
  Future<void> remove(String itemKey) async {
    await _ensureLoaded();
    final removed = _items!.remove(itemKey);
    if (removed != null && removed.identityKey.isNotEmpty) {
      _identityIndex!.remove(removed.identityKey);
    }
    await _persist();
  }
}

/// 内存实现（测试用，语义与持久实现一致）。
class PanScrapeMemoryCache implements PanScrapeCache {
  PanScrapeMemoryCache({int Function()? nowMs})
    : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final int Function() _nowMs;
  final _items = <String, PanScrapeCacheRecord>{};
  final _identityIndex = <String, String>{};

  @override
  Future<Map<String, PanScrapeCacheRecord>> allRecords() async =>
      Map.unmodifiable(_items);

  @override
  Future<PanScrapeCacheRecord?> byItem(String itemKey) async => _items[itemKey];

  @override
  Future<PanScrapeCacheRecord?> byIdentity(String identityKey) async {
    final itemKey = _identityIndex[identityKey];
    return itemKey == null ? null : _items[itemKey];
  }

  @override
  Future<void> put(
    String itemKey,
    String identityKey,
    PanScrapedMeta? meta, {
    String fileName = '',
    String categoryId = '',
  }) async {
    final previous = _items[itemKey];
    _items[itemKey] = PanScrapeCacheRecord(
      atMs: _nowMs(),
      identityKey: identityKey,
      meta: meta,
      archivedCategory:
          previous != null && previous.identityKey == identityKey
          ? previous.archivedCategory
          : '',
      fileName: fileName.isNotEmpty ? fileName : (previous?.fileName ?? ''),
      folderId: previous != null && previous.identityKey == identityKey
          ? previous.folderId
          : '',
      folderPath: previous != null && previous.identityKey == identityKey
          ? previous.folderPath
          : '',
      // 分类记账同口径：本次给了就用本次的，没给且钥匙
      // 没变保留旧分类（代次失效判定靠它）。
      categoryId: categoryId.isNotEmpty
          ? categoryId
          : (previous != null && previous.identityKey == identityKey
                ? previous.categoryId
                : ''),
    );
    if (identityKey.isNotEmpty) _identityIndex[identityKey] = itemKey;
  }

  @override
  Future<void> markArchived(String itemKey, String categoryId) async {
    final previous = _items[itemKey];
    if (previous == null) return;
    _items[itemKey] = previous.withArchivedCategory(categoryId);
  }

  @override
  Future<void> markLocation(
    String itemKey,
    String folderId,
    String folderPath,
  ) async {
    final previous = _items[itemKey];
    if (previous == null) return;
    _items[itemKey] = previous.withLocation(folderId, folderPath);
  }

  @override
  Future<void> remove(String itemKey) async {
    final removed = _items.remove(itemKey);
    if (removed != null) _identityIndex.remove(removed.identityKey);
  }
}
