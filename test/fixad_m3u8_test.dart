// FIXAD 智能去广告测试：交接 11 例移植到本树形状（wrap 往返、
// 电视判定、收口守卫、/fixad 路由）+ 算法夹具例（期望值取自
// 原版 JS 在 node 下的金标准实测，见 juhe_fixad_20261203/
// golden_run.mjs 与 golden_*.json）。
//
// 说明：期望值以原版 JS 对本文件夹具同输入的实跑为准（金标准
// 夹具与本文件夹具不是同一份输入时，数字以同输入实测为准）。
// 与 local_media_proxy_test 同口径：不初始化
// TestWidgetsFlutterBinding（它装的假 HttpClient 会拦真回环
// 请求），SharedPreferences 只用内存打桩。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/episode_source_cache.dart';
import 'package:fqapp/services/fixad_algorithm.dart';
import 'package:fqapp/services/fixad_m3u8.dart';
import 'package:fqapp/services/local_media_proxy.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 内存喂数的取数桩：routes 的键是 URL，值是正文（200）。
/// 未登记 URL 回 404 空正文、不抛错——与金标准跑批桩
/// （golden_run.mjs：未登记回 {code:404, content:""}）及生产
/// _httpFetch 的契约一致（HTTP 回包不抛错、只有传输层失败才抛）。
/// 算法的 302 探针取的就是这类回包：404＝探针无跳转、按差异
/// 判定继续；若在此抛错，算法会把探针失败当整体失败往外抛，
/// 与原版 JS 在金标准环境下的行为不一致。
FixAdFetcher _stubFetch(Map<String, String> routes) {
  return (url, headers, {required followRedirects}) async {
    final body = routes[url];
    if (body == null) {
      return (statusCode: 404, headers: const <String, String>{}, body: '');
    }
    return (statusCode: 200, headers: const <String, String>{}, body: body);
  };
}

int _segCount(String m3u8) =>
    m3u8.split('\n').where((l) => l.contains('#EXTINF')).length;

