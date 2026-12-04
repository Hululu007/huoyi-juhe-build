// 演员库入口行「本地数据库」摆位与落点（二次换底适配）：
//
// 上游 12.20 已原生提供同位入口（排行榜后、收藏前，key
// nvku-entrance-local-db）与本地库页 ActressLocalDbPage，本线
// 原独立页 MountedLibraryHomePage 退场。本测试由原
// mounted_library_home_page_test 的入口行用例改键改落点保留：
// 入口只一颗、位置在排行榜与收藏之间、点开落 ActressLocalDbPage。
// 挂载三态等页面级行为由上游 actress_local_db_page_test 与本线
// mounted_open_profile_test（免重载档案层）覆盖。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fqapp/actress/actress_adapter_models.dart';
import 'package:fqapp/actress/actress_adapter_repository.dart';
import 'package:fqapp/actress/actress_adapter_store.dart';
import 'package:fqapp/actress/actress_database.dart';
import 'package:fqapp/actress/actress_film_library.dart';
import 'package:fqapp/actress/actress_generic_db.dart';
import 'package:fqapp/actress/actress_local_db_page.dart';
import 'package:fqapp/actress/actress_nvku_cache.dart';
import 'package:fqapp/actress/actress_nvku_page.dart';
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

/// testWidgets 假异步区里等真实文件 IO 落定（免重载批同款轮转手法）。
Future<void> _settle(WidgetTester tester, {int rounds = 10}) async {
  await tester.runAsync(() async {
    for (var i = 0; i < rounds; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('演员库入口行', () {
    testWidgets('本地数据库在排行榜与收藏之间，点开落本地库页', (tester) async {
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
              .byKey(const ValueKey('nvku-entrance-local-db'))
              .evaluate()
              .isNotEmpty) {
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 50));
        }
      });
      final localdbFinder = find.byKey(
        const ValueKey('nvku-entrance-local-db'),
      );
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
      expect(find.byType(ActressLocalDbPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
