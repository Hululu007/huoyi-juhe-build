// 本地数据库独立页验收（2026-12-04 三端同功能补齐，见
// ACTRESS_LOCALDB_PAGE.md）：
// 1. 独立页三态：已打开过/还没打开过/文件找不到了逐份明
//    示（与管理页同 key 同文案单点）；失效档案判定当下清。
// 2. 点失效条目：出中文提示、不进浏览页（与免重载批口径
//    一致）；点能开的条目进现行挂载浏览页。
// 3. 同账一致性：同一套登记＋档案预置，独立页与数据库管
//    理页挂载区逐份状态文案完全相同（两处读同一本账）。
// 4. 空态文案与「添加数据库」按钮在位。
// 5. 演员库入口行：「本地数据库」在排行榜紧邻右侧、收藏
//    之前（key nvku-entrance-localdb），点开落独立页。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fqapp/actress/actress_adapter_models.dart';
import 'package:fqapp/actress/actress_adapter_repository.dart';
import 'package:fqapp/actress/actress_adapter_store.dart';
import 'package:fqapp/actress/actress_database.dart';
import 'package:fqapp/actress/actress_db_import.dart';
import 'package:fqapp/actress/actress_db_manage_page.dart';
import 'package:fqapp/actress/actress_db_source.dart';
import 'package:fqapp/actress/actress_film_library.dart';
import 'package:fqapp/actress/actress_generic_db.dart';
import 'package:fqapp/actress/actress_nvku_cache.dart';
import 'package:fqapp/actress/actress_nvku_page.dart';
import 'package:fqapp/actress/mounted_library.dart';
import 'package:fqapp/actress/mounted_library_home_page.dart';
import 'package:fqapp/actress/mounted_library_page.dart';
import 'package:fqapp/actress/mounted_open_profile.dart';
import 'package:fqapp/actress/whos_local_library.dart';

class _FakeRepository extends AppRepository {
  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => const [];

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async => CatalogPage(const [], page: page);

  @override
  Future<CatalogPage> searchAcross(List<String> sources, String query) async =>
      CatalogPage(const []);

  @override
  Future<void> searchAcrossProgressive(
    List<String> sources,
    String query, {
    required void Function(String source, List<Drama> items) onSite,
    bool Function()? shouldStop,
  }) async {}

  @override
  Future<String> cover(Drama drama, {bool force = false}) async => drama.cover;

  @override
  Future<DramaDetail> detail(Drama drama) async =>
      DramaDetail(drama, const []);

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
    int route = 0,
    bool adBlock = true,
  }) async => const PlaybackPlan(url: '');
}

class _EmptyFilmService extends FilmLibraryService {
  _EmptyFilmService({required super.database});

  @override
  Future<FilmLibraryOpenResult> open() async {
    return const FilmLibraryOpenResult(
      dbPath: '/fake/女优库.db',
      displayPath: '女优库.db',
      strict: true,
      total: 0,
      schema: GenericDbSchema(tables: [], fingerprint: 'test'),
      domain: '',
    );
  }

  @override
  Future<({String key, List<(String, int)> values})> tags() async =>
      (key: '', values: const <(String, int)>[]);

  @override
  Future<List<(String, int)>> typeFolders({
    String videoTag = '',
    String category = '',
    String genericTagKey = '',
  }) async => const [];

  @override
  Future<Map<String, String>> typeFolderCovers({
    required List<String> typeNames,
    String videoTag = '',
    String category = '',
    String genericTagKey = '',
  }) async => const {};

  @override
  Future<List<FilmLibraryEntry>> listFilms({
    String category = '',
    String site = '',
    String actress = '',
    String query = '',
    String typeName = '',
    String videoTag = '',
    String genericTagKey = '',
    int offset = 0,
    int limit = 60,
  }) async => const [];
}

