// whos 爬取后台运行单测（用户令「要支持小化后台运行」）：
// 爬取开跑要把前台服务桥按爬取自己的标题起起来、结束按爬
// 取自己的结果标题收尾；前台服务没真起来（confirm 回
// false）时，窗口日志里必须明说保活没生效，不许静默。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/actress/import_job_service.dart';
import 'package:fqapp/actress/whos_crawl_service.dart';
import 'package:fqapp/actress/whos_crawl_settings.dart';
import 'package:fqapp/actress/whos_fetch.dart';
import 'package:fqapp/actress/whos_library_builder.dart';

import 'whos_crawl_engine_test.dart'
    show
        FakeWhosFetcher,
        FfiWhosDbExecutor,
        FfiExportStore,
        videosPage,
        detailPage,
        vectorCipher;

/// 记录型前台服务桥：记下 start/stop 的文案，confirm 回执可控。
class RecordingBridge extends ImportForegroundBridge {
  RecordingBridge({this.confirmResult = true});

  final bool confirmResult;
  final List<({String text, String? title})> starts = [];
  final List<({bool success, String text, String? resultOk, String? resultFail})>
  stops = [];

  @override
  Future<void> start(String text, {String? title}) async {
    starts.add((text: text, title: title));
  }

  @override
  Future<void> update(String text, double fraction) async {}

  @override
  Future<void> stop({
    required bool success,
    required String text,
    String? resultOk,
    String? resultFail,
  }) async {
    stops.add((
      success: success,
      text: text,
      resultOk: resultOk,
      resultFail: resultFail,
    ));
  }

  @override
  Future<bool> confirmRunning() async => confirmResult;
}

/// 列表页逐页手动放行的取页器：每页先挂起，测试按页
/// release；详情页即时回。用来钉死暂停闸的时序。
class GatedFetcher implements WhosSourceFetcher {
  final List<String> calls = [];
  final Map<String, Completer<String?>> _gates = {};

  @override
  Future<String?> fetch(String targetUrl, {required int minLength}) {
    calls.add(targetUrl);
    final last = targetUrl.split('/').last;
    // 详情页 /videos/<番号> 即时回；列表页 /videos 与
    // /videos/page-N 挂闸（page-N 别误判成详情）。
    if (targetUrl.contains('/videos/') && !last.startsWith('page-')) {
      return Future.value(detailPage(last, '详情标题'));
    }
    final c = Completer<String?>();
    _gates[targetUrl] = c;
    return c.future;
  }

  void release(String url) {
    final page = url.endsWith('/videos')
        ? 1
        : int.parse(url.split('page-').last);
    _gates[url]?.complete(
      videosPage('abc-00$page', vectorCipher, '标题$page'),
    );
  }

  void releaseAll() {
    for (final url in _gates.keys.toList()) {
      if (!_gates[url]!.isCompleted) release(url);
    }
  }
}

/// 记录列表取页并发峰值的取页器：列表页全挂闸、详情即时回。
class ConcurrencyFetcher implements WhosSourceFetcher {
  final List<String> calls = [];
  int inFlight = 0;
  int maxInFlight = 0;
  final Map<String, Completer<String?>> _gates = {};

  @override
  Future<String?> fetch(String targetUrl, {required int minLength}) {
    calls.add(targetUrl);
    final last = targetUrl.split('/').last;
    if (targetUrl.contains('/videos/') && !last.startsWith('page-')) {
      return Future.value(detailPage(last, '详情标题'));
    }
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    final c = Completer<String?>();
    _gates[targetUrl] = c;
    return c.future.whenComplete(() => inFlight--);
  }

  void release(String url) {
    final page = url.endsWith('/videos')
        ? 1
        : int.parse(url.split('page-').last);
    _gates[url]?.complete(videosPage('abc-10$page', vectorCipher, '标题$page'));
  }

  void releaseAll() {
    for (final url in _gates.keys.toList()) {
      if (!_gates[url]!.isCompleted) release(url);
    }
  }
}

/// 列表页慢回（900ms，越过保活确认的 800ms 门槛、触发一次
/// 进度发布）、详情页永远挂起的假取页器（让爬取停在进行中）。
class SlowThenHangFetcher implements WhosSourceFetcher {
  final List<Completer<String?>> pending = [];

