// 2026-12-05 真机两报的回归锁：
// ① whos 直爬取页：早先只挂一个代取入口、它回 502 后全灭；
//    改多通道兜底（与 who's.py 蜘蛛同路）——逐通道回退、
//    挑战页不算真页、全灭时日志只许中文短句（无服务名/英文原文）。
// ② 蜘蛛路：开局不许再打「视频列表：共 0 项」假象、总页数
//    按实际取到的页实算、目标站不许拿 whos 回落地址冒充标签。
// ③ 状态机：新一轮开爬必须清掉上一轮的收尾文案，不许出现
//    「已取消」与「正在爬取」并存。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/actress/whos_crawl_service.dart';
import 'package:fqapp/actress/whos_crawl_settings.dart';
import 'package:fqapp/actress/whos_fetch.dart';
import 'package:fqapp/actress/whos_library_builder.dart';
import 'package:fqapp/services/drama_playback.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/drama_sites.dart';

// ---------------------------------------------------------------------------
// 取页层
// ---------------------------------------------------------------------------

String _realPage([int pad = 400]) =>
    '<html><body>${'片' * pad}<a href="/videos/abc">x</a></body></html>';

String _jsonWith(String code) => jsonEncode({
  'source': {'code': code},
});

/// 按字节构造响应（http.Response(String) 默认 latin1 编码、
/// 中文会抛错；真网络回的本就是字节，测试须照真形态构造）。
http.Response _resp(String body, int status) => http.Response.bytes(
  utf8.encode(body),
  status,
  headers: {'content-type': 'text/html; charset=utf-8'},
);

void main() {
  group('多通道取页', () {
    test('第一通道回 502 → 第二通道取回真页即成功，通道序对平', () async {
      final hosts = <String>[];
      final client = http_testing.MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'validator.nu') {
          return _resp('<html>502 Bad Gateway</html>', 502);
        }
        return _resp(_jsonWith(_realPage()), 200);
      });
      final fetcher = MultiChannelWhosFetcher(
        client: client,
        sleep: (_) async {},
      );
      final page = await fetcher.fetch(
        'https://whos.tv/videos/page-1',
        minLength: 100,
      );
      expect(page, isNotNull);
      expect(page!.length, greaterThan(100));
      expect(hosts, ['validator.nu', 'validator.nu', 'validator.w3.org']);
      expect(fetcher.lastFailure, isNull);
    });

    test('挑战页不算真页：两代取都给挑战/空页 → 直连真页兜底', () async {
      final hosts = <String>[];
      final challenge = 'Just a moment...${'x' * 300}';
      final client = http_testing.MockClient((request) async {
        hosts.add(request.url.host);
        switch (request.url.host) {
          case 'validator.nu':
            return _resp(_jsonWith(challenge), 200);
          case 'validator.w3.org':
            return _resp(_jsonWith(''), 200);
          default:
            return _resp(_realPage(), 200);
        }
      });
      final fetcher = MultiChannelWhosFetcher(
        client: client,
        sleep: (_) async {},
      );
      final page = await fetcher.fetch(
        'https://whos.tv/videos/page-2',
        minLength: 100,
      );
      expect(page, isNotNull);
      expect(page, isNot(contains('Just a moment')));
      expect(hosts.last, 'whos.tv');
    });

    test('全通道全灭：回 null、失败原因是中文短句、重试日志无服务名/英文原文', () async {
      final logs = <String>[];
      final client = http_testing.MockClient((request) async {
        if (request.url.host == 'whos.tv') {
          throw http.ClientException('Connection failed');
        }
        return _resp('bad gateway', 502);
      });
      final fetcher = MultiChannelWhosFetcher(
        client: client,
        sleep: (_) async {},
      )..onAttemptLog = logs.add;
      final page = await fetcher.fetch(
        'https://whos.tv/videos/page-3',
        minLength: 100,
      );
      expect(page, isNull);
      // 代取 502 与直连网络错并存时，报「通道不可用」而非误报没网。
      expect(fetcher.lastFailure?.kind, WhosFetchFailureKind.badStatus);
      expect(fetcher.lastFailure?.detail, isNot(contains('validator')));
      expect(logs, isNotEmpty);
      for (final line in logs) {
        expect(line, isNot(contains('validator')), reason: line);
        expect(line, isNot(contains('HTTP')), reason: line);
        expect(line, isNot(contains('Exception')), reason: line);
        expect(line, isNot(contains('502')), reason: line);
      }
    });

    test('第一通道第一试就取到真页：只发一次请求', () async {
      var count = 0;
      final client = http_testing.MockClient((request) async {
        count++;
        return _resp(_jsonWith(_realPage()), 200);
      });
      final fetcher = MultiChannelWhosFetcher(
        client: client,
        sleep: (_) async {},
      );
      final page = await fetcher.fetch(
        'https://whos.tv/videos',
        minLength: 100,
      );
      expect(page, isNotNull);
      expect(count, 1);
    });
  });

  group('蜘蛛路相位/标签/状态机', () {
    late Directory root;
    late Directory supportDir;
    late Directory saveDir;
    late _RecordingExecutor executor;
    late _GuardFetcher fetcher;
    late _FakeSpiderClient pyClient;
    late Completer<void>? gate;
    late WhosCrawlService service;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('whos_fix_test');
      supportDir = Directory(path.join(root.path, 'support'));
      saveDir = Directory(path.join(root.path, 'save'));
      SharedPreferences.setMockInitialValues({
        WhosSavePath.prefsKey: saveDir.path,
      });
      executor = _RecordingExecutor();
      fetcher = _GuardFetcher();
      gate = null;
      pyClient = _FakeSpiderClient(() => gate);
      service = whosCrawlServiceForTest(
        fetcher: fetcher,
        executorFactory: (_) async => executor,
        exportStoreFactory: (_) async => throw UnimplementedError(),
        supportDirProvider: () async => supportDir,
        spiderClientResolver: (siteId) async =>
            siteId == 'site-py' ? pyClient : null,
      );
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    WhosCrawlSettings spiderSettings() =>
        WhosCrawlSettings(mode: WhosCrawlMode.full, videoPageLimit: 5)
          ..targetSiteId = 'site-py'
          ..targetSiteName = '🔞潮流AV'
          ..targetBaseUrl = ''
          ..targetEngine = WhosCrawlEngine.python;

    test('蜘蛛开局：无「共 0 项」假象、总页数按实取页数算', () async {
      await service.start(spiderSettings());

      expect(service.state.value.runState, WhosCrawlRunState.completed);
      final logs = service.logLines.value;
      expect(
        logs.where((l) => l.contains('共 0 项')),
        isEmpty,
        reason: logs.join('\n'),
      );
      expect(
        logs.any((l) => l.contains('按它的分类逐页取数')),
        isTrue,
        reason: logs.join('\n'),
      );
      // 桩蜘蛛共 3 页（分类一 2 页＋分类二 1 页）＋收尾落库 1。
      final videos = service.state.value.phases.firstWhere(
        (p) => p.phase == WhosCrawlPhase.videos,
      );
      expect(videos.total, 3);
      expect(videos.done, 3);
      expect(service.state.value.runTotal, 4);
      expect(service.state.value.runDone, 4);
    });

    test('蜘蛛目标站标签：不拿 whos 回落地址冒充、开始行带引擎名', () async {
      await service.start(spiderSettings());

      final startLine = service.logLines.value.firstWhere(
        (l) => l.contains('开始爬取'),
      );
      expect(startLine, contains('🔞潮流AV'));
      expect(startLine, contains('Python 蜘蛛'));
      expect(startLine, isNot(contains('whos.tv')), reason: startLine);
    });

    test('新一轮开爬清掉上一轮收尾文案（不许已取消/正在爬取并存）', () async {
      // 第一轮跑完：状态里留下「爬取完成…」收尾文案。
      await service.start(spiderSettings());
      expect(service.state.value.message, isNotNull);

      // 第二轮：分类接口挂闸，停在爬取中途看状态。
      gate = Completer<void>();
      final running = service.start(spiderSettings());
      for (var i = 0; i < 100 && !service.state.value.running; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(service.state.value.running, isTrue);
      expect(service.state.value.message, isNull);
      expect(service.state.value.error, isNull);

      gate!.complete();
      await running;
    });
  });
}

