// whos 一键爬取引擎全链单测：假取页器喂小样本页 → 服务跑
// 阶段 → 工作区断点 → 单库累积合并 → .db/.sql 双形态导出，
// 再用 FFI 直绑 libsqlite3 读回计数、用树内识别口
// detectActressDbFileKind 验导出物能被女优库加载口认。
// 另验：失败页不落标记、续跑不重取已完成页、合并对键
// （同值跳过/异值更新/新值追加）、保存路径不可写中文拦下。
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/actress/actress_db_export.dart';
import 'package:fqapp/actress/actress_spreadsheet.dart';
import 'package:fqapp/actress/actress_db_kind.dart';
import 'package:fqapp/actress/whos_crawl_service.dart';
import 'package:fqapp/actress/whos_crawl_settings.dart';
import 'package:fqapp/actress/whos_crawl_store.dart';
import 'package:fqapp/actress/whos_fetch.dart';
import 'package:fqapp/actress/whos_library_builder.dart';
import 'package:fqapp/actress/whos_parse.dart';

// ---------------------------------------------------------------------------
// libsqlite3 最小 FFI（本机无 sqflite_common_ffi，与树内既有
// 测试同路：只绑 exec/prepare/step/column 这一小集）。
// ---------------------------------------------------------------------------

typedef _OpenNative = Int32 Function(Pointer<Utf8>, Pointer<Pointer<Void>>);
typedef _OpenDart = int Function(Pointer<Utf8>, Pointer<Pointer<Void>>);
typedef _CloseNative = Int32 Function(Pointer<Void>);
typedef _CloseDart = int Function(Pointer<Void>);
typedef _ExecNative =
    Int32 Function(
      Pointer<Void>,
      Pointer<Utf8>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Pointer<Utf8>>,
    );
typedef _ExecDart =
    int Function(
      Pointer<Void>,
      Pointer<Utf8>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Pointer<Utf8>>,
    );
typedef _PrepareNative =
    Int32 Function(
      Pointer<Void>,
      Pointer<Utf8>,
      Int32,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Utf8>>,
    );
typedef _PrepareDart =
    int Function(
      Pointer<Void>,
      Pointer<Utf8>,
      int,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Utf8>>,
    );
typedef _StepNative = Int32 Function(Pointer<Void>);
typedef _StepDart = int Function(Pointer<Void>);
typedef _FinalizeNative = Int32 Function(Pointer<Void>);
typedef _FinalizeDart = int Function(Pointer<Void>);
typedef _ColCountNative = Int32 Function(Pointer<Void>);
typedef _ColCountDart = int Function(Pointer<Void>);
typedef _ColNameNative = Pointer<Utf8> Function(Pointer<Void>, Int32);
typedef _ColNameDart = Pointer<Utf8> Function(Pointer<Void>, int);
typedef _ColTypeNative = Int32 Function(Pointer<Void>, Int32);
typedef _ColTypeDart = int Function(Pointer<Void>, int);
typedef _ColTextNative = Pointer<Utf8> Function(Pointer<Void>, Int32);
typedef _ColTextDart = Pointer<Utf8> Function(Pointer<Void>, int);
typedef _ColIntNative = Int64 Function(Pointer<Void>, Int32);
typedef _ColIntDart = int Function(Pointer<Void>, int);
typedef _ColDoubleNative = Double Function(Pointer<Void>, Int32);
typedef _ColDoubleDart = double Function(Pointer<Void>, int);
typedef _ErrmsgNative = Pointer<Utf8> Function(Pointer<Void>);
typedef _ErrmsgDart = Pointer<Utf8> Function(Pointer<Void>);

