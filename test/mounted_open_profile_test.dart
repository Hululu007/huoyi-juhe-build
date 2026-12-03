// 挂载库「打开档案」免重载验收（2026-12-04，与凡人侧同设计
// 对齐，见 ACTRESS_LOCALDB_PERSIST.md）：
// 1. 档案层：落盘后全新实例读回、戳判定（大小/mtime 任一变
//    即不对）、分类「没数过（null）」与「数过没分类（空表）」
//    不混、坏档案不挡读。
// 2. 读取器接档案：首次打开探结构＋成果回写；全新实例重开
//    ＝探结构 0 次＋全表统计 0 次、数据照出；戳变（大小/
//    mtime）重探一次并刷新档案；文件移走/损坏/探不出三态
//    各给中文原因并清档案。
// 3. 管理页挂载区三态明示：已打开过/还没打开过/文件找不到
//    了逐份显示；点失效条目出中文提示、不进页、档案已清。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_db_import.dart';
import 'package:fqapp/actress/actress_db_manage_page.dart';
import 'package:fqapp/actress/actress_db_source.dart';
import 'package:fqapp/actress/actress_generic_db.dart';
import 'package:fqapp/actress/mounted_library.dart';
import 'package:fqapp/actress/mounted_library_page.dart';
import 'package:fqapp/actress/mounted_open_profile.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
// ignore: implementation_imports
import 'package:sqflite_common/src/mixin/factory.dart'
    show buildDatabaseFactory;

/// 计数版假 sqflite 后端（MacCMS 形单表）：把探结构查询
/// （表清单＋PRAGMA）、健全性查询、全表统计（GROUP BY /
/// COUNT）分开计数，验「重开零探、零统计」到次数级。
class _CountingBackend {
  var probeQueries = 0;
  var sanityQueries = 0;
  var aggregateQueries = 0;
  var failAllQueries = false;
  var _nextId = 0;

  static const schema = <String, List<({String name, int pk})>>{
    'vod': [
      (name: 'vod_id', pk: 1),
      (name: 'vod_name', pk: 0),
      (name: 'vod_pic', pk: 0),
      (name: 'type_name', pk: 0),
      (name: 'vod_play_url', pk: 0),
    ],
  };

  static const rows = <Map<String, Object?>>[
    {
      '__mk': 1,
      '__title': '作品甲',
      '__cover': 'https://img.example/a.jpg',
      '__cat': '有码',
      '__code': 1,
      '__play': 'https://cdn.example/a.m3u8',
    },
    {
      '__mk': 2,
      '__title': '作品乙',
      '__cover': 'https://img.example/b.jpg',
      '__cat': '无码',
      '__code': 2,
      '__play': 'https://cdn.example/b.m3u8',
    },
    {
      '__mk': 3,
      '__title': '作品丙',
      '__cover': '',
      '__cat': '有码',
      '__code': 3,
      '__play': 'https://cdn.example/c.m3u8',
    },
  ];

  void resetCounts() {
    probeQueries = 0;
    sanityQueries = 0;
    aggregateQueries = 0;
  }

  List<Map<String, Object?>> _respond(String sql, List<Object?> args) {
    final upper = sql.toUpperCase();
    if (upper.contains('SQLITE_MASTER')) {
      if (upper.contains('COUNT(')) {
        sanityQueries++;
        return [
          {'COUNT(*)': schema.length},
        ];
      }
      probeQueries++;
      return [for (final table in schema.keys) {'name': table}];
    }
    if (upper.startsWith('PRAGMA')) {
      probeQueries++;
      final table = RegExp(r'"([^"]+)"').firstMatch(sql)?.group(1) ?? '';
      return [
        for (final col in schema[table] ?? const [])
          {'name': col.name, 'pk': col.pk, 'type': 'TEXT'},
      ];
    }
    if (upper.contains('GROUP BY')) {
      aggregateQueries++;
      return [
        {'name': '有码', 'c': 2},
        {'name': '无码', 'c': 1},
      ];
    }
    var filtered = [...rows];
    final category = args.whereType<String>().firstOrNull;
    if (category != null) {
      filtered = [
        for (final row in filtered)
          if (row['__cat'] == category) row,
      ];
    }
    if (upper.contains('COUNT(*) AS C')) {
      aggregateQueries++;
      return [
        {'c': filtered.length},
      ];
    }
    if (upper.contains('__TITLE')) {
      final limit = args.length >= 2
          ? (args[args.length - 2] as num).toInt()
          : filtered.length;
      final offset = args.isNotEmpty ? (args.last as num).toInt() : 0;
      return filtered.skip(offset).take(limit).toList();
    }
    return const [];
  }

