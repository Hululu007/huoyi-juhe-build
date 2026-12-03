// _RealHttpOverrides 的空覆写是故意的（走基类实现建真客户端，
// 绕开测试绑定的 HTTP 替身，与 site_import_flow_test 同款接缝）。
// ignore_for_file: unnecessary_overrides
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/live_subscriptions.dart';
import 'package:fqapp/services/source_registry.dart';

/// TVBox 配置生态步 1（登记层）：真样本形态配置（相对引用、
/// jar/接口/py/JS/隐藏/XBPQ 六类站 + 三形态直播 + 解析段 +
/// 其它段）经本地服务器整批导入——解析→登记→片库可选→点站
/// 出数据全链；直播按归属接入订阅店、重导不重复、删配置连带
/// 清；多仓逐仓导入与整树删除；本地宽松文本（注释/尾逗号）
/// 配置同样走通。
///
/// 样本形态按渔老 WebHTV 开发文档的配置协议造（ spider 相对
/// 引用、type/hide 字段、lives 的 url/groups/api 三形态、
/// parses 段、多仓 urls），不是凭空编的字段。
class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

const _homeHtml = '''
<html><body>
<div class="module-item"><a href="/voddetail/1001.html"><img src="/p1.jpg" alt="测试剧一"/></a><span>更新至12集</span></div>
<div class="module-item"><a href="/voddetail/1002.html"><img src="/p2.jpg" alt="测试剧二"/></a></div>
</body></html>
''';

const _liveM3u = '''
#EXTM3U
#EXTINF:-1 group-title="新闻",频道一
http://example.test/ch1.m3u8
#EXTINF:-1 group-title="新闻",频道二
http://example.test/ch2.m3u8
''';