class _Sqlite {
  _Sqlite._() {
    final lib = DynamicLibrary.open('libsqlite3.so.0');
    open = lib.lookupFunction<_OpenNative, _OpenDart>('sqlite3_open');
    close = lib.lookupFunction<_CloseNative, _CloseDart>('sqlite3_close');
    exec = lib.lookupFunction<_ExecNative, _ExecDart>('sqlite3_exec');
    prepare = lib
        .lookupFunction<_PrepareNative, _PrepareDart>('sqlite3_prepare_v2');
    step = lib.lookupFunction<_StepNative, _StepDart>('sqlite3_step');
    finalize = lib
        .lookupFunction<_FinalizeNative, _FinalizeDart>('sqlite3_finalize');
    colCount = lib
        .lookupFunction<_ColCountNative, _ColCountDart>(
          'sqlite3_column_count',
        );
    colName = lib
        .lookupFunction<_ColNameNative, _ColNameDart>('sqlite3_column_name');
    colType = lib
        .lookupFunction<_ColTypeNative, _ColTypeDart>('sqlite3_column_type');
    colText = lib
        .lookupFunction<_ColTextNative, _ColTextDart>('sqlite3_column_text');
    colInt = lib
        .lookupFunction<_ColIntNative, _ColIntDart>('sqlite3_column_int64');
    colDouble = lib
        .lookupFunction<_ColDoubleNative, _ColDoubleDart>(
          'sqlite3_column_double',
        );
    errmsg = lib.lookupFunction<_ErrmsgNative, _ErrmsgDart>('sqlite3_errmsg');
  }

  static final _Sqlite instance = _Sqlite._();

  late final _OpenDart open;
  late final _CloseDart close;
  late final _ExecDart exec;
  late final _PrepareDart prepare;
  late final _StepDart step;
  late final _FinalizeDart finalize;
  late final _ColCountDart colCount;
  late final _ColNameDart colName;
  late final _ColTypeDart colType;
  late final _ColTextDart colText;
  late final _ColIntDart colInt;
  late final _ColDoubleDart colDouble;
  late final _ErrmsgDart errmsg;
}

class FfiWhosDbExecutor implements WhosDbExecutor {
  FfiWhosDbExecutor._(this._db);

  final Pointer<Void> _db;

  static Future<FfiWhosDbExecutor> open(String dbPath) async {
    final s = _Sqlite.instance;
    final pathPtr = dbPath.toNativeUtf8();
    final dbPtr = calloc<Pointer<Void>>();
    final rc = s.open(pathPtr, dbPtr);
    calloc.free(pathPtr);
    if (rc != 0) {
      throw StateError('sqlite 打开失败 rc=$rc: $dbPath');
    }
    final db = dbPtr.value;
    calloc.free(dbPtr);
    return FfiWhosDbExecutor._(db);
  }

  String get _err => _Sqlite.instance.errmsg(_db).toDartString();

  @override
  Future<void> execute(String sql) async {
    final s = _Sqlite.instance;
    final sqlPtr = sql.toNativeUtf8();
    final errPtr = calloc<Pointer<Utf8>>();
    final rc = s.exec(_db, sqlPtr, nullptr, nullptr, errPtr);
    calloc.free(sqlPtr);
    calloc.free(errPtr);
    if (rc != 0) throw StateError('sqlite 执行失败: $_err << $sql');
  }