  Future<dynamic> invoke(String method, [Object? arguments]) async {
    final args = (arguments as Map?)?.cast<String, Object?>() ?? const {};
    switch (method) {
      case 'openDatabase':
        return ++_nextId;
      case 'closeDatabase':
        return null;
      case 'query':
        if (failAllQueries) throw StateError('假后端：查询全失败（损坏库）');
        final sql = (args['sql'] as String?) ?? '';
        final sqlArgs = (args['arguments'] as List?)?.cast<Object?>() ?? [];
        return _respond(sql, sqlArgs);
      case 'execute':
      case 'insert':
        return null;
      case 'update':
      case 'delete':
        return 0;
      case 'getDatabasesPath':
        return Directory.systemTemp.path;
      case 'databaseExists':
        return true;
      case 'batch':
        return const [];
      default:
        return null;
    }
  }
}

/// 无作品表的假后端（探不出结构用）：只有一张杂项表。
class _NoWorksBackend extends _CountingBackend {
  @override
  List<Map<String, Object?>> _respond(String sql, List<Object?> args) {
    final upper = sql.toUpperCase();
    if (upper.contains('SQLITE_MASTER')) {
      if (upper.contains('COUNT(')) {
        sanityQueries++;
        return [
          {'COUNT(*)': 1},
        ];
      }
      probeQueries++;
      return [
        {'name': 'stuff'},
      ];
    }
    if (upper.startsWith('PRAGMA')) {
      probeQueries++;
      return [
        {'name': 'id', 'pk': 1, 'type': 'INTEGER'},
        {'name': 'memo', 'pk': 0, 'type': 'TEXT'},
      ];
    }
    return const [];
  }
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

MountedOpenProfile _profileFor(
  String filePath, {
  List<({String name, int count})>? categories,
  int? totalCount,
}) {
  final stat = File(filePath).statSync();
  return MountedOpenProfile(
    path: filePath,
    sizeBytes: stat.size,
    mtimeMs: stat.modified.millisecondsSinceEpoch,
    mapping: _macCmsMapping,
    relations: const [
      GenericDbRelation(
        table: 'video_play_urls',
        foreignKey: 'vod_id',
        primaryKey: 'vod_id',
        columns: {GenericDbRole.playUrl: 'url'},
      ),
    ],
    useRowId: false,
    categories: categories,
    totalCount: totalCount,
    savedAtMs: 123,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('mounted_profile_test_');
  });

  tearDown(() {
    databaseFactory = null;
    tempDir.deleteSync(recursive: true);
  });

  MountedOpenProfileStore storeIn(Directory dir) =>
      MountedOpenProfileStore(directoryResolver: () async => dir);

