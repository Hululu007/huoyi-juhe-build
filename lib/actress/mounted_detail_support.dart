// 挂载库作品详情支撑层（2026-12-04 真机四报件四）：
//
// 用户令：本地数据库（挂载库）点视频卡进的详情页，要与
// 影视区视频列表卡片的详情页一样——废掉原「挂载库简易
// 模式」详情页，改走影视区标准详情页（SeriesDetailPage，
// FongMiTV 式）。本文件承接原简易页的两套可复用逻辑：
//
// - 按需补全（原简易页的补数原则并进标准路）：库里字段
//   （分类/标题/封面/播放链接）作首屏带入；其余信息沿标
//   准页打开时按需补——本支撑的 enrich 仍按「只补缺的/
//   坏的、好的不动、修过写覆盖层不再重取」跑，产出经
//   标准页的 siteDetailLoader 通道供简介/附加信息/剧照；
//   演员/标签由标准页自带的 CodeMeta＋番号补全链同源补
//   （与原简易页用的是同一套 JavDB/CodeMeta 来源）。
// - 播放分发：点集按下标走本支撑——普通集先探活、死链
//   按番号走跨站索引链替换并写回覆盖层、磁力集走 115
//   离线链，断点作用域与原简易页一致（mounted|<path>|
//   <rowKey>），行为逐项与原页对齐，只换落点不换行为。

import 'dart:async';

import 'package:flutter/material.dart';

import '../models/media_item.dart' show Chapter;
import '../models/playlet_comment.dart';
import '../models/series_detail.dart';
import '../pages/series_detail_page.dart';
import '../services/film_detail_fill.dart';
import 'actress_adapter_models.dart';
import 'actress_adapter_player.dart';
import 'actress_adapter_repository.dart';
import 'actress_adapter_store.dart';
import 'actress_crosssite_probe.dart';
import 'actress_magnet_enrich.dart';
import 'actress_magnet_play.dart';
import 'actress_models.dart';
import 'actress_online_detail.dart';
import 'actress_online_lines.dart';
import 'actress_online_parse.dart';
import 'actress_online_sources.dart';
import 'actress_play.dart';
import 'code_meta_section.dart';
import 'jav_code_meta.dart';
import 'javdb_api.dart';
import 'mounted_library.dart';

typedef MountedCodeMetaLoader =
    Future<CodeMeta?> Function({
      required String dramaId,
      required String title,
      required String sourceId,
    });

typedef MountedStillsLoader =
    Future<List<String>> Function({required String code, JavdbApiClient? client});

typedef MountedReplacementProbe =
    Future<List<ActressPlayCandidate>> Function(String avId);

typedef MountedPlayHandler =
    void Function(DramaDetail detail, int initialIndex);