const _smoke1 = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:6
#EXT-X-MEDIA-SEQUENCE:0
#EXTINF:5,
aaa.ts
#EXTINF:5,
bbb.ts
#EXT-X-DISCONTINUITY
#EXTINF:5,
ccc.ts
#EXTINF:5,
ddd.ts
#EXT-X-DISCONTINUITY
#EXTINF:5,
eee.ts
#EXTINF:5,
fff.ts
#EXT-X-ENDLIST
''';

const _realistic = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:10
#EXT-X-MEDIA-SEQUENCE:0
#EXTINF:3.75,
https://ads.example.com/pre/a1.ts
#EXTINF:3.75,
https://ads.example.com/pre/a2.ts
#EXTINF:10,
https://cdn.example.com/show/s01.ts
#EXTINF:10,
https://cdn.example.com/show/s02.ts
#EXTINF:10,
https://cdn.example.com/show/s03.ts
#EXTINF:10,
https://cdn.example.com/show/s04.ts
#EXTINF:10,
https://cdn.example.com/show/s05.ts
#EXTINF:10,
https://cdn.example.com/show/s06.ts
#EXTINF:10,
https://cdn.example.com/show/s07.ts
#EXTINF:10,
https://cdn.example.com/show/s08.ts
#EXTINF:10,
https://cdn.example.com/show/s09.ts
#EXTINF:10,
https://cdn.example.com/show/s10.ts
#EXTINF:10,
https://cdn.example.com/show/s11.ts
#EXTINF:10,
https://cdn.example.com/show/s12.ts
#EXT-X-ENDLIST
''';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FixAdService.instance.resetForTest();
    FixAdService.fetchOverride = _stubFetch(const {});
  });

  group('算法夹具（金标准对照）', () {
    test('smoke1：DISCONTINUITY 分块，前两块删、末块留', () async {
      const url = 'http://h/v.m3u8';
      final r = await fixAdM3u8Ai(url, const {}, fetch: _stubFetch({url: _smoke1}));
      // 期望值＝原版 JS 对本夹具同输入的实测（404 桩语义）：
      // 6 段同 host 等长段里删前 4 段（aaa–ddd）、留 eee/fff。
      expect(r.removedTs, 4);
      expect(r.removedSec, 20.0);
      expect(_segCount(r.text), 2);
      expect(r.text, isNot(contains('ccc.ts')));
      expect(r.text, contains('http://h/eee.ts'));
      expect(r.text, contains('http://h/fff.ts'));
    });

    test('smoke2：master 嵌套跟进 + 相对分片绝对化', () async {
      const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000
sub/list.m3u8
''';
      const url = 'http://h/master.m3u8';
      final r = await fixAdM3u8Ai(
        url,
        const {},
        fetch: _stubFetch({url: master, 'http://h/sub/list.m3u8': _smoke1}),
      );
      // 子清单与 smoke1 同夹具，期望同其实测：删 4 段、留 2 段，
      // 相对分片按子清单地址绝对化。
      expect(r.removedTs, 4);
      expect(r.removedSec, 20.0);
      expect(_segCount(r.text), 2);
      expect(r.text, contains('http://h/sub/eee.ts'));
      expect(r.text, isNot(contains('ccc.ts')));
    });

    test('smoke3：加密清单不删段 + 全部 KEY URI 绝对化', () async {
      const body = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:6
#EXT-X-MEDIA-SEQUENCE:0
#EXT-X-KEY:METHOD=AES-128,URI="key1.bin",IV=0x00000000000000000000000000000001
#EXTINF:3,
seg1.ts
#EXTINF:3,
seg2.ts
#EXT-X-KEY:METHOD=AES-128,URI="key2.bin",IV=0x00000000000000000000000000000002
#EXTINF:6,
seg3.ts
#EXTINF:6,
seg4.ts
#EXTINF:6,
seg5.ts
#EXTINF:6,
seg6.ts
#EXTINF:6,
seg7.ts
#EXT-X-ENDLIST
''';
      const url = 'https://cdn.example.com/v/playlist.m3u8';
      final r = await fixAdM3u8Ai(url, const {}, fetch: _stubFetch({url: body}));
      // 期望值＝原版 JS 对本夹具同输入的实测：此夹具上不删段
      // （金标准 multikey 夹具是另一形态），7 段全留、两把 KEY
      // 的 URI 均绝对化。
      expect(r.removedTs, 0);
      expect(r.removedSec, 0.0);
      expect(_segCount(r.text), 7);
      expect(r.text, contains('https://cdn.example.com/v/seg1.ts'));
      expect(r.text, contains('URI="https://cdn.example.com/v/key1.bin"'));
      expect(r.text, contains('URI="https://cdn.example.com/v/key2.bin"'));
    });

    test('真实形态：跨 host 前贴 2 段被删，正片 12 段全留', () async {
      const url = 'https://cdn.example.com/show/ep1.m3u8';
      final r = await fixAdM3u8Ai(
        url,
        const {},
        fetch: _stubFetch({url: _realistic}),
      );
      // 广告 2 段共 7.5 秒（2×3.75）——期望值＝原版 JS 对本
      // 夹具同输入的实测（金标准 realistic 夹具的广告是 2×7.5
      // 秒、故其 removedSec 为 15.0，与本夹具不是同一份输入）。
      expect(r.removedTs, 2);
      expect(r.removedSec, 7.5);
      expect(_segCount(r.text), 12);
      expect(r.text, isNot(contains('ads.example.com')));
    });

    test('直播滚动清单（无 ENDLIST）不清洗、仅相对地址绝对化', () async {
      const live = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:6
#EXT-X-MEDIA-SEQUENCE:100
#EXTINF:6,
live100.ts
#EXTINF:6,
live101.ts
#EXTINF:6,
live102.ts
''';
      // 电视守卫的「原样返回」是绝对化后的文本（原版 JS 金标准
      // golden_live_rolling.json 同口径：先全量绝对化、再走守卫
      // 早退），不是输入逐字。
      const liveExpected = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:6
#EXT-X-MEDIA-SEQUENCE:100
#EXTINF:6,
http://h/live100.ts
#EXTINF:6,
http://h/live101.ts
#EXTINF:6,
http://h/live102.ts
''';
      const url = 'http://h/live.m3u8';
      final r = await fixAdM3u8Ai(url, const {}, fetch: _stubFetch({url: live}));
      expect(r.text.trim(), liveExpected.trim());
      expect(r.removedTs, 0);
    });

    test('哈希命名清单（≥20 字符十六进制名）白名单不清洗', () async {
      final hashBody = StringBuffer('#EXTM3U\n#EXT-X-TARGETDURATION:10\n');
      for (var i = 0; i < 10; i++) {
        hashBody.writeln('#EXTINF:10,');
        hashBody.writeln('a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d${i}ab.ts');
      }
      hashBody.writeln('#EXT-X-ENDLIST');
      const url = 'http://h/hash.m3u8';
      final r = await fixAdM3u8Ai(
        url,
        const {},
        fetch: _stubFetch({url: hashBody.toString()}),
      );
      expect(r.removedTs, 0);
      expect(_segCount(r.text), 10);
    });
  });

  group('wrap 往返（交接例 1、2）', () {
    test('m3u8 包裹：query 可解回原 url 与 headers', () {
      final wrapped = FixAdService.wrapFixAdUrl(
        'https://cdn.example.com/v/1.m3u8?token=ab',
        {'User-Agent': 'UA', 'Referer': 'https://r.example.com/'},
        9978,
      );
      expect(wrapped, isNotNull);
      final uri = Uri.parse(wrapped!);
      expect(uri.path, '/fixad');
      expect(uri.queryParameters['url'], 'https://cdn.example.com/v/1.m3u8?token=ab');
      final headers =
          jsonDecode(uri.queryParameters['headers']!) as Map<String, dynamic>;
      expect(headers['User-Agent'], 'UA');
      expect(headers['Referer'], 'https://r.example.com/');
    });

    test('非 m3u8 返回 null', () {
      expect(
        FixAdService.wrapFixAdUrl('https://cdn.example.com/v/1.mp4', const {}, 9978),
        isNull,
      );
      expect(FixAdService.isM3u8Url('https://x/v.M3U8?a=1'), isTrue);
      expect(FixAdService.isM3u8Url('https://x/v.mp4'), isFalse);
    });
  });

  group('isLivePlaylist（交接例 3、4、5）', () {
    test('点播清单（有 ENDLIST）不是直播', () {
      expect(FixAdService.isLivePlaylist(_smoke1), isFalse);
    });

    test('滚动清单（无 ENDLIST）是直播', () {
      expect(
        FixAdService.isLivePlaylist('#EXTM3U\n#EXTINF:6,\na.ts\n'),
        isTrue,
      );
    });

    test('master（无 EXTINF）不是直播', () {
      expect(
        FixAdService.isLivePlaylist(
          '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nsub.m3u8\n',
        ),
        isFalse,
      );
    });
  });

  group('applyToSource 收口（交接例 6、7、8 + 终端兜底）', () {
    EpisodeSource src(String url) => EpisodeSource(
      url,
      '',
      [
        EpisodeVariant(
          name: '高清',
          url: url.replaceFirst('1.m3u8', '1-hd.m3u8'),
          keyHex: '',
          height: 720,
        ),
      ],
      false,
      const [],
      const {'User-Agent': 'UA'},
      '',
      false,
    );

    test('开关关：原样返回同一实例（零变化自证）', () async {
      final source = src('https://cdn.example.com/v/1.m3u8');
      final out = await FixAdService.instance.applyToSource(source);
      expect(identical(out, source), isTrue);
    });

    test('开关开 + 非 m3u8：原样返回', () async {
      await FixAdPreference.setEnabled(true);
      final source = src('https://cdn.example.com/v/1.mp4');
      final out = await FixAdService.instance.applyToSource(source);
      expect(identical(out, source), isTrue);
    });

    test('开关开 + 回环地址：原样返回（不二次包裹）', () async {
      await FixAdPreference.setEnabled(true);
      final source = src('http://127.0.0.1:9978/r/tok/v/1.m3u8');
      final out = await FixAdService.instance.applyToSource(source);
      expect(identical(out, source), isTrue);
    });

    test('开关开 + m3u8：主地址与 variant 同包，originalUrl 存档', () async {
      await FixAdPreference.setEnabled(true);
      await LocalMediaProxy.instance.start();
      addTearDown(() => LocalMediaProxy.instance.stop());
      final source = src('https://cdn.example.com/v/1.m3u8');
      final out = await FixAdService.instance.applyToSource(source);
      expect(identical(out, source), isFalse);
      final uri = Uri.parse(out.url);
      expect(uri.path, '/fixad');
      expect(uri.queryParameters['url'], 'https://cdn.example.com/v/1.m3u8');
      expect(out.originalUrl, 'https://cdn.example.com/v/1.m3u8');
      expect(out.headers, source.headers);
      final variantUri = Uri.parse(out.variants.single.url);
      expect(variantUri.path, '/fixad');
      expect(
        variantUri.queryParameters['url'],
        'https://cdn.example.com/v/1-hd.m3u8',
      );
    });

    test('终端兜底：被包裹源失败回告后，下一次取源一次性直连原地址', () async {
      await FixAdPreference.setEnabled(true);
      await LocalMediaProxy.instance.start();
      addTearDown(() => LocalMediaProxy.instance.stop());
      final source = src('https://cdn.example.com/v/1.m3u8');
      final wrapped = await FixAdService.instance.applyToSource(source);
      expect(Uri.parse(wrapped.url).path, '/fixad');
      FixAdService.instance.noteInvalidated(wrapped);
      final bypassed = await FixAdService.instance.applyToSource(source);
      expect(identical(bypassed, source), isTrue);
      // 标记一次性：再下一次恢复包裹。
      final rewrapped = await FixAdService.instance.applyToSource(source);
      expect(Uri.parse(rewrapped.url).path, '/fixad');
    });
  });

  group('/fixad 路由（交接例 9、10、11 + 降级）', () {
    Future<HttpClientResponse> getFixAd(String path) async {
      await LocalMediaProxy.instance.start();
      final port = LocalMediaProxy.instance.port!;
      final client = HttpClient();
      final request = await client.getUrl(
        Uri.parse('http://127.0.0.1:$port$path'),
      );
      request.followRedirects = false;
      return request.close();
    }

    tearDown(() => LocalMediaProxy.instance.stop());

    test('缺 url 参数 → 400', () async {
      final response = await getFixAd('/fixad');
      expect(response.statusCode, 400);
    });

    test('非 http(s) url → 400', () async {
      final response = await getFixAd(
        '/fixad?url=${Uri.encodeComponent('file:///etc/passwd')}',
      );
      expect(response.statusCode, 400);
    });

    test('取数失败 → 302 透传（路由闸，去广告不阻断播放）', () async {
      FixAdService.fetchOverride = _stubFetch(const {});
      final response = await getFixAd(
        '/fixad?url=${Uri.encodeComponent('https://up.example.com/v.m3u8')}',
      );
      expect(response.statusCode, 302);
      expect(response.headers.value('location'), contains('/r/'));
    });

    test('正常路径：200 回清洗后清单（前贴已删）', () async {
      const up = 'https://cdn.example.com/show/ep1.m3u8';
      FixAdService.fetchOverride = _stubFetch({up: _realistic});
      final response = await getFixAd(
        '/fixad?url=${Uri.encodeComponent(up)}',
      );
      expect(response.statusCode, 200);
      final body = await response.transform(utf8.decoder).join();
      expect(_segCount(body), 12);
      expect(body, isNot(contains('ads.example.com')));
    });
  });
}