/// 记录型执行器（与 whos_spider_crawl_test 同款口径的最小版）：
/// 记语句、按 INSERT 回查 videos 现状，让合并器计数不失真。
class _RecordingExecutor implements WhosDbExecutor {
  final List<String> statements = [];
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

/// 桩蜘蛛客户端：分类一 2 页、分类二 1 页，共 4 条。
/// [gateOf] 给出闸门时 categories() 等闸门放行（状态机测试用）。
class _FakeSpiderClient implements DramaSiteContentClient {
  _FakeSpiderClient(this.gateOf);

  final Completer<void>? Function() gateOf;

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
    final gate = gateOf();
    if (gate != null) await gate.future;
    return const [
      DramaSiteCategory('c1', '分类一'),
      DramaSiteCategory('c2', '分类二'),
    ];
  }

  @override
  Future<DramaSiteCatalogPage> catalog(String categoryId, int page) async {
    final items = _pages['$categoryId|$page'] ?? const <DramaSiteItem>[];
    return DramaSiteCatalogPage(
      items: items,
      hasMore: categoryId == 'c1' && page == 1,
    );
  }

  @override
  Future<DramaSiteDetail> detail(String seriesId) async {
    return DramaSiteDetail(
      id: seriesId,
      title: '详情$seriesId',
      cover: '',
      episodes: [DramaSiteEpisode(videoId: seriesId, title: '正片')],
    );
  }

  @override
  Future<DramaPlaySource> playSource(DramaSiteEpisode episode) async {
    return DramaPlaySource(url: 'http://cdn.example/${episode.videoId}.m3u8');
  }

  @override
  Future<List<DramaSiteItem>> search(String query) async {
    return const [DramaSiteItem(id: 's1', title: '搜索命中', cover: '')];
  }
}