/// 打开挂载库作品的标准详情页（件四落点）：三个点卡入口
/// （挂载库列表、演员库分类作品页的挂载条目、女优库页的
/// 挂载汇总条目）共用。库内字段作首屏，播放集全量带入
/// 作选集，点集经 [MountedDetailSupport] 分发。
Future<void> openMountedLibraryDetail(
  BuildContext context, {
  required String mountPath,
  required MountedLibraryItem item,
  required AppRepository repository,
  required LocalStore store,
  MountedOverlayStore? overlayStore,
  JavdbApiClient Function()? javdbClientFactory,
  MountedCodeMetaLoader? codeMetaLoader,
  MountedStillsLoader? stillsLoader,
  MountedReplacementProbe? replacementProbe,
  MountedPlayProbe? playProbe,
  MagnetLineLauncher? magnetLauncher,
  MountedPlayHandler? onPlay,
  Future<FilmDetailFill> Function(String code, CodeMeta? meta)? filmFillLoader,
}) async {
  final support = MountedDetailSupport(
    mountPath: mountPath,
    item: item,
    repository: repository,
    store: store,
    overlayStore: overlayStore,
    javdbClientFactory: javdbClientFactory,
    codeMetaLoader: codeMetaLoader,
    stillsLoader: stillsLoader,
    replacementProbe: replacementProbe,
    playProbe: playProbe,
    magnetLauncher: magnetLauncher,
    onPlay: onPlay,
  );
  await support.loadOverlay();
  if (!context.mounted) return;
  final current = support.currentItem;
  final chapters = <Chapter>[
    for (var i = 0; i < current.episodes.length; i++)
      Chapter(
        itemId: 'mounted-ep-$i',
        title: current.episodes[i].displayName,
        volumeName: current.episodes[i].sourceLabel,
      ),
  ];
  final seriesId = 'mounted:$mountPath|${item.rowKey}';
  final initialDetail = SeriesDetail(
    seriesId: seriesId,
    title: current.displayTitle,
    cover: current.displayCover,
    episodeLabel: item.category,
    episodeCount: chapters.length,
  );
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SeriesDetailPage(
        seriesId: seriesId,
        kind: 'video',
        title: current.displayTitle,
        cover: current.displayCover,
        episodes: chapters,
        initialDetail: initialDetail,
        seriesLoader: (_) async => initialDetail,
        commentLoader: (_) async => const PlayletCommentPage(),
        directoryLoader: (_) async => [chapters],
        inlineVideoPlayback: false,
        onPlayEpisode: (index) =>
            unawaited(support.playEpisode(context, index)),
        siteDetailLoader: (_) => support.loadSiteDetail(),
        // 番号补全通道：挂载补全的结果优先；挂载侧什么都
        // 没补到时回落标准页原生的番号补全（同一通道的
        // 既有行为，不另造一套）。
        filmFillLoader:
            filmFillLoader ??
            (code, meta) async {
              final mounted = await support.loadFill();
              final mountedEmpty =
                  mounted.maker.isEmpty &&
                  mounted.director.isEmpty &&
                  mounted.cast.isEmpty &&
                  mounted.stills.isEmpty &&
                  mounted.synopsis.isEmpty &&
                  mounted.releaseDate.isEmpty &&
                  mounted.score.isEmpty &&
                  mounted.cover.isEmpty;
              if (!mountedEmpty || code.isEmpty) return mounted;
              try {
                return await fillFilmDetailByCode(code: code, codeMeta: meta);
              } catch (_) {
                return mounted;
              }
            },
      ),
    ),
  );
}

/// 挂载库作品的补全＋播放支撑（原简易详情页逻辑迁入，
/// 与页面解耦：补全产出喂标准页的 siteDetailLoader，
/// 播放由标准页的 onPlayEpisode 回调进来）。
class MountedDetailSupport {
  MountedDetailSupport({
    required this.mountPath,
    required this.item,
    required this.repository,
    required this.store,
    this.overlayStore,
    this.javdbClientFactory,
    this.codeMetaLoader,
    this.stillsLoader,
    this.replacementProbe,
    this.playProbe,
    this.magnetLauncher,
    this.onPlay,
    this.onNotice,
  }) {
    _overlay = item.overlay;
    _code = _resolveCode(_overlay);
  }

  final String mountPath;
  final MountedLibraryItem item;
  final AppRepository repository;
  final LocalStore store;

  // —— 测试注入口（生产走默认接线） ——
  final MountedOverlayStore? overlayStore;
  final JavdbApiClient Function()? javdbClientFactory;
  final MountedCodeMetaLoader? codeMetaLoader;
  final MountedStillsLoader? stillsLoader;
  final MountedReplacementProbe? replacementProbe;
  final MountedPlayProbe? playProbe;
  final MagnetLineLauncher? magnetLauncher;
  final MountedPlayHandler? onPlay;

  /// 播放侧中文提示出口（缺省走 SnackBar；测试可注入收集）。
  final void Function(BuildContext context, String message)? onNotice;

  MountedRowOverlay? _overlay;
  bool _playBusy = false;
  String? _code;

  MountedOverlayStore get _overlayStore =>
      overlayStore ?? MountedOverlayStore.instance;

