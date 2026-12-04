// 一键爬取引擎分发（2026-12-04 件一补令）验收：
// - 桩蜘蛛（py 型与 java 型各一）经解析口注册，选站爬取
//   时断言走到对应引擎的客户端、蜘蛛接口调用序对平；
// - 取数落库计数对平：暂存条数＝目录条数、落库 INSERT
//   条数＝暂存条数、合并结果计数一致；
// - 全程不许碰 whos 的裸抓取页器（fetcher 零调用）；
// - 无可用引擎/客户端拿不到时中文拦下，不回退裸抓。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/actress/whos_crawl_service.dart';
import 'package:fqapp/actress/whos_crawl_settings.dart';
import 'package:fqapp/actress/whos_crawl_store.dart';
import 'package:fqapp/actress/whos_fetch.dart';
import 'package:fqapp/actress/whos_library_builder.dart';
import 'package:fqapp/services/drama_playback.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/drama_sites.dart';

/// 记录型执行器：不真开库，记下所有语句、按种子回现有行。
class _RecordingExecutor implements WhosDbExecutor {
  final List<String> statements = [];

  /// 已插入的 videos 行（按 vod_id）：让 query 能如实回答
  /// 「库里现状」——合并器靠它跳过未变行，实时写入后每笔
  /// 增量并入都重查现状，无状态的假库会把已并入的行反复
  /// 重插、计数失真（2026-12-05 实时写入后补的状态面）。
  final Map<String, Map<String, Object?>> _videos = {};

  @override
  Future<void> execute(String sql) async => _record(sql);

  @override
  Future<void> executeBatch(List<String> batch) async {
    for (final sql in batch) {
      _record(sql);
    }
  }

  void _record(String sql) {
    statements.add(sql);
    if (!sql.startsWith('INSERT OR REPLACE INTO videos')) return;
    final values = _parseValues(sql);
    if (values.length < 4) return;
    _videos['${values[0]}'] = {
      'vod_id': values[0],
      'title': values[1],
      'pic_url': values[2],
      'm3u8_url': values[3],
    };
  }

  /// 解析 VALUES (...) 里的字面量序（单引号字符串 '' 转义、
  /// 裸数字），只取合并器回查要用的前几列。
  static List<Object?> _parseValues(String sql) {
    final start = sql.indexOf('VALUES (');
    if (start < 0) return const [];
    var i = start + 'VALUES ('.length;
    final out = <Object?>[];
    while (i < sql.length) {
      final ch = sql[i];
      if (ch == "'") {
        final buf = StringBuffer();
        i++;
        while (i < sql.length) {
          if (sql[i] == "'") {
            if (i + 1 < sql.length && sql[i + 1] == "'") {
              buf.write("'");
              i += 2;
            } else {
              i++;
              break;
            }
          } else {
            buf.write(sql[i]);
            i++;
          }
        }
        out.add(buf.toString());
      } else if (ch == ')') {
        break;
      } else if (ch == ',') {
        i++;
      } else {
        final m = RegExp(r'^-?\d+').matchAsPrefix(sql, i);
        if (m != null) {
          out.add(int.parse(m.group(0)!));
          i = m.end;
        } else {
          i++;
        }
      }
    }
    return out;
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    if (sql.contains('FROM videos')) {
      return _videos.values.map((r) => Map<String, Object?>.of(r)).toList();
    }
    return const [];
  }

  @override
  Future<void> close() async {}

  int get videoInserts => statements
      .where((s) => s.startsWith('INSERT OR REPLACE INTO videos'))
      .length;
}

/// whos 裸抓取页器替身：蜘蛛路径全程不许调它。
class _GuardFetcher implements WhosSourceFetcher {
  final List<String> urls = [];

  @override
  Future<String?> fetch(String targetUrl, {required int minLength}) async {
    urls.add(targetUrl);
    return null;
  }
}

/// 桩蜘蛛客户端：目录＝分类一（2 页：2 条＋1 条）＋分类二
/// （1 页 1 条），共 4 条；详情给一集、取流给固定地址。
class _FakeSpiderClient implements DramaSiteContentClient {
  final List<String> calls = [];

  static const _pages = <String, List<DramaSiteItem>>{
    'c1|1': [
      DramaSiteItem(id: 'v1', title: '作品一', cover: 'http://img/1.jpg'),
      DramaSiteItem(id: 'v2', title: '作品二', cover: 'http://img/2.jpg'),
    ],
    'c1|2': [DramaSiteItem(id: 'v3', title: '作品三', cover: 'http://img/3.jpg')],
    'c2|1': [DramaSiteItem(id: 'v4', title: '作品四', cover: 'http://img/4.jpg')],
  };

  @override
  Future<List<DramaSiteCategory>> categories() async {
    calls.add('categories');
    return const [DramaSiteCategory('c1', '分类一'), DramaSiteCategory('c2', '分类二')];
  }

  @override
  Future<DramaSiteCatalogPage> catalog(String categoryId, int page) async {
    calls.add('catalog:$categoryId:$page');
    final items = _pages['$categoryId|$page'] ?? const <DramaSiteItem>[];
    return DramaSiteCatalogPage(
      items: items,
      hasMore: categoryId == 'c1' && page == 1,
    );
  }

