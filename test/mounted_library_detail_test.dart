// 挂载库详情（2026-12-04 真机四报件四改版）：
//
// 原「挂载库简易模式」详情页已废除，点卡改走影视区标准
// 详情页（SeriesDetailPage）。本组用例断言新落点：
// - 落点是标准页、首屏带入库内字段（标题/分类/线路）；
// - 补全经 MountedDetailSupport 的 enrich 走 siteDetailLoader
//   上屏（附加信息/日期/剧照），修过的字段写覆盖层、
//   二次打开不再重取；
// - 播放分发仍是挂载支撑（探活/死链替换/磁力中文提示）；
// - 无番号按标题命中改在支撑层单测（补全逻辑的归属层）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_adapter_models.dart';
import 'package:fqapp/actress/actress_adapter_store.dart';
import 'package:fqapp/actress/actress_magnet_enrich.dart';
import 'package:fqapp/actress/actress_play.dart';
import 'package:fqapp/actress/javdb_api.dart';
import 'package:fqapp/actress/mounted_detail_support.dart';
import 'package:fqapp/actress/mounted_library.dart';
import 'package:fqapp/pages/series_detail_page.dart';
import 'package:fqapp/services/film_detail_fill.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'actress_fixtures.dart';

class _FakeJavdb extends JavdbApiClient {
  _FakeJavdb({this.movies = const [], this.extra, this.throwing = false});

  final List<JavdbMovie> movies;
  final JavdbMovieExtra? extra;
  final bool throwing;
  var searchCalls = 0;
  var extraCalls = 0;
  final List<String> queries = [];

  @override
  Future<List<JavdbMovie>> searchMovies(String query, {int page = 1}) async {
    searchCalls++;
    queries.add(query);
    if (throwing) throw StateError('网络失败（夹具）');
    return movies;
  }

  @override
  Future<JavdbMovieExtra> movieExtra(String movieId) async {
    extraCalls++;
    if (throwing) throw StateError('网络失败（夹具）');
    return extra ?? const JavdbMovieExtra();
  }
}

const _movie = JavdbMovie(
  id: 'm1',
  number: 'ABC-123',
  title: '站点真标题',
  coverUrl: 'https://c0.jdbstatic.com/covers/abc.jpg',
  releaseDate: '2024-01-02',
  previewImages: ['https://c0.jdbstatic.com/stills/p1.jpg'],
);

const _extra = JavdbMovieExtra(
  actors: [
    JavdbActor(
      id: 'a1',
      name: '演员甲',
      avatarUrl: 'https://c0.jdbstatic.com/avatars/a1.jpg',
    ),
  ],
  score: '8.6',
  scoreCount: 123,
  tags: ['标签一', '标签二'],
  poster: 'https://c0.jdbstatic.com/posters/abc.jpg',
  stills: ['https://c0.jdbstatic.com/stills/s1.jpg'],
  extraInfo: [('制作商', '厂商甲')],
);

Future<LocalStore> _makeStore() async {
  SharedPreferences.setMockInitialValues({});
  final store = LocalStore();
  addTearDown(store.dispose);
  return store;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 30));
  }
}