  MountedLibraryItem get currentItem => item.withOverlay(_overlay);
  String get _title => currentItem.displayTitle;
  String get _cover => currentItem.displayCover;
  List<MountedPlayEpisode> get _episodes => currentItem.episodes;

  /// 进页先读覆盖层（列表页已叠加过时 item.overlay 自带，
  /// 不重复读）。
  Future<void> loadOverlay() async {
    if (_overlay != null) return;
    final stored = await _overlayStore.read(mountPath, item.rowKey);
    if (stored != null) {
      _overlay = stored;
      _code = _resolveCode(stored);
    }
  }

  String? _resolveCode(MountedRowOverlay? overlay) {
    final fromOverlay = overlay?.code.trim() ?? '';
    if (fromOverlay.isNotEmpty) return fromOverlay;
    return extractAvId(title: item.title, id: item.code, sourceId: item.code) ??
        extractAvId(title: overlay?.title ?? '', id: '', sourceId: '');
  }

  JavdbApiClient _client() => javdbClientFactory?.call() ?? JavdbApiClient();

  Future<CodeMeta?> _loadCodeMeta({
    required String title,
    required String sourceId,
  }) {
    final injected = codeMetaLoader;
    if (injected != null) {
      return injected(
        dramaId: 'mounted:${item.rowKey}',
        title: title,
        sourceId: sourceId,
      );
    }
    return loadCodeMetaForDrama(
      dramaId: 'mounted:${item.rowKey}',
      title: title,
      sourceId: sourceId,
      dbCastLoader: (_) async => emptyDbCodeCast,
    );
  }

  /// 标准页 siteDetailLoader 的产出：先跑按需补全，再把
  /// 覆盖层按标准页认的字段词表映射过去（actress=演员行、
  /// tags/category=分类片、director=导演、year=状态行、
  /// source=线路名、synopsis=简介、stills=剧照）——标准页
  /// 只读这套词表，通用附加行不经此通道（走 [loadFill]
  /// 的信息卡通道）。补全全链失败时只缺信息、不报错。
  Future<FilmSiteDetail> loadSiteDetail() async {
    await loadOverlay();
    final overlay = await enrich();
    final info = {for (final row in overlay.extraInfo) row.$1: row.$2};
    final lineNames = <String>{
      for (final episode in currentItem.episodes)
        if (episode.sourceLabel.trim().isNotEmpty) episode.sourceLabel.trim(),
    };
    return FilmSiteDetail(
      synopsis: overlay.synopsis,
      extra: {
        'category': item.category,
        if (overlay.cast.isNotEmpty)
          'actress': overlay.cast.map((actor) => actor.name).join('、'),
        if (overlay.tags.isNotEmpty) 'tags': overlay.tags.join(','),
        if ((info['导演'] ?? '').isNotEmpty) 'director': info['导演']!,
        if (overlay.dateText.isNotEmpty)
          'year': overlay.dateText.length >= 4
              ? overlay.dateText.substring(0, 4)
              : overlay.dateText,
        if (lineNames.isNotEmpty) 'source': lineNames.join(','),
      },
      stills: overlay.stills,
    );
  }

  /// 标准页 filmFillLoader 的产出（信息卡通道：番号/发行
  /// 日期/制作商/评分/导演/演员/标签/剧照）：把挂载补全
  /// 的结果按 FilmDetailFill 的形状交出去。页面只在标题/
  /// 备注里提到番号时才调这条通道，调不到时信息卡不出、
  /// 其余资料走 [loadSiteDetail] 通道照常（与标准页对
  /// 无番号条目自身的既有行为一致）。
  Future<FilmDetailFill> loadFill() async {
    await loadOverlay();
    final overlay = await enrich();
    final info = {for (final row in overlay.extraInfo) row.$1: row.$2};
    var score = '';
    var scoreCount = 0;
    final scoreMatch = RegExp(
      r'([0-9]+(?:\.[0-9]+)?)\s*(?:（共\s*([0-9]+)\s*人评分）)?',
    ).firstMatch(overlay.scoreText);
    if (scoreMatch != null) {
      score = scoreMatch.group(1) ?? '';
      scoreCount = int.tryParse(scoreMatch.group(2) ?? '') ?? 0;
    }
    return FilmDetailFill(
      code: _code ?? '',
      cover: overlay.cover ?? '',
      synopsis: overlay.synopsis,
      cast: [
        for (final actor in overlay.cast)
          FilmFillCast(name: actor.name, avatar: actor.avatar),
      ],
      director: info['导演'] ?? '',
      maker: info['制作商'] ?? info['厂商'] ?? '',
      releaseDate: overlay.dateText,
      score: score,
      scoreCount: scoreCount,
      tags: overlay.tags,
      stills: overlay.stills,
    );
  }

