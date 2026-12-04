// 实时保存写入（用户 2026-12-05 令）：一键爬取不能等全部
// 阶段跑完才写库——每个阶段爬完就增量并入 .db（演员库当场
// 能看），取消/失败早停也要先把已爬到的收尾并入。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/actress/whos_crawl_service.dart';
import 'package:fqapp/actress/whos_crawl_settings.dart';
import 'package:fqapp/actress/whos_fetch.dart';

import 'whos_crawl_engine_test.dart'
    show
        FfiWhosDbExecutor,
        FfiExportStore,
        videosPage,
        detailPage,
        vectorCipher;

/// 带闸门的假取页器：登记了闸门的 URL 挂起，直到测试放行。
class GateFetcher implements WhosSourceFetcher {
  GateFetcher(this.pages);

  final Map<String, String?> pages;
  final Map<String, Completer<String?>> gates = {};
  final List<String> calls = [];

  void gate(String url) => gates.putIfAbsent(url, Completer<String?>.new);

  void release(String url, String? value) => gates[url]?.complete(value);

  @override
  Future<String?> fetch(String targetUrl, {required int minLength}) {
    calls.add(targetUrl);
    final g = gates[targetUrl];
    if (g != null) return g.future;
    return Future<String?>.value(pages[targetUrl]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory supportDir;
  late Directory saveDir;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('whos_realtime_test');
    supportDir = Directory(path.join(root.path, 'support'));
    saveDir = Directory(path.join(root.path, 'save'));
    SharedPreferences.setMockInitialValues({
      WhosSavePath.prefsKey: saveDir.path,
    });
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  WhosCrawlService makeService(GateFetcher fetcher) =>
      whosCrawlServiceForTest(
        fetcher: fetcher,
        executorFactory: (p) => FfiWhosDbExecutor.open(p),
        exportStoreFactory: (p) => FfiExportStore.open(p),
        supportDirProvider: () async => supportDir,
      );

  WhosCrawlSettings videosOnly({int? pageLimit}) => WhosCrawlSettings(
        mode: WhosCrawlMode.category,
        catVideoLibrary: true,
        catRankingSubs: {},
        catFrameDims: {},
        catTopicCats: {},
        videoStartPage: 1,
        videoPageLimit: pageLimit,
      );

  /// 轮询库文件直到条件成立（实时写入是异步落盘，给足轮次）。
  Future<bool> pollDb(
    Future<bool> Function() check, {
    int rounds = 200,
  }) async {
    for (var i = 0; i < rounds; i++) {
      try {
        if (await check()) return true;
      } catch (_) {
        // 库文件还没建/正被写锁住，下一轮再看。
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    return false;
  }

  Future<List<Map<String, Object?>>> readVideos() async {
    final dbPath = WhosSavePath.dbPathOf(saveDir.path);
    if (!await File(dbPath).exists()) return const [];
    final exec = await FfiWhosDbExecutor.open(dbPath);
    try {
      return await exec.query('SELECT vod_id FROM videos');
    } finally {
      await exec.close();
    }
  }

  test('实时写入：详情还挂着时，列表阶段的作品已经进库', () async {
    const detailUrl = 'https://whos.tv/videos/abc-123';
    final fetcher = GateFetcher({
      'https://whos.tv/videos': videosPage('abc-123', vectorCipher, '标题一'),
    });
    fetcher.gate(detailUrl);
    final service = makeService(fetcher);
    final run = service.start(videosOnly(pageLimit: 1));

    // 详情页取页挂起 = 整个爬取还没跑完；但列表阶段一完，
    // 作品必须已经在库里（旧行为是等全部阶段完才写库）。
    final landed = await pollDb(
      () async => (await readVideos()).isNotEmpty,
    );
    expect(landed, isTrue, reason: '列表阶段完了作品就该进库');
    // 行是合并中途先落的，日志在整笔并入完才打——等日志到齐
    // 再断言（等的时候详情还挂着、爬取仍在进行）。
    final logged = await pollDb(
      () async =>
          service.logLines.value.any((l) => l.contains('已实时写入库')),
    );
    expect(logged, isTrue);
    expect(service.state.value.running, isTrue);

    fetcher.release(detailUrl, detailPage('abc-123', '详情标题'));
    await run;
    final state = service.state.value;
    expect(state.runState, WhosCrawlRunState.completed,
        reason: '${state.error}');
    // 全轮口径：实时笔与收尾笔折合后，新增仍是 1（不重数）。
    expect(state.mergeResult?.videosAdded, 1);
    expect(state.mergeResult?.sqlExported, isTrue);
  });

  test('早停也写入：第二页挂起时取消，第一页作品照样进库', () async {
    const page2Url = 'https://whos.tv/videos/page-2';
    final fetcher = GateFetcher({
      'https://whos.tv/videos': videosPage('abc-123', vectorCipher, '标题一'),
      page2Url: null,
    });
    fetcher.gate(page2Url);
    final service = makeService(fetcher);
    final run = service.start(videosOnly(pageLimit: 2));

    // 等第一页取完、第二页已在取（阶段未完 = 没有实时笔）。
    final page2Called = await pollDb(
      () async => fetcher.calls.contains(page2Url),
    );
    expect(page2Called, isTrue);
    await pollDb(
      () async =>
          service.logLines.value.any((l) => l.contains('视频列表第 1 页完成')),
    );

    service.cancel();
    fetcher.release(page2Url, null);
    await run;

    expect(service.state.value.runState, WhosCrawlRunState.cancelled);
    final videos = await readVideos();
    expect(videos, hasLength(1));
    expect(videos.single['vod_id'], 'abc-123');
  });
}