const _macCmsMapping = GenericDbTableMapping(
  table: 'vod',
  columns: {
    GenericDbRole.title: 'vod_name',
    GenericDbRole.cover: 'vod_pic',
    GenericDbRole.playUrl: 'vod_play_url',
    GenericDbRole.category: 'type_name',
    GenericDbRole.code: 'vod_id',
  },
  allColumns: ['vod_id', 'vod_name', 'vod_pic', 'type_name', 'vod_play_url'],
  idColumn: 'vod_id',
);

/// 按文件真实戳造一份「戳对得上」的档案（已打开过态）。
MountedOpenProfile _profileFor(String filePath) {
  final stat = File(filePath).statSync();
  return MountedOpenProfile(
    path: filePath,
    sizeBytes: stat.size,
    mtimeMs: stat.modified.millisecondsSinceEpoch,
    mapping: _macCmsMapping,
    relations: const [],
    useRowId: false,
    categories: const [(name: '有码', count: 1)],
    totalCount: 1,
    savedAtMs: 1,
  );
}

class _Seed {
  _Seed(this.openedPath, this.freshPath, this.gonePath, this.mountStore,
      this.profileStore);
  final String openedPath;
  final String freshPath;
  final String gonePath;
  final MountedLibraryStore mountStore;
  final MountedOpenProfileStore profileStore;
}

/// 三态预置（与免重载批管理页测试同手法）：登记与档案同步
/// 写盘——opened 戳对上、fresh 戳故意不对、gone 文件不建。
_Seed _seedThreeStates(Directory tempDir) {
  final openedPath = path.join(tempDir.path, 'opened.db');
  final freshPath = path.join(tempDir.path, 'fresh.db');
  final gonePath = path.join(tempDir.path, 'gone.db');
  File(openedPath).writeAsStringSync('OPENED');
  File(freshPath).writeAsStringSync('FRESH');
  final mountStore = MountedLibraryStore(
    directoryResolver: () async => tempDir,
  );
  File(path.join(tempDir.path, 'mounted_libraries.json')).writeAsStringSync(
    jsonEncode([
      MountedLibraryEntry.fromFile(File(openedPath)).toJson(),
      MountedLibraryEntry.fromFile(File(freshPath)).toJson(),
      MountedLibraryEntry(
        path: gonePath,
        name: 'gone.db',
        sizeBytes: 0,
        mountedAtMs: 1,
      ).toJson(),
    ]),
  );
  final profileStore = MountedOpenProfileStore(
    directoryResolver: () async => tempDir,
  );
  final freshStat = File(freshPath).statSync();
  File(path.join(tempDir.path, 'mounted_open_profiles.json'))
      .writeAsStringSync(
    jsonEncode({
      openedPath: _profileFor(openedPath).toJson(),
      freshPath: MountedOpenProfile(
        path: freshPath,
        sizeBytes: freshStat.size + 999,
        mtimeMs: freshStat.modified.millisecondsSinceEpoch,
        mapping: _macCmsMapping,
        relations: const [],
        useRowId: false,
        categories: null,
        totalCount: null,
        savedAtMs: 1,
      ).toJson(),
      gonePath: MountedOpenProfile(
        path: gonePath,
        sizeBytes: 10,
        mtimeMs: 10,
        mapping: _macCmsMapping,
        relations: const [],
        useRowId: false,
        categories: null,
        totalCount: null,
        savedAtMs: 1,
      ).toJson(),
    }),
  );
  return _Seed(openedPath, freshPath, gonePath, mountStore, profileStore);
}

/// testWidgets 假异步区里等真实文件 IO 落定（免重载批同款
/// 轮转手法：pumpWidget 也包进 runAsync，页面 initState 的
/// 真实 IO 链才会被推进）。
Future<void> _settle(WidgetTester tester, {int rounds = 10}) async {
  await tester.runAsync(() async {
    for (var i = 0; i < rounds; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }
  });
}

Future<void> _pumpAndSettle(
  WidgetTester tester,
  Widget widget, {
  int rounds = 10,
}) async {
  await tester.runAsync(() async {
    await tester.pumpWidget(widget);
    for (var i = 0; i < rounds; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }
  });
}