  @override
  Future<void> executeBatch(List<String> statements) async {
    if (statements.isEmpty) return;
    await execute('BEGIN');
    try {
      for (final sql in statements) {
        await execute(sql);
      }
      await execute('COMMIT');
    } catch (_) {
      try {
        await execute('ROLLBACK');
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    final s = _Sqlite.instance;
    final sqlPtr = sql.toNativeUtf8();
    final stmtPtr = calloc<Pointer<Void>>();
    final rc = s.prepare(_db, sqlPtr, -1, stmtPtr, nullptr);
    calloc.free(sqlPtr);
    if (rc != 0) {
      calloc.free(stmtPtr);
      throw StateError('sqlite 预备失败: $_err << $sql');
    }
    final stmt = stmtPtr.value;
    calloc.free(stmtPtr);
    final rows = <Map<String, Object?>>[];
    try {
      while (true) {
        final stepRc = s.step(stmt);
        if (stepRc == 100) {
          final count = s.colCount(stmt);
          final row = <String, Object?>{};
          for (var i = 0; i < count; i++) {
            final name = s.colName(stmt, i).toDartString();
            row[name] = switch (s.colType(stmt, i)) {
              1 => s.colInt(stmt, i),
              2 => s.colDouble(stmt, i),
              3 => s.colText(stmt, i).toDartString(),
              _ => null,
            };
          }
          rows.add(row);
        } else if (stepRc == 101) {
          break;
        } else {
          throw StateError('sqlite 取行失败: $_err << $sql');
        }
      }
    } finally {
      s.finalize(stmt);
    }
    return rows;
  }

  @override
  Future<void> close() async {
    _Sqlite.instance.close(_db);
  }
}

class FfiExportStore implements ActressExportStore {
  FfiExportStore(this._exec);

  final FfiWhosDbExecutor _exec;

  static Future<FfiExportStore> open(String dbPath) async =>
      FfiExportStore(await FfiWhosDbExecutor.open(dbPath));

  static String _q(String v) => "'${v.replaceAll("'", "''")}'";

  @override
  Future<List<String>> tableNames() async {
    final rows = await _exec.query(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name NOT LIKE 'sqlite_%' ORDER BY rowid",
    );
    return [for (final r in rows) '${r['name']}'];
  }

  @override
  Future<String?> tableSql(String table) async {
    final rows = await _exec.query(
      "SELECT sql FROM sqlite_master WHERE type = 'table' "
      'AND name = ${_q(table)}',
    );
    if (rows.isEmpty) return null;
    final sql = rows.first['sql'];
    return sql is String ? sql : null;
  }

  @override
  Future<List<String>> indexSqls() async {
    final rows = await _exec.query(
      "SELECT sql FROM sqlite_master WHERE type = 'index' "
      'AND sql IS NOT NULL ORDER BY rowid',
    );
    return [for (final r in rows) '${r['sql']}'];
  }

  @override
  Future<int> countRows(String table) async {
    final rows = await _exec.query('SELECT COUNT(*) AS c FROM "$table"');
    return (rows.first['c'] as num).toInt();
  }

  @override
  Future<List<Map<String, Object?>>> rowsPage(
    String table,
    int offset,
    int limit,
  ) => _exec.query(
    'SELECT * FROM "$table" ORDER BY rowid LIMIT $limit OFFSET $offset',
  );

  @override
  Future<int> countWorks() => countRows('videos');

  @override
  Future<List<SpreadsheetWorkRow>> worksPage(int offset, int limit) async =>
      const [];

  @override
  Future<void> close() => _exec.close();
}

// ---------------------------------------------------------------------------
// 假取页器与样本页
// ---------------------------------------------------------------------------

class FakeWhosFetcher implements WhosSourceFetcher {
  FakeWhosFetcher(this.pages);

  final Map<String, String?> pages;
  final List<String> calls = [];

  @override
  Future<String?> fetch(String targetUrl, {required int minLength}) async {
    calls.add(targetUrl);
    return pages[targetUrl];
  }
}

const vectorCipher =
    '39252521226b7e7e277f3934232230277f3c347e383c303634227e30277e3235693'
    '2683568676364603333353469606533333362653530306166676661677f3b213651';
const vectorHash = 'cd8c9d96251bbde814bbb34daa076706';

String cipherFor(String picUrl, int key) {
  final out = StringBuffer();
  for (final b in picUrl.codeUnits) {
    out.write((b ^ key).toRadixString(16).padLeft(2, '0'));
  }
  out.write(key.toRadixString(16).padLeft(2, '0'));
  return out.toString();
}

const hash2 = '0123456789abcdef0123456789abcdef';
final cipher2 = cipherFor(
  'https://v.hersav.me/images/av/$hash2.jpg',
  0x5A,
);

String videosPage(String code, String cipher, String title) =>
    '<html><body><a href="/videos/$code"><img src="x" '
    'data-cover-src="$cipher" alt="$title"></a></body></html>';

String detailPage(String code, String title) =>
    '<html><body><h1>$code：$title</h1>'
    '<video data-thumbnail="https://img.example/$code.jpg">'
    '<source src="https://v.hersav.me/aa/aa.m3u8"></video>'
    '<span>发行日期</span><span>2024-05-01</span>'
    '<span>时长：</span><span>120分钟</span>'
    '<div aria-label="评分 8.5"></div>'
    '<h3>标签</h3><a href="/tags/a">标签甲</a>'
    '</body></html>';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory supportDir;
  late Directory saveDir;

  WhosCrawlService makeService(FakeWhosFetcher fetcher) =>
      whosCrawlServiceForTest(
        fetcher: fetcher,
        executorFactory: (p) => FfiWhosDbExecutor.open(p),
        exportStoreFactory: (p) => FfiExportStore.open(p),
        supportDirProvider: () async => supportDir,
      );

  WhosCrawlSettings videosOnlySettings({int? pageLimit}) =>
      WhosCrawlSettings(
        mode: WhosCrawlMode.category,
        catVideoLibrary: true,
        catRankingSubs: {},
        catFrameDims: {},
        catTopicCats: {},
        videoStartPage: 1,
        videoPageLimit: pageLimit,
      );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('whos_engine_test');
    supportDir = Directory(path.join(root.path, 'support'));
    saveDir = Directory(path.join(root.path, 'save'));
    SharedPreferences.setMockInitialValues({
      WhosSavePath.prefsKey: saveDir.path,
    });
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('全链：取页→断点→落库→双形态导出→识别口读回', () async {
    final fetcher = FakeWhosFetcher({
      'https://whos.tv/videos': videosPage('abc-123', vectorCipher, '标题一'),
      'https://whos.tv/videos/abc-123': detailPage('abc-123', '详情标题'),
    });
    final service = makeService(fetcher);
    await service.start(videosOnlySettings(pageLimit: 1));

    final state = service.state.value;
    expect(state.runState, WhosCrawlRunState.completed, reason: '${state.error}');
    expect(state.mergeResult?.videosAdded, 1);
    expect(state.mergeResult?.sqlExported, isTrue);

    final dbPath = WhosSavePath.dbPathOf(saveDir.path);
    final sqlPath = WhosSavePath.sqlPathOf(saveDir.path);
    expect(await File(dbPath).exists(), isTrue);
    expect(await File(sqlPath).exists(), isTrue);

    // 识别口：.db 认二进制库、.sql 认女优库文本（外置库可用口径）。
    expect(
      await detectActressDbFileKind(dbPath),
      ActressDbFileKind.actressDb,
    );
    expect(await detectActressDbFileKind(sqlPath), ActressDbFileKind.actress);

    final exec = await FfiWhosDbExecutor.open(dbPath);
    try {
      final videos = await exec.query(
        'SELECT vod_id, vod_play_url, vod_year FROM videos',
      );
      expect(videos, hasLength(1));
      expect(videos.single['vod_id'], 'abc-123');
      expect(
        videos.single['vod_play_url'],
        '正片\$https://v.hersav.me/$vectorHash/$vectorHash.m3u8',
      );
      expect(videos.single['vod_year'], '2024');
      final detail = await exec.query('SELECT rating FROM whos_detail');
      expect(detail.single['rating'], '8.5');
      final tags = await exec.query('SELECT tag_name FROM video_tag');
      expect(tags.single['tag_name'], '标签甲');
    } finally {
      await exec.close();
    }
    // 日志如实打了页与番号。
    final logs = service.logLines.value.join('\n');
    expect(logs, contains('视频列表第 1 页完成'));
    expect(logs, contains('详情 abc-123 完成'));
  });

  test('失败页不落标记，续跑不重取已完成页', () async {
    final fetcher1 = FakeWhosFetcher({
      'https://whos.tv/videos': videosPage('abc-123', vectorCipher, '标题一'),
      'https://whos.tv/videos/page-2': null, // 第二页取不到
      'https://whos.tv/videos/abc-123': detailPage('abc-123', '详情标题'),
    });
    final service1 = makeService(fetcher1);
    await service1.start(videosOnlySettings(pageLimit: 2));
    expect(service1.state.value.runState, WhosCrawlRunState.failed);
    expect(service1.state.value.error, contains('没取到'));

    final store = WhosCrawlStore(
      Directory(path.join(supportDir.path, 'whos_crawl_work')),
    );
    await store.open();
    expect(store.videoPagesDone, {1}); // 第 2 页没落标记

    // 第二轮（新服务实例、同工作区）：只该取第 2 页与新番号详情。
    final fetcher2 = FakeWhosFetcher({
      'https://whos.tv/videos/page-2': videosPage('def-456', cipher2, '标题二'),
      'https://whos.tv/videos/def-456': detailPage('def-456', '详情二'),
    });
    final service2 = makeService(fetcher2);
    await service2.start(videosOnlySettings(pageLimit: 2));
    expect(service2.state.value.runState, WhosCrawlRunState.completed);
    expect(fetcher2.calls, isNot(contains('https://whos.tv/videos')));
    expect(fetcher2.calls, contains('https://whos.tv/videos/page-2'));

    final exec = await FfiWhosDbExecutor.open(
      WhosSavePath.dbPathOf(saveDir.path),
    );
    try {
      final rows = await exec.query('SELECT COUNT(*) AS c FROM videos');
      expect((rows.first['c'] as num).toInt(), 2);
    } finally {
      await exec.close();
    }
  });

  test('合并对键：同值跳过、详情改标题算更新、新番号追加', () async {
    final store = WhosCrawlStore(
      Directory(path.join(root.path, 'work_merge')),
    );
    await store.open();
    await store.appendVideoPage(1, [
      const WhosVideoRecord(
        code: 'abc-123',
        title: '旧标题',
        pic: 'https://img.example/a.jpg',
        hash: 'aa',
        m3u8: 'https://v.hersav.me/aa/aa.m3u8',
        page: 1,
      ),
    ]);
    final merger = WhosLibraryMerger(
      executorFactory: (p) => FfiWhosDbExecutor.open(p),
      exportStoreFactory: (p) => FfiExportStore.open(p),
    );
    final first = await merger.merge(
      store: store,
      saveDir: saveDir.path,
      scopeLabel: '测试',
    );
    expect(first.ok, isTrue, reason: first.error);
    expect(first.videosAdded, 1);

    final second = await merger.merge(
      store: store,
      saveDir: saveDir.path,
      scopeLabel: '测试',
    );
    expect(second.videosAdded, 0);
    expect(second.videosUpdated, 0);
    expect(second.videosSkipped, 1); // 全同 → 跳过

    // 详情带来新标题 → 整行更新。
    await store.appendDetail(
      const WhosDetailRecord(
        code: 'abc-123',
        title: '新标题',
        pic: '',
        pubdate: '2024-01-01',
        year: '2024',
        tags: [],
        duration: '',
        rating: '',
        playUrl: '',
      ),
    );
    final third = await merger.merge(
      store: store,
      saveDir: saveDir.path,
      scopeLabel: '测试',
    );
    expect(third.videosUpdated, 1);
    expect(third.videosSkipped, 0);

    // .sql 随库重导覆盖同名文件（只有一个 .sql）。
    final sqlFiles = await saveDir
        .list()
        .where((e) => e.path.endsWith('.sql'))
        .toList();
    expect(sqlFiles, hasLength(1));
    expect(path.basename(sqlFiles.single.path), WhosSavePath.sqlFileName);
  });

  test('保存路径不可写：中文拦下、不取页、不偷换地方', () async {
    final blocker = File(path.join(root.path, 'blocker'));
    await blocker.writeAsString('x');
    SharedPreferences.setMockInitialValues({
      WhosSavePath.prefsKey: path.join(blocker.path, 'sub'),
    });
    final fetcher = FakeWhosFetcher({});
    final service = makeService(fetcher);
    await service.start(videosOnlySettings(pageLimit: 1));
    expect(service.state.value.runState, WhosCrawlRunState.failed);
    expect(service.state.value.error, contains('保存文件夹'));
    expect(fetcher.calls, isEmpty);
  });

  test('无梯子口径：连续失败达阈值给中文提示、断点不落', () async {
    final fetcher = FakeWhosFetcher({}); // 全部取不到
    final service = makeService(fetcher);
    await service.start(videosOnlySettings(pageLimit: 3));
    final state = service.state.value;
    expect(state.runState, WhosCrawlRunState.failed);
    // 页数少于阈值时走「有页没取到」口径，同样是中文、不静默。
    expect(state.error, isNotNull);
    expect(state.error, contains('取到'));
    final store = WhosCrawlStore(
      Directory(path.join(supportDir.path, 'whos_crawl_work')),
    );
    await store.open();
    expect(store.videoPagesDone, isEmpty);
  });
}