  // —— 按需补全：只补缺/坏且未查结的字段（原简易页同逻辑） ——

  Future<MountedRowOverlay> enrich() async {
    var overlay = _overlay ?? const MountedRowOverlay();
    final settled = {...overlay.settled};
    var dirty = false;
    void mark(String field) {
      if (settled.add(field)) dirty = true;
    }

    final code = _code;
    final titleBroken =
        overlay.title == null && mountedTitleLooksBroken(item.title);
    final coverBroken =
        overlay.cover == null && mountedCoverLooksBroken(item.cover);
    final needJavdb =
        titleBroken ||
        coverBroken ||
        !settled.contains('date') ||
        !settled.contains('score') ||
        !settled.contains('tags') ||
        !settled.contains('stills') ||
        !settled.contains('extra') ||
        !settled.contains('cast');

    if (needJavdb) {
      final client = _client();
      final hit = await _findJavdbMovie(client, code, item.title);
      if (hit != null) {
        JavdbMovieExtra? extra;
        try {
          extra = await client.movieExtra(hit.id);
        } catch (_) {
          extra = null;
        }
        if (titleBroken) {
          final siteTitle = hit.title.trim();
          if (siteTitle.isNotEmpty && !mountedTitleLooksBroken(siteTitle)) {
            overlay = overlay.copyWith(title: siteTitle);
            dirty = true;
          }
        }
        if (coverBroken) {
          var poster = hit.coverUrl.trim();
          final extraPoster = (extra?.poster ?? '').trim();
          if (extraPoster.isNotEmpty) poster = extraPoster;
          if (poster.isNotEmpty && !mountedCoverLooksBroken(poster)) {
            overlay = overlay.copyWith(cover: poster);
            dirty = true;
          }
        }
        if (!settled.contains('date')) {
          if (hit.releaseDate.trim().isNotEmpty) {
            overlay = overlay.copyWith(dateText: hit.releaseDate.trim());
            dirty = true;
          }
          mark('date');
        }
        if (extra != null) {
          if (!settled.contains('score')) {
            final score = extra.score.trim();
            if (score.isNotEmpty) {
              overlay = overlay.copyWith(
                scoreText: extra.scoreCount > 0
                    ? '评分 $score（共 ${extra.scoreCount} 人评分）'
                    : '评分 $score',
              );
              dirty = true;
            }
            mark('score');
          }
          if (!settled.contains('tags')) {
            if (extra.tags.isNotEmpty) {
              overlay = overlay.copyWith(tags: extra.tags);
              dirty = true;
            }
            mark('tags');
          }
          if (!settled.contains('extra')) {
            if (extra.extraInfo.isNotEmpty) {
              overlay = overlay.copyWith(extraInfo: extra.extraInfo);
              dirty = true;
            }
            mark('extra');
          }
          if (!settled.contains('stills')) {
            final stills = <String>{
              ...extra.stills,
              ...hit.previewImages,
            }.where((url) => url.trim().isNotEmpty).toList();
            if (stills.isNotEmpty) {
              overlay = overlay.copyWith(stills: stills);
              dirty = true;
            }
            mark('stills');
          }
          if (!settled.contains('cast') && extra.actors.isNotEmpty) {
            overlay = overlay.copyWith(
              cast: [
                for (final actor in extra.actors)
                  (name: actor.name, avatar: actor.avatarUrl),
              ],
            );
            dirty = true;
            mark('cast');
          }
        }
      }
    }

    // 演员主链（与演员库/播放页补全同一套 CodeMeta 链，演
    // 员库已导入库不参与：dbCastLoader 传空实现）。
    if (!settled.contains('cast')) {
      CodeMeta? meta;
      try {
        meta = await _loadCodeMeta(
          title: overlay.title ?? item.title,
          sourceId: code ?? '',
        );
      } catch (_) {
        meta = null;
      }
      if (meta != null) {
        final cast = <({String name, String avatar})>[
          for (var i = 0; i < meta.female.length; i++)
            (
              name: meta.female[i],
              avatar: i < meta.femaleAvatars.length
                  ? meta.femaleAvatars[i]
                  : '',
            ),
          for (var i = 0; i < meta.male.length; i++)
            (
              name: meta.male[i],
              avatar: i < meta.maleAvatars.length ? meta.maleAvatars[i] : '',
            ),
        ];
        if (cast.isNotEmpty) {
          overlay = overlay.copyWith(cast: cast);
          dirty = true;
        }
        mark('cast');
        if (!settled.contains('date') && meta.year != null) {
          overlay = overlay.copyWith(dateText: '${meta.year}');
          dirty = true;
          mark('date');
        }
        if (!settled.contains('extra')) {
          final rows = <(String, String)>[
            if (meta.director.trim().isNotEmpty) ('导演', meta.director.trim()),
            if (meta.maker.trim().isNotEmpty) ('制作商', meta.maker.trim()),
          ];
          if (rows.isNotEmpty) {
            overlay = overlay.copyWith(extraInfo: rows);
            dirty = true;
          }
          mark('extra');
        }
      }
    }

    // 剧照补链（JavDB 详情页剧照，与详情页补全同一函数）。
    if (!settled.contains('stills') && code != null) {
      List<String> stills = const [];
      try {
        final injected = stillsLoader;
        stills = injected != null
            ? await injected(code: code, client: _client())
            : await actressJavdbStillsSupplement(
                current: const [],
                code: code,
                client: _client(),
              );
      } catch (_) {
        stills = const [];
      }
      if (stills.isNotEmpty) {
        overlay = overlay.copyWith(stills: stills);
        dirty = true;
        mark('stills');
      }
    }

    if (dirty) {
      overlay = overlay.copyWith(settled: settled);
      await _overlayStore.write(mountPath, item.rowKey, overlay);
      _overlay = overlay;
      _code = _resolveCode(overlay);
    }
    return overlay;
  }