Map<String, String> _stateLabels(WidgetTester tester, _Seed seed) {
  final out = <String, String>{};
  for (final p in [seed.openedPath, seed.freshPath, seed.gonePath]) {
    final widget = tester.widget<Text>(find.byKey(ValueKey('mount-state-$p')));
    out[p] = widget.data ?? '';
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('mounted_home_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('本地数据库独立页', () {
    testWidgets('三态逐份明示；失效档案判定当下已清', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final seed = _seedThreeStates(tempDir);
      final store = LocalStore();
      addTearDown(store.dispose);

      await _pumpAndSettle(
        tester,
        MaterialApp(
          home: MountedLibraryHomePage(
            repository: _FakeRepository(),
            store: store,
            mountStore: seed.mountStore,
            mountProfileStore: seed.profileStore,
          ),
        ),
      );

      expect(find.byKey(ValueKey('mount-state-${seed.openedPath}')),
          findsOneWidget);
      expect(find.text('已打开过 · 下次直接接上，不用重新加载'), findsOneWidget);
      expect(find.text('还没打开过'), findsOneWidget);
      expect(find.text('文件找不到了 · 已回到未打开状态'), findsOneWidget);
      // 判定当下已清掉失效档案（同步读盘断言）。
      final profilesOnDisk = jsonDecode(
        File(path.join(tempDir.path, 'mounted_open_profiles.json'))
            .readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(profilesOnDisk.containsKey(seed.gonePath), isFalse);
      expect(profilesOnDisk.containsKey(seed.openedPath), isTrue);
    });

    testWidgets('点失效条目出中文提示、不进浏览页', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final seed = _seedThreeStates(tempDir);
      final store = LocalStore();
      addTearDown(store.dispose);

      await _pumpAndSettle(
        tester,
        MaterialApp(
          home: MountedLibraryHomePage(
            repository: _FakeRepository(),
            store: store,
            mountStore: seed.mountStore,
            mountProfileStore: seed.profileStore,
          ),
        ),
      );

      await tester.tap(find.byKey(ValueKey('localdb-entry-${seed.gonePath}')));
      await _settle(tester, rounds: 6);
      expect(find.textContaining('文件找不到了 · 已回到未打开状态：'), findsWidgets);
      expect(find.byType(MountedLibraryPage), findsNothing);
    });

    testWidgets('点能开的条目进挂载浏览页', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final seed = _seedThreeStates(tempDir);
      final store = LocalStore();
      addTearDown(store.dispose);

      await _pumpAndSettle(
        tester,
        MaterialApp(
          home: MountedLibraryHomePage(
            repository: _FakeRepository(),
            store: store,
            mountStore: seed.mountStore,
            mountProfileStore: seed.profileStore,
          ),
        ),
      );

      await tester.tap(find.byKey(ValueKey('localdb-entry-${seed.openedPath}')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(MountedLibraryPage), findsOneWidget);
      // 浏览页打开链带 30 秒超时 Timer（测试环境无 sqflite
      // 后端、打开 future 不落定）：推进假时钟让超时落定，
      // 免得 Timer 挂到测试收尾被不变量检查判红。
      await tester.pump(const Duration(seconds: 31));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('空态文案与添加按钮在位', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = LocalStore();
      addTearDown(store.dispose);

      await _pumpAndSettle(
        tester,
        MaterialApp(
          home: MountedLibraryHomePage(
            repository: _FakeRepository(),
            store: store,
            mountStore: MountedLibraryStore(
              directoryResolver: () async => tempDir,
            ),
            mountProfileStore: MountedOpenProfileStore(
              directoryResolver: () async => tempDir,
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('localdb-empty')), findsOneWidget);
      expect(find.byKey(const ValueKey('localdb-add')), findsOneWidget);
      expect(find.text('本地数据库'), findsOneWidget);
    });

    testWidgets('与管理页挂载区同账：逐份状态文案完全一致', (tester) async {
      tester.view.physicalSize = const Size(800, 2800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final seed = _seedThreeStates(tempDir);
      final store = LocalStore();
      addTearDown(store.dispose);

      await _pumpAndSettle(
        tester,
        MaterialApp(
          home: MountedLibraryHomePage(
            repository: _FakeRepository(),
            store: store,
            mountStore: seed.mountStore,
            mountProfileStore: seed.profileStore,
          ),
        ),
      );
      final homeLabels = _stateLabels(tester, seed);
      await tester.pumpWidget(const SizedBox.shrink());

      // 同一套预置、同两个 store 实例，换管理页再读一遍。
      final externalDb = path.join(tempDir.path, 'external.db');
      final importedDb = path.join(tempDir.path, 'actress', 'imported.db');
      Directory(path.join(tempDir.path, 'actress')).createSync();
      File(externalDb).writeAsStringSync('EXTDB');
      File(importedDb).writeAsStringSync('IMPDB');
      final source = ActressDbSource(
        externalPath: () async => externalDb,
        importedPath: () async => importedDb,
        worksCounter: (_) async => 42,
        isIOS: () => false,
      );
      await _pumpAndSettle(
        tester,
        MaterialApp(
          home: ActressDbManagePage(
            source: source,
            importService: ActressDbImportService(
              source: source,
              dbValidator: (_) async =>
                  const ActressDbValidation(ok: true, works: 1),
            ),
            onLibraryChanged: () async {},
            magnetLibrariesLoader: () async => const [],
            mountStore: seed.mountStore,
            mountProfileStore: seed.profileStore,
          ),
        ),
        rounds: 14,
      );
      final manageLabels = _stateLabels(tester, seed);
      expect(manageLabels, homeLabels);
      expect(homeLabels[seed.openedPath], '已打开过 · 下次直接接上，不用重新加载');
      expect(homeLabels[seed.freshPath], '还没打开过');
      expect(homeLabels[seed.gonePath], '文件找不到了 · 已回到未打开状态');
    });
  });

  group('演员库入口行', () {
    testWidgets('本地数据库在排行榜与收藏之间，点开落独立页', (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      NvkuEntryCache.clearForTest();
      NvkuEntryCache.directoryResolver = null;
      addTearDown(() => NvkuEntryCache.directoryResolver = null);
      final store = LocalStore();
      addTearDown(store.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: _FakeRepository(),
            store: store,
            filmService: _EmptyFilmService(database: MemoryActressDatabase()),
            localLibrary: WhosLocalLibrary.fromWorks(const []),
          ),
        ),
      );
      // 等入口行出现（开机流落定）。
      await tester.runAsync(() async {
        for (var i = 0; i < 40; i++) {
          if (find
              .byKey(const ValueKey('nvku-entrance-localdb'))
              .evaluate()
              .isNotEmpty) {
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 50));
        }
      });
      final localdbFinder = find.byKey(const ValueKey('nvku-entrance-localdb'));
      expect(localdbFinder, findsOneWidget);
      expect(find.text('本地数据库'), findsOneWidget);

      final rankingCenter = tester.getCenter(
        find.byKey(const ValueKey('nvku-entrance-ranking')),
      );
      final localdbCenter = tester.getCenter(localdbFinder);
      final favCenter = tester.getCenter(
        find.byKey(const ValueKey('nvku-entrance-fav')),
      );
      expect(localdbCenter.dx, greaterThan(rankingCenter.dx));
      expect(localdbCenter.dx, lessThan(favCenter.dx));
      expect((localdbCenter.dy - rankingCenter.dy).abs(), lessThan(1));

      await tester.tap(localdbFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _settle(tester, rounds: 6);
      expect(find.byType(MountedLibraryHomePage), findsOneWidget);
      // 缺省账在测试环境读不到登记：落空态（不许假装有库）。
      expect(find.byKey(const ValueKey('localdb-empty')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