  @override
  Future<DramaSiteDetail> detail(String seriesId) async {
    calls.add('detail:$seriesId');
    return DramaSiteDetail(
      id: seriesId,
      title: '详情$seriesId',
      cover: '',
      episodes: [DramaSiteEpisode(videoId: seriesId, title: '正片')],
    );
  }

  @override
  Future<DramaPlaySource> playSource(DramaSiteEpisode episode) async {
    calls.add('play:${episode.videoId}');
    return DramaPlaySource(url: 'http://cdn.example/${episode.videoId}.m3u8');
  }

  @override
  Future<List<DramaSiteItem>> search(String query) async {
    calls.add('search:$query');
    return const [DramaSiteItem(id: 's1', title: '搜索命中', cover: '')];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory supportDir;
  late Directory saveDir;
  late _RecordingExecutor executor;
  late _GuardFetcher fetcher;
  late _FakeSpiderClient pyClient;
  late _FakeSpiderClient jarClient;
  late List<String> resolvedIds;
  late WhosCrawlService service;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('whos_spider_test');
    supportDir = Directory(path.join(root.path, 'support'));
    saveDir = Directory(path.join(root.path, 'save'));
    SharedPreferences.setMockInitialValues({
      WhosSavePath.prefsKey: saveDir.path,
    });
    executor = _RecordingExecutor();
    fetcher = _GuardFetcher();
    pyClient = _FakeSpiderClient();
    jarClient = _FakeSpiderClient();
    resolvedIds = [];
    service = whosCrawlServiceForTest(
      fetcher: fetcher,
      executorFactory: (_) async => executor,
      exportStoreFactory: (_) async => throw UnimplementedError(),
      supportDirProvider: () async => supportDir,
      spiderClientResolver: (siteId) async {
        resolvedIds.add(siteId);
        return switch (siteId) {
          'site-py' => pyClient,
          'site-jar' => jarClient,
          _ => null,
        };
      },
    );
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  WhosCrawlSettings settingsFor(String siteId, String engine) =>
      WhosCrawlSettings(mode: WhosCrawlMode.full, videoPageLimit: 5)
        ..targetSiteId = siteId
        ..targetSiteName = '桩站$siteId'
        ..targetEngine = engine;

  Future<int> spiderStagedCount() async {
    final store = WhosCrawlStore(
      Directory(path.join(supportDir.path, 'whos_crawl_work')),
    );
    await store.open();
    var count = 0;
    await for (final _ in store.streamSpiderVideos()) {
      count++;
    }
    return count;
  }

  test('Python 站：走 py 客户端分发、接口调用序与落库计数对平', () async {
    await service.start(settingsFor('site-py', WhosCrawlEngine.python));

    expect(resolvedIds, ['site-py']);
    expect(jarClient.calls, isEmpty);
    expect(pyClient.calls.first, 'categories');
    expect(
      pyClient.calls.where((c) => c.startsWith('catalog:')).toList(),
      ['catalog:c1:1', 'catalog:c1:2', 'catalog:c2:1'],
    );
    // 每条都走了详情＋取流接口拿播放地址。
    expect(pyClient.calls.where((c) => c.startsWith('detail:')).length, 4);
    expect(pyClient.calls.where((c) => c.startsWith('play:')).length, 4);
    // 落库计数对平：暂存 4 条、INSERT 4 条、合并计数 4 新增。
    expect(await spiderStagedCount(), 4);
    expect(executor.videoInserts, 4);
    expect(service.state.value.runState, WhosCrawlRunState.completed);
    expect(service.state.value.mergeResult?.videosAdded, 4);
    // vod_id 带站前缀、来源记站 id（不冒充 whos）。
    final insert = executor.statements.firstWhere(
      (s) => s.startsWith('INSERT OR REPLACE INTO videos'),
    );
    expect(insert, contains("'site-py:v1'"));
    expect(insert, contains("'site-py'"));
    // 全程没碰裸抓取页器。
    expect(fetcher.urls, isEmpty);
  });

  test('Java 站：走 jar 客户端分发，py 客户端零调用', () async {
    await service.start(settingsFor('site-jar', WhosCrawlEngine.java));

    expect(resolvedIds, ['site-jar']);
    expect(pyClient.calls, isEmpty);
    expect(jarClient.calls.where((c) => c.startsWith('catalog:')).length, 3);
    expect(await spiderStagedCount(), 4);
    expect(executor.videoInserts, 4);
    expect(service.state.value.runState, WhosCrawlRunState.completed);
    expect(fetcher.urls, isEmpty);
  });

  test('无可用引擎的站：中文拦下，解析口与取页器都不碰', () async {
    await service.start(settingsFor('site-js', WhosCrawlEngine.unsupported));

    expect(service.state.value.runState, WhosCrawlRunState.failed);
    expect(service.state.value.error, contains('还没有可调用的爬虫引擎'));
    expect(service.state.value.error, contains('没有改用裸抓'));
    expect(resolvedIds, isEmpty);
    expect(fetcher.urls, isEmpty);
    expect(executor.videoInserts, 0);
  });

  test('登记在但客户端拿不到：中文拦下，不回退裸抓', () async {
    await service.start(settingsFor('site-gone', WhosCrawlEngine.python));

    expect(resolvedIds, ['site-gone']);
    expect(service.state.value.runState, WhosCrawlRunState.failed);
    expect(service.state.value.error, contains('找不到可用的蜘蛛客户端'));
    expect(fetcher.urls, isEmpty);
    expect(executor.videoInserts, 0);
  });
}