  group('档案层存储', () {
    test('落盘后全新实例读回：戳判定＋映射/关系完整重建', () async {
      final dbFile = File(path.join(tempDir.path, 'a.db'))
        ..writeAsStringSync('fake-db');
      final profile = _profileFor(dbFile.path);
      await storeIn(tempDir).save(profile);

      final reopened = await storeIn(tempDir).read(dbFile.path);
      expect(reopened, isNotNull);
      expect(
        reopened!.stampMatches(
          sizeBytes: profile.sizeBytes,
          mtimeMs: profile.mtimeMs,
        ),
        isTrue,
      );
      expect(
        reopened.stampMatches(
          sizeBytes: profile.sizeBytes + 1,
          mtimeMs: profile.mtimeMs,
        ),
        isFalse,
        reason: '大小变了戳就不对',
      );
      expect(
        reopened.stampMatches(
          sizeBytes: profile.sizeBytes,
          mtimeMs: profile.mtimeMs + 1,
        ),
        isFalse,
        reason: '修改时间变了戳就不对',
      );
      expect(reopened.mapping.table, 'vod');
      expect(
        reopened.mapping.columnFor(GenericDbRole.title),
        'vod_name',
      );
      expect(
        reopened.mapping.columnFor(GenericDbRole.playUrl),
        'vod_play_url',
      );
      expect(reopened.mapping.allColumns, hasLength(5));
      expect(reopened.mapping.idColumn, 'vod_id');
      expect(reopened.relations, hasLength(1));
      expect(
        reopened.relations.single.columnFor(GenericDbRole.playUrl),
        'url',
      );
      // 没数过：categories/totalCount 都是 null，不许读成空表/0。
      expect(reopened.categories, isNull);
      expect(reopened.totalCount, isNull);
    });

    test('分类「数过没分类」是空表、与「没数过」的 null 不混', () async {
      final dbFile = File(path.join(tempDir.path, 'b.db'))
        ..writeAsStringSync('fake-db');
      final base = _profileFor(dbFile.path);
      await storeIn(tempDir).save(
        base.withResults(categories: const [], savedAtMs: 456),
      );
      final reopened = await storeIn(tempDir).read(dbFile.path);
      expect(reopened, isNotNull);
      expect(reopened!.categories, isNotNull);
      expect(reopened.categories, isEmpty);
      expect(reopened.totalCount, isNull);
    });

    test('档案文件坏了：当没打开过，不抛错', () async {
      File(
        path.join(tempDir.path, 'mounted_open_profiles.json'),
      ).writeAsStringSync('this is not json');
      final store = storeIn(tempDir);
      expect(await store.loadAll(), isEmpty);
      expect(await store.read('/whatever.db'), isNull);
    });
  });