final _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;

  setUp(() {
    // 标准页的封面/剧照走 CachedNetworkImage：给全局假图，
    // 免得缓存管理器的失败重试定时器在收尾时未消误报。
    HttpOverrides.global = FakeNetworkImageOverrides({
      'https://img.example/ok.jpg': _pngBytes,
    });
    addTearDown(() => HttpOverrides.global = null);
    temp = Directory.systemTemp.createTempSync();
    addTearDown(() => temp.deleteSync(recursive: true));
    // 头像/图片组件的缓存层要 documents 目录：给 path_provider
    // 打桩到临时目录（不打桩会在测试区里挂住）。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => temp.path,
        );
  });

  MountedOverlayStore overlayStore() =>
      MountedOverlayStore(directoryResolver: () async => temp);

  late LocalStore _syncStore;

  setUp(() async {
    _syncStore = await _makeStore();
  });

  Widget host({
    required MountedLibraryItem item,
    required _FakeJavdb client,
    MountedPlayProbe? playProbe,
    MountedReplacementProbe? replacementProbe,
    void Function(DramaDetail, int)? onPlay,
    MagnetLineLauncher? magnetLauncher,
    MountedOverlayStore? store,
    bool stubFill = true,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => unawaited(
                openMountedLibraryDetail(
                  context,
                  mountPath: '/mnt/test.db',
                  item: item,
                  repository: FixtureRepository(),
                  store: _syncStore,
                  overlayStore: store ?? overlayStore(),
                  javdbClientFactory: () => client,
                  codeMetaLoader:
                      ({required dramaId, required title, required sourceId}) async =>
                          null,
                  stillsLoader: ({required code, client}) async => const [],
                  playProbe: playProbe ?? (_) async => true,
                  replacementProbe: replacementProbe,
                  magnetLauncher: magnetLauncher,
                  onPlay: onPlay ?? (_, _) {},
                  // 标准页自带的番号补全默认在测试里桩掉（生产走
                  // 真链），本组只验挂载支撑自己的补全与播放分发；
                  // stubFill=false 的用例走开启方的默认组合（挂载
                  // 补全优先、空了回落原生补全）。
                  filmFillLoader: stubFill
                      ? (_, _) async => const FilmDetailFill()
                      : null,
                ),
              ),
              child: const Text('打开详情'),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> openDetail(WidgetTester tester, Widget widget) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(widget);
    await tester.tap(find.text('打开详情'));
    await _settle(tester);
    expect(find.byType(SeriesDetailPage), findsOneWidget);
  }

  testWidgets('落点是影视区标准详情页：首屏带入标题/分类/线路', (tester) async {
    final client = _FakeJavdb();
    const item = MountedLibraryItem(
      rowKey: 'id:3',
      title: '库内作品标题',
      // 封面留空：网络图会带缓存管理器的重试定时器，收尾
      // 时未消会误报；封面带入由海报位在位断言覆盖。
      cover: '',
      category: '剧情',
      rawPlay: '线路一\$https://cdn.example/a.m3u8#线路二\$https://cdn.example/b.m3u8',
    );
    await openDetail(tester, host(item: item, client: client));
    expect(find.text('库内作品标题'), findsWidgets);
    expect(find.textContaining('剧情'), findsWidgets);
    expect(find.byKey(const ValueKey('film-detail-poster')), findsOneWidget);
    // 两条线路各成一集：集格 0/1 都在。
    expect(find.byKey(const ValueKey('series-episode-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('series-episode-1')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('哈希标题：补全经标准页上屏（日期/制作商）、覆盖层落字', (tester) async {
    final client = _FakeJavdb(movies: const [_movie], extra: _extra);
    const item = MountedLibraryItem(
      rowKey: 'id:1',
      title: 'magnet-1663f760dd9abc1234',
      cover: '',
      category: '有码',
      rawPlay: 'https://cdn.example/dead.m3u8',
      code: 'ABC-123',
    );
    await openDetail(
      tester,
      host(item: item, client: client, store: overlayStore()),
    );
    // siteDetailLoader 通道上屏：演员行与分类标签片在标准页出现，
    // 状态行带年份（完整日期/制作商走 loadFill 信息卡通道，
    // 在支撑层单测里验）。
    expect(find.text('演员甲'), findsWidgets);
    expect(find.text('标签一'), findsWidgets);
    expect(tester.takeException(), isNull);
    // 补全写进了覆盖层（列表页回页就能用上修好的标题/封面）。
    final saved = await tester.runAsync(
      () => overlayStore().read('/mnt/test.db', 'id:1'),
    );
    expect(saved, isNotNull);
    expect(saved!.title, '站点真标题');
    expect(saved.cover, 'https://c0.jdbstatic.com/posters/abc.jpg');
    await tester.pumpWidget(const SizedBox.shrink());
    // 标准页自带链（番号元数据/推荐）留有长定时器：排空假时钟
    // 免得收尾未消误报（与本用例断言无关）。
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('番号在标题里：信息卡经番号补全通道上屏（制作商/日期/评分）', (
    tester,
  ) async {
    final client = _FakeJavdb(movies: const [_movie], extra: _extra);
    const item = MountedLibraryItem(
      rowKey: 'id:9',
      title: 'ABC-123 某作品',
      cover: 'https://img.example/ok.jpg',
      category: '有码',
      rawPlay: 'https://cdn.example/ok.m3u8',
      code: 'ABC-123',
    );
    await openDetail(
      tester,
      host(item: item, client: client, stubFill: false),
    );
    // 信息卡（标准页 _filmInfoRows 吃 loadFill 的产出）：
    // 制作商/发行日期/评分都来自挂载补全。
    expect(find.textContaining('厂商甲'), findsOneWidget);
    expect(find.textContaining('2024-01-02'), findsOneWidget);
    expect(find.textContaining('8.6'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('修过不再重取：第二次打开站点链调用数不涨、播替换链接', (
    tester,
  ) async {
    final store = overlayStore();
    await tester.runAsync(
      () => store.write(
        '/mnt/test.db',
        'id:1',
        const MountedRowOverlay(
          title: '站点真标题',
          cover: 'https://c0.jdbstatic.com/posters/abc.jpg',
          code: 'ABC-123',
          cast: [(name: '演员甲', avatar: '')],
          dateText: '2024-01-02',
          scoreText: '评分 8.6',
          tags: ['标签一'],
          stills: ['https://c0.jdbstatic.com/stills/s1.jpg'],
          extraInfo: [('制作商', '厂商甲')],
          settled: {'cast', 'date', 'score', 'tags', 'stills', 'extra'},
          playEpisodes: [
            MountedPlayEpisode(name: '正片', url: 'https://cdn.example/new.m3u8'),
          ],
        ),
      ),
    );
    final client = _FakeJavdb(movies: const [_movie], extra: _extra);
    DramaDetail? played;
    const item = MountedLibraryItem(
      rowKey: 'id:1',
      title: 'magnet-1663f760dd9abc1234',
      cover: '',
      category: '有码',
      rawPlay: 'https://cdn.example/dead.m3u8',
      code: 'ABC-123',
    );
    await openDetail(
      tester,
      host(
        item: item,
        client: client,
        store: store,
        playProbe: (_) async => true,
        onPlay: (detail, _) => played = detail,
      ),
    );
    expect(find.text('站点真标题'), findsWidgets);
    expect(client.searchCalls, 0);
    expect(client.extraCalls, 0);
    await tester.tap(find.byKey(const ValueKey('series-episode-0')));
    await _settle(tester);
    expect(played, isNotNull);
    expect(played!.episodes.single.id, 'https://cdn.example/new.m3u8');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('坏链换新链续播：探活判死后按番号替换并写覆盖层', (tester) async {
    final client = _FakeJavdb(movies: const [_movie], extra: _extra);
    DramaDetail? played;
    var playedIndex = -1;
    var replacementCalls = 0;
    const item = MountedLibraryItem(
      rowKey: 'id:1',
      title: 'magnet-1663f760dd9abc1234',
      cover: '',
      category: '有码',
      rawPlay: 'https://cdn.example/dead.m3u8',
      code: 'ABC-123',
    );
    await openDetail(
      tester,
      host(
        item: item,
        client: client,
        store: overlayStore(),
        playProbe: (_) async => false,
        replacementProbe: (code) async {
          replacementCalls++;
          expect(code, 'ABC-123');
          return [
            ActressPlayCandidate(
              detail: DramaDetail(
                Drama(
                  id: 'https://site.example/abc-123',
                  source: 'avdb',
                  title: '站点真标题',
                ),
                [
                  Episode({
                    'id': 'https://cdn.example/new.m3u8',
                    'title': '正片',
                    'direct': true,
                  }, 1),
                ],
              ),
              episodeIndex: 0,
              probeMs: 120,
            ),
          ];
        },
        onPlay: (detail, index) {
          played = detail;
          playedIndex = index;
        },
      ),
    );
    await tester.tap(find.byKey(const ValueKey('series-episode-0')));
    await _settle(tester);
    expect(replacementCalls, 1);
    expect(played, isNotNull);
    expect(played!.episodes.single.id, 'https://cdn.example/new.m3u8');
    expect(playedIndex, 0);
    final saved = await tester.runAsync(
      () => overlayStore().read('/mnt/test.db', 'id:1'),
    );
    expect(saved, isNotNull);
    expect(saved!.playEpisodes!.single.url, 'https://cdn.example/new.m3u8');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('补全全失败：只缺信息不报错、原链照常播', (tester) async {
    final client = _FakeJavdb(throwing: true);
    DramaDetail? played;
    const item = MountedLibraryItem(
      rowKey: 'id:7',
      title: '普通作品标题',
      cover: 'https://img.example/ok.jpg',
      category: '剧情',
      rawPlay: 'https://cdn.example/ok.m3u8',
      code: 'ABC-123',
    );
    await openDetail(
      tester,
      host(
        item: item,
        client: client,
        playProbe: (_) async => true,
        onPlay: (detail, _) => played = detail,
      ),
    );
    expect(find.text('普通作品标题'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('series-episode-0')));
    await _settle(tester);
    expect(played, isNotNull);
    expect(played!.episodes.single.id, 'https://cdn.example/ok.m3u8');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('磁力集：115 网关没接上时给中文提示不崩', (tester) async {
    final client = _FakeJavdb();
    // 凡人口径（裁决 #8）：磁力只走 115 网关一路，没有
    // P2P 引擎路；网关没接上（null）即回中文失败。
    final launcher = MagnetLineLauncher(gateway: null);
    const item = MountedLibraryItem(
      rowKey: 'id:8',
      title: '磁力作品',
      cover: '',
      category: '磁力',
      rawPlay: 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567',
      code: 'ABC-123',
    );
    await openDetail(
      tester,
      host(item: item, client: client, magnetLauncher: launcher),
    );
    await tester.tap(find.byKey(const ValueKey('series-episode-0')));
    await _settle(tester);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('MountedDetailSupport 补全（支撑层）', () {
    test('无番号按标题命中：补全由标题链填、产出喂标准页', () async {
      final client = _FakeJavdb(
        movies: const [
          JavdbMovie(
            id: 'm9',
            number: 'XYZ-999',
            title: '某部作品的完整标题',
            releaseDate: '2024-01-02',
          ),
        ],
        extra: _extra,
      );
      final support = MountedDetailSupport(
        mountPath: '/mnt/test.db',
        item: const MountedLibraryItem(
          rowKey: 'id:5',
          title: '某部作品的完整标题',
          cover: 'https://img.example/ok.jpg',
          category: '剧情',
          rawPlay: 'https://cdn.example/ok.m3u8',
        ),
        repository: FixtureRepository(),
        store: _syncStore,
        overlayStore: overlayStore(),
        javdbClientFactory: () => client,
        codeMetaLoader:
            ({required dramaId, required title, required sourceId}) async => null,
        stillsLoader: ({required code, client}) async => const [],
      );
      final detail = await support.loadSiteDetail();
      expect(client.queries, contains('某部作品的完整标题'));
      // siteDetail 通道按标准页词表：演员/标签经 extra 词表过去。
      expect(detail.extra['actress'], contains('演员甲'));
      expect(detail.extra['tags'], contains('标签一'));
      expect(detail.stills, contains('https://c0.jdbstatic.com/stills/s1.jpg'));
      // 信息卡通道（loadFill）：制作商/日期/评分按 FilmDetailFill 形状。
      final fill = await support.loadFill();
      expect(fill.maker, '厂商甲');
      expect(fill.releaseDate, '2024-01-02');
      expect(fill.score, '8.6');
      expect(fill.scoreCount, 123);
      expect(fill.cast.single.name, '演员甲');
      // 演员进了覆盖层（标准页演员行由其自带 CodeMeta 链同源补，
      // 挂载侧的认亲结果留覆盖层供列表页与后续打开复用）。
      final saved = await overlayStore().read('/mnt/test.db', 'id:5');
      expect(saved, isNotNull);
      expect(saved!.cast.single.name, '演员甲');
    });
  });
}