const _tinyPy = '''
class Spider:
    def getName(self):
        return "tiny"
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late HttpServer server;
  late String base;

  String configJson() {
    return jsonEncode({
      'spider': './spider.jar',
      'sites': [
        {'key': 'jar1', 'name': 'Jar站', 'type': 3, 'api': 'csp_AppYs'},
        {
          'key': 'api1',
          'name': '接口站',
          'type': 1,
          'api': '$base/api.php/provide/vod/',
        },
        {'key': 'py1', 'name': 'Py站', 'type': 3, 'api': '$base/spider.py'},
        {
          'key': 'js1',
          'name': 'JS站',
          'type': 3,
          'api': './lib/drpy2.min.js',
          'ext': './js/site.js',
        },
        {
          'key': 'hid1',
          'name': '隐藏站',
          'type': 1,
          'api': '$base/api.php/provide/vod/',
          'hide': 1,
        },
        {
          'key': 'xb1',
          'name': '规则站',
          'api': 'csp_XBPQ',
          'ext': jsonEncode({'base': '$base/', 'cateUrl': '$base/cate'}),
        },
      ],
      'lives': [
        {'name': '远程直播', 'type': 0, 'url': '$base/live.m3u', 'epg': '$base/epg.xml'},
        {
          'name': '内嵌直播',
          'groups': [
            {
              'name': '央视',
              'channel': [
                {
                  'name': 'CCTV-1',
                  'urls': ['http://example.test/cctv1.m3u8'],
                },
              ],
            },
          ],
        },
        {'name': '蜘蛛直播', 'api': 'csp_Live'},
      ],
      'parses': [
        {'name': '解析一', 'type': 1, 'url': 'https://parse.example.com/?url='},
        {'name': '嗅探二', 'type': 0, 'url': 'https://parse2.example.com/'},
      ],
      'rules': [
        {'host': 'example.com'},
      ],
      'ads': ['ads.example.com'],
    });
  }

  String subConfigJson(String siteName) {
    return jsonEncode({
      'sites': [
        {
          'key': 'sub',
          'name': siteName,
          'type': 1,
          'api': '$base/api.php/provide/vod/',
        },
      ],
    });
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SourceRegistry.instance.debugResetForTest();
    LiveSubscriptionStore.instance.resetForTest();
    temp = await Directory.systemTemp.createTemp('tvbox_expand_');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApplicationSupportDirectory') return temp.path;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(channel, null),
    );
    const pyChannel = MethodChannel('juhe/pybridge');
    messenger.setMockMethodCallHandler(pyChannel, (call) async {
      if (call.method == 'status') {
        return jsonEncode({'available': false});
      }
      if (call.method == 'validate') {
        return jsonEncode({
          'ok': true,
          'hasSpider': true,
          'missing': [],
          'error': '',
        });
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(pyChannel, null));

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((request) {
      // 客户端按既有口径拼 $baseUrl/ 会出双斜杠（请求目标 //
      // 被 Uri 解析成空路径），真实服务器都归一处理，夹具同
      // 口径归一后再分发。
      var path = request.uri.path.replaceAll(RegExp(r'/+'), '/');
      if (path.isEmpty) path = '/';
      void send(String body, {String type = 'application/json'}) {
        request.response
          ..statusCode = 200
          ..headers.set('content-type', '$type; charset=utf-8')
          ..add(utf8.encode(body))
          ..close();
      }

      switch (path) {
        case '/config.json':
          send(configJson());
        case '/depot.json':
          send(
            jsonEncode({
              'urls': [
                {'name': '仓一', 'url': '$base/sub1.json'},
                {'name': '仓二', 'url': '$base/sub2.json'},
              ],
            }),
          );
        case '/sub1.json':
          send(subConfigJson('仓一站'));
        case '/sub2.json':
          send(subConfigJson('仓二站'));
        case '/live.m3u':
          send(_liveM3u, type: 'audio/x-mpegurl');
        case '/spider.py':
          send(_tinyPy, type: 'text/plain');
        case '/':
          send(_homeHtml, type: 'text/html');
        default:
          request.response
            ..statusCode = 404
            ..close();
      }
    });
    addTearDown(() => server.close(force: true));
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<T> zoned<T>(Future<T> Function() body) {
    return HttpOverrides.runZoned(
      body,
      createHttpClient: (context) =>
          _RealHttpOverrides().createHttpClient(context),
    );
  }

  List<SourceEntry> childrenOf(String configId) => [
    for (final entry in SourceRegistry.instance.custom)
      if (entry.extra['remoteConfigId'] == configId) entry,
  ];

  test('整批导入：六类站登记、直播接入、解析登记、点站出数据', () async {
    await zoned(() async {
      final parent = await SourceRegistry.instance.addRemoteJson(
        '样本配置',
        '$base/config.json',
      );
      expect(parent.detail, contains('已展开 6 个站'));
      expect(parent.detail, contains('直播接入 2 条'));
      expect(parent.detail, contains('1 条已登记待接入'));
      expect(parent.detail, contains('解析线 2 条已登记'));

      final children = childrenOf(parent.id);
      expect(children.length, 6);
      final byName = {for (final child in children) child.name: child};
      expect(byName['Jar站']!.kind, SourceKind.jarImport);
      expect(
        byName['Jar站']!.extra['jarUrl'],
        '$base/spider.jar',
        reason: '相对 spider 引用按配置地址解析',
      );
      expect(byName['接口站']!.kind, SourceKind.customMaccms);
      expect(byName['接口站']!.address, '$base/');
      expect(byName['Py站']!.kind, SourceKind.pyImport);
      final js = byName['JS站']!;
      expect(js.kind, SourceKind.tvboxJs);
      expect(js.address, '$base/lib/drpy2.min.js');
      expect(js.extra['ext'], '$base/js/site.js');
      expect(js.detail, contains('运行时待补齐'));
      final hidden = byName['隐藏站']!;
      expect(hidden.enabled, isFalse, reason: 'hide=1 登记保留但默认停用');
      expect(byName['规则站']!.kind, SourceKind.xbpqImport);

      // 父条目留档：解析段、待接入直播、其它段在场计数。
      final parses = parent.extra['parses'] as List;
      expect(parses.length, 2);
      expect((parses.first as Map)['name'], '解析一');
      final pending = parent.extra['livesPending'] as List;
      expect(pending.length, 1);
      expect((pending.single as Map)['name'], '蜘蛛直播');
      expect((parent.extra['otherSegments'] as Map)['rules'], 1);
      expect((parent.extra['otherSegments'] as Map)['ads'], 1);

      // 直播接入订阅店且带归属：远程一条（名称/EPG 以配置为
      // 准）、内嵌分组一条（频道可取）。
      final store = LiveSubscriptionStore.instance;
      await store.load();
      final subs = store.items
          .where((sub) => sub.origin == 'tvbox:${parent.id}')
          .toList();
      expect(subs.length, 2);
      final remote = subs.firstWhere((sub) => sub.isUrl);
      expect(remote.name, '远程直播');
      expect(remote.epg, '$base/epg.xml');
      expect(remote.channelCount, 2);
      final inline = subs.firstWhere((sub) => !sub.isUrl);
      expect(inline.name, '内嵌直播');
      final channels = store.channelsFor(inline);
      expect(channels.map((c) => c.title), contains('CCTV-1'));

      // 点站出数据：接口站客户端拉站首页解析出卡片。
      final problem = await SourceRegistry.instance.checkSite(
        byName['接口站']!.id,
      );
      expect(problem, isNull);
      final client = await SourceRegistry.instance.clientFor(
        byName['接口站']!.id,
      );
      final page = await client!.catalog('all', 1);
      expect(page.items.map((item) => item.title), contains('测试剧一'));
    });
  });

  test('重导不重复、删配置连带清子站与直播', () async {
    await zoned(() async {
      final first = await SourceRegistry.instance.addRemoteJson(
        '样本配置',
        '$base/config.json',
      );
      final second = await SourceRegistry.instance.addRemoteJson(
        '样本配置',
        '$base/config.json',
      );
      expect(second.id, first.id);
      expect(childrenOf(first.id).length, 6);
      final store = LiveSubscriptionStore.instance;
      await store.load();
      expect(
        store.items.where((sub) => sub.origin == 'tvbox:${first.id}').length,
        2,
        reason: '重导先清旧接入再接新的，不攒重复订阅',
      );
      await SourceRegistry.instance.removeCustom(first.id);
      expect(childrenOf(first.id), isEmpty);
      expect(SourceRegistry.instance.customById(first.id), isNull);
      expect(
        store.items.where((sub) => sub.origin == 'tvbox:${first.id}'),
        isEmpty,
        reason: '删配置连带清它接入的直播订阅',
      );
    });
  });

  test('多仓：逐仓导入、仓父记子配置、删仓整树清', () async {
    await zoned(() async {
      final depot = await SourceRegistry.instance.addRemoteJson(
        '多仓测试',
        '$base/depot.json',
      );
      expect(depot.detail, contains('已导入 2 个子配置'));
      final childIds = (depot.extra['depotConfigIds'] as List)
          .whereType<String>()
          .toList();
      expect(childIds.length, 2);
      final subSites = <SourceEntry>[];
      for (final id in childIds) {
        expect(SourceRegistry.instance.customById(id), isNotNull);
        subSites.addAll(childrenOf(id));
      }
      expect(subSites.map((e) => e.name), containsAll(['仓一站', '仓二站']));
      await SourceRegistry.instance.removeCustom(depot.id);
      for (final id in childIds) {
        expect(SourceRegistry.instance.customById(id), isNull);
        expect(childrenOf(id), isEmpty);
      }
      expect(SourceRegistry.instance.customById(depot.id), isNull);
    });
  });

  test('本地宽松文本配置：注释与尾逗号可导，纯直播配置可导', () async {
    await zoned(() async {
      final parent = await SourceRegistry.instance.addLocalTvboxConfig(
        '''
{
  // 注释行
  "sites": [
    {"key": "a", "name": "本地接口站", "api": "$base/api.php/provide/vod/", },
  ],
}
''',
        fileName: 'local.json',
      );
      final children = childrenOf(parent.id);
      expect(children.length, 1);
      expect(children.single.name, '本地接口站');
      expect(children.single.kind, SourceKind.customMaccms);

      final liveOnly = await SourceRegistry.instance.addLocalTvboxConfig(
        jsonEncode({
          'lives': [
            {'name': '本地直播', 'url': '$base/live.m3u'},
          ],
        }),
        fileName: 'liveonly.json',
      );
      expect(liveOnly.detail, contains('已展开 0 个站'));
      expect(liveOnly.detail, contains('直播接入 1 条'));
      final store = LiveSubscriptionStore.instance;
      await store.load();
      expect(
        store.items.any(
          (sub) => sub.origin == 'tvbox:${liveOnly.id}' && sub.channelCount == 2,
        ),
        isTrue,
      );
    });
  });
}