  group('读取器接档案', () {
    late _CountingBackend backend;
    late String dbPath;

    setUp(() {
      backend = _CountingBackend();
      databaseFactory = buildDatabaseFactory(
        invokeMethod: backend.invoke,
      );
      dbPath = path.join(tempDir.path, 'lib.db');
      File(dbPath).writeAsStringSync('fake-db-bytes');
    });

    Future<MountedLibraryReader> openFirst() async {
      final result = await MountedLibraryReader.open(
        dbPath,
        profileStore: storeIn(tempDir),
      );
      expect(result.isOk, isTrue, reason: result.error ?? '');
      return result.reader!;
    }

    test('首次打开探结构，分类/总数现算后回写补全档案', () async {
      final reader = await openFirst();
      addTearDown(reader.close);
      expect(reader.profileBacked, isFalse);
      expect(backend.probeQueries, greaterThan(0));
      expect(await reader.categories(), [
        (name: '有码', count: 2),
        (name: '无码', count: 1),
      ]);
      expect(await reader.count(), 3);

      final profile = await storeIn(tempDir).read(dbPath);
      expect(profile, isNotNull);
      expect(profile!.categories, [
        (name: '有码', count: 2),
        (name: '无码', count: 1),
      ]);
      expect(profile.totalCount, 3);
      expect(profile.mapping.table, 'vod');
    });

    test('全新实例重开：探结构 0 次＋全表统计 0 次，数据照出', () async {
      final first = await openFirst();
      await first.categories();
      await first.count();
      await first.close();

      backend.resetCounts();
      // 全新存储实例＋全新读取器（模拟重启）：只同目录。
      final result = await MountedLibraryReader.open(
        dbPath,
        profileStore: storeIn(tempDir),
      );
      expect(result.isOk, isTrue, reason: result.error ?? '');
      final reader = result.reader!;
      addTearDown(reader.close);
      expect(reader.profileBacked, isTrue);
      expect(backend.probeQueries, 0, reason: '档案直连不许探结构');
      expect(await reader.categories(), [
        (name: '有码', count: 2),
        (name: '无码', count: 1),
      ]);
      expect(await reader.count(), 3);
      expect(
        backend.aggregateQueries,
        0,
        reason: '分类/总数有缓存不许再全表统计',
      );
      final items = await reader.items();
      expect([for (final item in items) item.title], [
        '作品甲',
        '作品乙',
        '作品丙',
      ]);
      expect(backend.probeQueries, 0);
    });

    test('戳变（大小/修改时间）：重探一次并刷新档案', () async {
      final first = await openFirst();
      await first.categories();
      await first.close();

      // 大小变：往文件尾追加字节，并把修改时间拨到明确不同点。
      File(dbPath).writeAsStringSync('fake-db-bytes-plus', mode: FileMode.append);
      File(dbPath).setLastModifiedSync(DateTime(2030, 1, 1));
      backend.resetCounts();
      final second = await MountedLibraryReader.open(
        dbPath,
        profileStore: storeIn(tempDir),
      );
      expect(second.isOk, isTrue, reason: second.error ?? '');
      expect(second.reader!.profileBacked, isFalse);
      expect(backend.probeQueries, greaterThan(0));
      await second.reader!.close();
      final refreshed = await storeIn(tempDir).read(dbPath);
      expect(refreshed, isNotNull);
      expect(refreshed!.sizeBytes, File(dbPath).lengthSync());

      // 只改修改时间（大小不变）：照样重探。
      File(dbPath).setLastModifiedSync(DateTime(2031, 1, 1));
      backend.resetCounts();
      final third = await MountedLibraryReader.open(
        dbPath,
        profileStore: storeIn(tempDir),
      );
      expect(third.isOk, isTrue, reason: third.error ?? '');
      expect(third.reader!.profileBacked, isFalse);
      expect(backend.probeQueries, greaterThan(0));
      await third.reader!.close();
    });

    test('文件移走：中文「找不到了」＋档案已清', () async {
      final first = await openFirst();
      await first.close();
      expect(await storeIn(tempDir).read(dbPath), isNotNull);

      File(dbPath).deleteSync();
      final result = await MountedLibraryReader.open(
        dbPath,
        profileStore: storeIn(tempDir),
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('挂载的数据库文件找不到了'));
      expect(await storeIn(tempDir).read(dbPath), isNull);
    });

    test('损坏（查询全失败）：中文原因＋档案已清', () async {
      // 预置一份戳对上的档案：健全性查询失败也必须清掉它，
      // 不许因为有档案就假装还能开。
      await storeIn(tempDir).save(_profileFor(dbPath));
      backend.failAllQueries = true;
      final result = await MountedLibraryReader.open(
        dbPath,
        profileStore: storeIn(tempDir),
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('不是能读的数据库'));
      expect(await storeIn(tempDir).read(dbPath), isNull);
    });

    test('探不出作品表：中文原因＋旧档案已清', () async {
      // 预置一份戳对不上的旧档案（大小乱填）：打开走探结构，
      // 探不出要把旧档案清掉，不许留着下次再撞。
      final stale = _profileFor(dbPath).withResults(savedAtMs: 1);
      await storeIn(tempDir).save(
        MountedOpenProfile(
          path: stale.path,
          sizeBytes: stale.sizeBytes + 999,
          mtimeMs: stale.mtimeMs,
          mapping: stale.mapping,
          relations: stale.relations,
          useRowId: stale.useRowId,
          categories: stale.categories,
          totalCount: stale.totalCount,
          savedAtMs: stale.savedAtMs,
        ),
      );
      final noWorks = _NoWorksBackend();
      databaseFactory = buildDatabaseFactory(
        invokeMethod: noWorks.invoke,
      );
      final result = await MountedLibraryReader.open(
        dbPath,
        profileStore: storeIn(tempDir),
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('没找到能认的视频列表'));
      expect(await storeIn(tempDir).read(dbPath), isNull);
    });
  });