  /// 站点认亲：有番号按番号搜＋番号重合认亲；无番号按标题
  /// 搜＋标题归一等值/包含认亲（保守，宁缺勿错认）。
  Future<JavdbMovie?> _findJavdbMovie(
    JavdbApiClient client,
    String? code,
    String dbTitle,
  ) async {
    try {
      if (code != null && code.isNotEmpty) {
        final movies = await client.searchMovies(code);
        for (final movie in movies) {
          if (avCodeKeysOverlap(movie.number, code)) return movie;
        }
        return null;
      }
      final query = dbTitle.trim();
      if (query.isEmpty || mountedTitleLooksBroken(query)) return null;
      final movies = await client.searchMovies(query);
      final wanted = _normalizeForMatch(query);
      for (final movie in movies) {
        final got = _normalizeForMatch(movie.title);
        if (got.isEmpty) continue;
        if (got == wanted ||
            (wanted.length >= 8 &&
                (got.contains(wanted) || wanted.contains(got)))) {
          return movie;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static String _normalizeForMatch(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fff]+'), '');

  // —— 播放（原简易页同分发：探活/死链替换/磁力/断点） ——

  /// 挂载作品的断点作用域：普通集、磁力 P2P、磁力 115 三路拼的
  /// detail.id 各不相同，统一按「挂载路径＋行键」存读才对得上。
  String get _resumeScope => 'mounted|$mountPath|${item.rowKey}';

  void _notice(BuildContext context, String message) {
    final handler = onNotice;
    if (handler != null) {
      handler(context, message);
      return;
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _dispatchPlay(BuildContext context, DramaDetail detail, int initialIndex) {
    final handler = onPlay;
    if (handler != null) {
      handler(detail, initialIndex);
      return;
    }
    if (!context.mounted) return;
    // 记忆播放：按这一集的断点续（没有断点就是 0、从头播）。
    final position =
        initialIndex >= 0 && initialIndex < detail.episodes.length
        ? store.resumeStartForScope(
            _resumeScope,
            detail.episodes[initialIndex].number,
          )
        : 0.0;
    unawaited(
      pushPlayer(
        context,
        detail: detail,
        initialIndex: initialIndex,
        initialPosition: position,
        resumeScopeId: _resumeScope,
        repository: repository,
        store: store,
      ),
    );
  }

  DramaDetail _episodesDetail(List<MountedPlayEpisode> urlEpisodes) {
    final code = _code;
    return DramaDetail(
      Drama(
        id: 'mounted:$mountPath|${item.rowKey}',
        source: 'mounted',
        sourceId: item.rowKey,
        title: _title,
        cover: _cover,
        category: item.category,
        tags: [if (code != null && code.isNotEmpty) code],
      ),
      [
        for (var i = 0; i < urlEpisodes.length; i++)
          Episode({
            'id': urlEpisodes[i].url,
            'title': urlEpisodes[i].displayName,
            'direct': true,
          }, i + 1),
      ],
    );
  }

  /// 标准页点集入口：下标与带入的播放集同序。
  Future<void> playEpisode(BuildContext context, int index) async {
    final episodes = _episodes;
    if (index < 0 || index >= episodes.length || _playBusy) return;
    final episode = episodes[index];
    if (episode.isMagnet) {
      await _playMagnet(context);
      return;
    }
    _playBusy = true;
    try {
      final probe = playProbe ?? defaultMountedPlayProbe;
      final verdict = await probe(episode.url);
      if (!context.mounted) return;
      if (verdict == false) {
        final replaced = await _replaceDeadLink(context);
        if (!context.mounted) return;
        if (!replaced) {
          _notice(
            context,
            _code == null
                ? '这条播放链接已经失效，这部作品没有番号，没法去站点找新链接'
                : '这条播放链接已经失效，站点那边也没找到新链接',
          );
        }
        return;
      }
      final urlEpisodes = [
        for (final row in _episodes)
          if (!row.isMagnet) row,
      ];
      final urlIndex = urlEpisodes.indexOf(episode);
      _dispatchPlay(
        context,
        _episodesDetail(urlEpisodes),
        urlIndex < 0 ? 0 : urlIndex,
      );
    } finally {
      _playBusy = false;
    }
  }

  /// 死链替换：按番号走跨站索引链（与演员库详情页同一套
  /// 并发搜＋测速），最快的一条接管：它的播放集写进覆盖
  /// 层作替换值（下次直接用新链接），本次直接起播。
  Future<bool> _replaceDeadLink(BuildContext context) async {
    final code = _code;
    if (code == null || code.isEmpty) return false;
    List<ActressPlayCandidate> candidates;
    try {
      final probe = replacementProbe ?? _defaultReplacementProbe;
      candidates = await probe(code);
    } catch (_) {
      return false;
    }
    if (candidates.isEmpty) return false;
    final sorted = [...candidates]..sort(
      (a, b) => (a.probeMs ?? 1 << 30).compareTo(b.probeMs ?? 1 << 30),
    );
    final best = sorted.first;
    final newEpisodes = [
      for (final episode in best.detail.episodes)
        MountedPlayEpisode(
          name: episode.title,
          url: episode.id,
          sourceLabel: best.detail.drama.source,
        ),
    ].where((episode) => episode.url.trim().isNotEmpty).toList();
    if (newEpisodes.isEmpty) return false;
    final overlay = (_overlay ?? const MountedRowOverlay()).copyWith(
      playEpisodes: newEpisodes,
      code: code,
    );
    await _overlayStore.write(mountPath, item.rowKey, overlay);
    _overlay = overlay;
    _dispatchPlay(context, best.detail, best.episodeIndex);
    return true;
  }

  /// 生产口径的跨站探活：照演员库详情页同构——按线路行序
  /// 并发按番号搜、命中取流、整段耗时即测速值。
  Future<List<ActressPlayCandidate>> _defaultReplacementProbe(
    String avId,
  ) async {
    final client = ActressOnlineClient();
    final ordered = <ActressOnlineSource>[
      for (final id in kActressLineDisplayOrder)
        for (final source in kActressLineSources)
          if (source.id == id) source,
    ];
    final results = await Future.wait([
      for (final source in ordered) _probeOneSource(source, avId, client),
    ]);
    return [for (final result in results) ?result];
  }

  Future<ActressPlayCandidate?> _probeOneSource(
    ActressOnlineSource source,
    String avId,
    ActressOnlineClient client,
  ) async {
    final watch = Stopwatch()..start();
    final List<OnlineVideoCard> cards;
    try {
      cards = await source.fetchCards(
        primaryId: source.defaultPrimaryId,
        secondaryId: source.defaultSecondaryId,
        query: avId,
        page: 1,
        fetch: client.get,
        postJsonFetch: client.postJson,
      );
    } catch (_) {
      return null;
    }
    try {
      OnlineVideoCard? hit;
      for (final card in cards) {
        if (actressOnlineCardMatches(source: source, card: card, code: avId)) {
          hit = card;
          break;
        }
      }
      if (hit == null) return null;
      final play = await source.resolvePlay(hit, fetch: client.get);
      if (play.streamUrl.trim().isEmpty) return null;
      final built = actressOnlinePlayDetail(
        source: source,
        card: hit,
        play: play,
      );
      return ActressPlayCandidate(
        detail: built.detail,
        episodeIndex: 0,
        probeMs: watch.elapsedMilliseconds,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _playMagnet(BuildContext context) async {
    if (_playBusy) return;
    final magnets = [
      for (final episode in _episodes)
        if (episode.isMagnet) episode.url,
    ];
    if (magnets.isEmpty) return;
    _playBusy = true;
    try {
      final launcher =
          magnetLauncher ??
          MagnetLineLauncher(gateway: actressPan115GatewayOf(repository));
      final outcome = await launcher.play(
        code: _code ?? '',
        magnetUrls: magnets,
        onStatus: (status) => _notice(context, status),
      );
      if (!context.mounted) return;
      switch (outcome.kind) {
        case MagnetLineOutcomeKind.drive:
          final drive = outcome.driveOutcome;
          if (drive == null) {
            _notice(context, '磁力暂时播不了，请稍后再试');
          } else {
            switch (drive.kind) {
              case MagnetPlayOutcomeKind.playable:
                _dispatchPlay(
                  context,
                  DramaDetail(
                    Drama(
                      id: 'mounted-magnet:${item.rowKey}',
                      source: 'pan115',
                      sourceId: item.rowKey,
                      title: _title,
                      cover: _cover,
                    ),
                    [
                      Episode({
                        'id': drive.url,
                        'title': '正片',
                        'direct': true,
                        'headers': drive.headers,
                      }, 1),
                    ],
                  ),
                  0,
                );
              case MagnetPlayOutcomeKind.needsLogin:
                _notice(context, '115 网盘还没登录：去「网盘」页登录 115 后再点磁力就能播');
              case MagnetPlayOutcomeKind.submitted:
              case MagnetPlayOutcomeKind.downloading:
              case MagnetPlayOutcomeKind.failed:
                _notice(context, drive.message);
            }
          }
        case MagnetLineOutcomeKind.failed:
          _notice(context, outcome.message);
      }
    } finally {
      _playBusy = false;
    }
  }
}