  @override
  Future<String?> fetch(String targetUrl, {required int minLength}) async {
    if (targetUrl == 'https://whos.tv/videos') {
      await Future<void>.delayed(const Duration(milliseconds: 900));
      return videosPage('abc-123', vectorCipher, '标题一');
    }
    final c = Completer<String?>();
    pending.add(c);
    return c.future;
  }

  void releaseAll() {
    for (final c in pending) {
      if (!c.isCompleted) c.complete(null);
    }
    pending.clear();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory supportDir;
  late Directory saveDir;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('whos_bg_test');
    supportDir = Directory(path.join(root.path, 'support'));
    saveDir = Directory(path.join(root.path, 'save'));
    SharedPreferences.setMockInitialValues({
      WhosSavePath.prefsKey: saveDir.path,
    });
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  WhosCrawlSettings settings() => WhosCrawlSettings(
    mode: WhosCrawlMode.category,
    catVideoLibrary: true,
    catRankingSubs: {},
    catFrameDims: {},
    catTopicCats: {},
    videoStartPage: 1,
    videoPageLimit: 1,
  );

  test('爬取全程：前台服务按爬取标题起、按爬取结果标题收', () async {
    final bridge = RecordingBridge();
    final fetcher = FakeWhosFetcher({
      'https://whos.tv/videos': videosPage('abc-123', vectorCipher, '标题一'),
      'https://whos.tv/videos/abc-123': detailPage('abc-123', '详情标题'),
    });
    final service = whosCrawlServiceForTest(
      fetcher: fetcher,
      executorFactory: (p) => FfiWhosDbExecutor.open(p),
      exportStoreFactory: (p) => FfiExportStore.open(p),
      supportDirProvider: () async => supportDir,
      foreground: bridge,
    );

    await service.start(settings());

    expect(service.state.value.runState, WhosCrawlRunState.completed);
    expect(bridge.starts, hasLength(1));
    expect(bridge.starts.single.title, '正在爬取 whos 女优库');
    expect(bridge.stops, hasLength(1));
    expect(bridge.stops.single.success, isTrue);
    expect(bridge.stops.single.resultOk, 'whos 爬取完成');
    expect(bridge.stops.single.resultFail, 'whos 爬取已停');
  });

  test('前台服务没起来：进行中日志明说保活没生效', () async {
    final bridge = RecordingBridge(confirmResult: false);
    final fetcher = SlowThenHangFetcher();
    final service = whosCrawlServiceForTest(
      fetcher: fetcher,
      executorFactory: (p) => FfiWhosDbExecutor.open(p),
      exportStoreFactory: (p) => FfiExportStore.open(p),
      supportDirProvider: () async => supportDir,
      foreground: bridge,
    );

    final run = service.start(settings());
    // 确认逻辑借开爬 800ms 后的第一次进度发布查回执：列表页
    // 900ms 慢回触发进度发布后，等日志里出现保活警告。
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      if (service.logLines.value.any((l) => l.contains('后台保活没能启动'))) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(
      service.logLines.value.any((l) => l.contains('后台保活没能启动')),
      isTrue,
      reason: '日志=${service.logLines.value}',
    );

    service.cancel();
    fetcher.releaseAll();
    await run;
  });

  WhosCrawlSettings sixPageSettings() => WhosCrawlSettings(
    mode: WhosCrawlMode.category,
    catVideoLibrary: true,
    catRankingSubs: {},
    catFrameDims: {},
    catTopicCats: {},
    videoStartPage: 1,
    videoPageLimit: 6,
  );

  Future<void> waitCalls(List<String> calls, int n) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (calls.length < n) {
      if (DateTime.now().isAfter(deadline)) {
        throw TestFailure('等取页到 $n 次超时，实际 $calls');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('暂停：手头页处理完停在闸口、不取新页；继续后跑完', () async {
    final fetcher = GatedFetcher();
    final service = whosCrawlServiceForTest(
      fetcher: fetcher,
      executorFactory: (p) => FfiWhosDbExecutor.open(p),
      exportStoreFactory: (p) => FfiExportStore.open(p),
      supportDirProvider: () async => supportDir,
      foreground: RecordingBridge(),
    );

    final run = service.start(sixPageSettings());
    // 3 个工人各占一页（1/2/3 页都挂起中）。
    await waitCalls(fetcher.calls, 3);
    service.pause();
    expect(service.state.value.paused, isTrue);
    fetcher.release('https://whos.tv/videos');
    fetcher.release('https://whos.tv/videos/page-2');
    fetcher.release('https://whos.tv/videos/page-3');
    // 闸口生效：等一会儿，4/5/6 页不许被取。
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(fetcher.calls, hasLength(3), reason: '暂停中不许取新页');

    service.resume();
    expect(service.state.value.paused, isFalse);
    await waitCalls(fetcher.calls, 6);
    fetcher.releaseAll();
    await run.timeout(const Duration(seconds: 15));
    expect(service.state.value.runState, WhosCrawlRunState.completed);
    expect(service.state.value.paused, isFalse);
  });

  WhosCrawlSettings threadedSettings(int threads, int pages) =>
      sixPageSettings()
        ..videoPageLimit = pages
        ..threadCount = threads;

  test('线程设置：1 线程时一次只取一页', () async {
    final fetcher = ConcurrencyFetcher();
    final service = whosCrawlServiceForTest(
      fetcher: fetcher,
      executorFactory: (p) => FfiWhosDbExecutor.open(p),
      exportStoreFactory: (p) => FfiExportStore.open(p),
      supportDirProvider: () async => supportDir,
      foreground: RecordingBridge(),
    );

    final run = service.start(threadedSettings(1, 4));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(fetcher.calls, hasLength(1), reason: '1 线程不许并发取页');
    expect(fetcher.maxInFlight, 1);
    fetcher.release('https://whos.tv/videos');
    await waitCalls(fetcher.calls, 2);
    expect(fetcher.maxInFlight, 1, reason: '放行一页才取下一页');
    // 余下页逐页放行到收工（新页取到才有闸可放，循环等）。
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (service.state.value.running) {
      fetcher.releaseAll();
      if (DateTime.now().isAfter(deadline)) {
        throw TestFailure('1 线程爬取未在期限内收工');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await run;
    expect(service.state.value.runState, WhosCrawlRunState.completed);
  });

  test('线程设置：5 线程时五页同时在取', () async {
    final fetcher = ConcurrencyFetcher();
    final service = whosCrawlServiceForTest(
      fetcher: fetcher,
      executorFactory: (p) => FfiWhosDbExecutor.open(p),
      exportStoreFactory: (p) => FfiExportStore.open(p),
      supportDirProvider: () async => supportDir,
      foreground: RecordingBridge(),
    );

    final run = service.start(threadedSettings(5, 5));
    await waitCalls(fetcher.calls, 5);
    expect(fetcher.maxInFlight, 5, reason: '5 线程应五路同时取页');
    fetcher.releaseAll();
    await run.timeout(const Duration(seconds: 15));
    expect(service.state.value.runState, WhosCrawlRunState.completed);
  });

  test('线程设置：存档往返与钳制（1–10）', () {
    final restored = WhosCrawlSettings.fromJson(
      WhosCrawlSettings(threadCount: 7).toJson(),
    );
    expect(restored.threadCount, 7);
    expect(WhosCrawlSettings(threadCount: 0).effectiveThreadCount, 1);
    expect(WhosCrawlSettings(threadCount: 99).effectiveThreadCount, 10);
    expect(WhosCrawlSettings().threadCount, 3, reason: '默认 3 线程');
    // 老存档没有这个键：回默认 3，不许崩。
    final legacy = WhosCrawlSettings.fromJson(
      WhosCrawlSettings().toJson()..remove('threadCount'),
    );
    expect(legacy.threadCount, 3);
  });

  test('暂停中取消：闸口放行、任务落取消终局不挂死', () async {
    final fetcher = GatedFetcher();
    final service = whosCrawlServiceForTest(
      fetcher: fetcher,
      executorFactory: (p) => FfiWhosDbExecutor.open(p),
      exportStoreFactory: (p) => FfiExportStore.open(p),
      supportDirProvider: () async => supportDir,
      foreground: RecordingBridge(),
    );

    final run = service.start(sixPageSettings());
    await waitCalls(fetcher.calls, 3);
    service.pause();
    fetcher.releaseAll();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    service.cancel();
    await run.timeout(const Duration(seconds: 15));
    expect(service.state.value.runState, WhosCrawlRunState.cancelled);
    expect(service.state.value.paused, isFalse);
  });
}