  group('管理页挂载区三态', () {
    testWidgets('逐份三态明示；点失效条目出中文提示不进页、档案已清', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(800, 2800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final openedPath = path.join(tempDir.path, 'opened.db');
      final freshPath = path.join(tempDir.path, 'fresh.db');
      final gonePath = path.join(tempDir.path, 'gone.db');
      File(openedPath).writeAsStringSync('OPENED');
      File(freshPath).writeAsStringSync('FRESH');
      // gone.db 不建文件：登记在、文件没了。

      // 登记与档案都同步写盘预置（testWidgets 本体是假异步
      // 区，直接 await 真实文件 IO 会挂死——本批实测教训）。
      final mountStore = MountedLibraryStore(
        directoryResolver: () async => tempDir,
      );
      File(path.join(tempDir.path, 'mounted_libraries.json'))
          .writeAsStringSync(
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
      final profileStore = storeIn(tempDir);
      final openedProfile = _profileFor(openedPath);
      // fresh 的档案戳故意对不上（大小乱填）：有档案也算没打开过。
      final freshStat = File(freshPath).statSync();
      final freshProfile = MountedOpenProfile(
        path: freshPath,
        sizeBytes: freshStat.size + 999,
        mtimeMs: freshStat.modified.millisecondsSinceEpoch,
        mapping: _macCmsMapping,
        relations: const [],
        useRowId: false,
        categories: null,
        totalCount: null,
        savedAtMs: 1,
      );
      final goneProfile = MountedOpenProfile(
        path: gonePath,
        sizeBytes: 10,
        mtimeMs: 10,
        mapping: _macCmsMapping,
        relations: const [],
        useRowId: false,
        categories: null,
        totalCount: null,
        savedAtMs: 1,
      );
      File(path.join(tempDir.path, 'mounted_open_profiles.json'))
          .writeAsStringSync(
            jsonEncode({
              openedPath: openedProfile.toJson(),
              freshPath: freshProfile.toJson(),
              gonePath: goneProfile.toJson(),
            }),
          );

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

      await tester.runAsync(() async {
        await tester.pumpWidget(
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
              mountStore: mountStore,
              mountProfileStore: profileStore,
            ),
          ),
        );
        for (var i = 0; i < 10; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        }
      });

      expect(
        find.byKey(ValueKey('mount-state-$openedPath')),
        findsOneWidget,
      );
      expect(find.text('已打开过 · 下次直接接上，不用重新加载'), findsOneWidget);
      expect(find.text('还没打开过'), findsOneWidget);
      expect(find.text('文件找不到了 · 已回到未打开状态'), findsOneWidget);
      // 判定当下已清掉失效档案（同步读盘断言，不在假异步区
      // 里 await 真实 IO）。
      final profilesOnDisk =
          jsonDecode(
                File(
                  path.join(tempDir.path, 'mounted_open_profiles.json'),
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      expect(profilesOnDisk.containsKey(gonePath), isFalse);
      expect(profilesOnDisk.containsKey(openedPath), isTrue);

      await tester.runAsync(() async {
        await tester.tap(find.text('gone.db'));
        for (var i = 0; i < 6; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        }
      });
      expect(find.textContaining('文件找不到了 · 已回到未打开状态：'), findsWidgets);
      expect(find.byType(MountedLibraryPage), findsNothing);
    });
  });
}
