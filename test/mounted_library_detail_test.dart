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
//
// 假 JavDB 客户端直接实现 JavdbApiClient 接口（不继承，
// 避开真实基类的字段初始化顺序）。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/actress/actress_adapter_models.dart';
import 'package:fqapp/actress/actress_adapter_store.dart';
import 'package:fqapp/actress/actress_crosssite_probe.dart'
    show ActressPlayCandidate;
import 'package:fqapp/actress/actress_magnet_enrich.dart';
import 'package:fqapp/actress/javdb_api.dart';
import 'package:fqapp/actress/mounted_detail_support.dart';
import 'package:fqapp/actress/mounted_library.dart';
import 'package:fqapp/pages/series_detail_page.dart';
import 'package:fqapp/services/film_detail_fill.dart';

import 'actress_fixtures.dart';

class _FakeJavdb implements JavdbApiClient {
  _FakeJavdb({this.movies = const [], this.extra, this.throwing = false});

  final List<JavdbMovie> movies;
  final JavdbMovieExtra? extra;
  final bool throwing;
  var searchCalls = 0;
  var extraCalls = 0;
  final queries = <String>[];

  @override
  Future<List<JavdbMovie>> searchMovies(String query) async {
    searchCalls++;
    queries.add(query);
    if (throwing) throw StateError('fake offline');
    return movies;
  }

  @override
  Future<JavdbMovieExtra> movieExtra(String id) async {
    extraCalls++;
    if (throwing) throw StateError('fake offline');
    return extra ?? const JavdbMovieExtra();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} 未桩');
}

const _movie = JavdbMovie(
  id: 'm1',
  number: 'ABC-123',
  title: '站点真标题',
  coverUrl: 'https://c0.jdbstatic.com/posters/abc.jpg',
  releaseDate: '2024-01-02',
  score: '8.6',
  scoreCount: 123,
  previewImages: ['https://c0.jdbstatic.com/stills/s1.jpg'],
);

const _extra = JavdbMovieExtra(
  title: '站点真标题',
  poster: 'https://c0.jdbstatic.com/posters/abc.jpg',
  score: '8.6',
  scoreCount: 123,
  tags: ['标签一'],
  actors: [JavdbActorCredit(name: '演员甲', gender: 'female')],
  extraInfo: [('制作商', '厂商甲')],
  stills: ['https://c0.jdbstatic.com/stills/s1.jpg'],
);

Future<LocalStore> _makeStore() async {
  SharedPreferences.setMockInitialValues({});
  final store = LocalStore();
  addTearDown(store.dispose);
  return store;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 30));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late LocalStore _syncStore;

  MountedOverlayStore overlayStore() =>
      MountedOverlayStore(directoryResolver: () async => tempDir);

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('mounted_detail_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );
  });

  tearDownAll(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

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
                  // 标准页自带的番号补全在测试里桩掉（生产走真链），
                  // 本组只验挂载支撑自己的补全与播放分发。
                  filmFillLoader: (_, _) async => const FilmDetailFill(),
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
      cover: 'https://img.example/ok.jpg',
      category: '剧情',
      rawPlay:
          'https://cdn.example/a.m3u8\$线路一#https://cdn.example/b.m3u8\$线路二',
    );
    await openDetail(tester, host(item: item, client: client));
    expect(find.text('库内作品标题'), findsWidgets);
    expect(find.textContaining('剧情'), findsWidgets);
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
    // siteDetailLoader 产出的附加信息/日期在标准页出现。
    expect(find.textContaining('厂商甲'), findsOneWidget);
    expect(find.textContaining('2024-01-02'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // 补全写进了覆盖层（列表页回页就能用上修好的标题/封面）。
    final saved = await tester.runAsync(
      () => overlayStore().read('/mnt/test.db', 'id:1'),
    );
    expect(saved, isNotNull);
    expect(saved!.title, '站点真标题');
    expect(saved.cover, 'https://c0.jdbstatic.com/posters/abc.jpg');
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
    await tester.tap(find.text('正片'));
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
    await tester.tap(find.text('正片'));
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
    await tester.tap(find.text('正片'));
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
    await tester.tap(find.text('正片'));
    await _settle(tester);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('MountedDetailSupport 补全（支撑层）', () {
    test('无番号按标题命中：补全由标题链填、产出喂标准页', () async {
      final client = _FakeJavdb(
        movies: const [
          JavdbMovie(id: 'm9', number: 'XYZ-999', title: '某部作品的完整标题'),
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
      expect(detail.extra['制作商'], '厂商甲');
      expect(detail.extra['评分'], '8.6（共 123 人评分）');
      expect(detail.stills, contains('https://c0.jdbstatic.com/stills/s1.jpg'));
      // 演员进了覆盖层（标准页演员行由其自带 CodeMeta 链同源补，
      // 挂载侧的认亲结果留覆盖层供列表页与后续打开复用）。
      final saved = await overlayStore().read('/mnt/test.db', 'id:5');
      expect(saved, isNotNull);
      expect(saved!.cast.single.name, '演员甲');
    });
  });
}
