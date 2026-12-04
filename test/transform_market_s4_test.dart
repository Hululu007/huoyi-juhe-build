import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fqapp/services/fxp/market_compat.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';
import 'package:fqapp/services/idj_plugin_store.dart';
import 'package:fqapp/services/live_subscriptions.dart';
import 'package:fqapp/services/transform/huoyi_pack.dart';
import 'package:fqapp/services/transform/transform_market_binding.dart';
import 'package:fqapp/widgets/mine/plugin_market_xp.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 火蚁变身包 S4 市场段验收：
/// - 已装分账存储落地：装/卸/切包/恢复内置四态，两本账只隔离
///   不删除（DS 台账与插件版本表各验一条真安装链）；
/// - 归属段呈现：火蚁段只列 .exe 仓口径条目（与火蚁自家仓库
///   客户端对同一索引的取舍一致），内置段全量、形态零变化；
/// - cores 名牌合流：变身语境与内置语境同口径——ffi 条目整条
///   跳过、缺名判无效、名牌与归属门照常，插件计数不被污染。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final store = PluginMarketStore.instance;
  late Directory supportDir;
  late Directory docsDir;
  late TransformMarketBinding binding;

  const pathProviderChannel = MethodChannel(
    'plugins.flutter.io/path_provider',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = Directory.systemTemp.createTempSync('s4_support_');
    docsDir = Directory.systemTemp.createTempSync('s4_docs_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
          switch (call.method) {
            case 'getApplicationSupportDirectory':
              return supportDir.path;
            case 'getApplicationDocumentsDirectory':
              return docsDir.path;
            case 'getTemporaryDirectory':
              return docsDir.path;
            default:
              return null;
          }
        });
    IdjPluginStore.probeHandler =
        ({
          required String pluginId,
          required String script,
          required Map<String, dynamic> manifest,
        }) async {};
    PluginMarketStore.resetTestHooks();
    binding = TransformMarketBinding();
    PluginMarketStore.boundMarketBinding = binding;
    LiveSubscriptionStore.instance.resetForTest();
  });

  tearDown(() async {
    PluginMarketStore.resetTestHooks();
    LiveSubscriptionStore.fetchTextForTest = null;
    LiveSubscriptionStore.instance.resetForTest();
    IdjPluginStore.probeHandler = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
    if (docsDir.existsSync()) docsDir.deleteSync(recursive: true);
  });

  group('归属段判定（纯函数）', () {
    bool inSection({
      String format = '',
      String url = '',
      String entryType = '',
      required String section,
    }) => marketEntryInSection(
      format: format,
      url: url,
      entryType: entryType,
      section: section,
    );

    test('火蚁段只收 .exe 仓口径（fxp1 格式或 .exe 地址）', () {
      expect(inSection(format: 'fxp1', url: 'packages/a.exe', section: 'huoyi'),
          isTrue);
      expect(inSection(format: '', url: 'packages/a.exe', section: 'huoyi'),
          isTrue);
      // .idjplugin 文本包在火蚁侧走它自己的 idj 索引，不进本段。
      expect(
          inSection(url: 'packages/a.idjplugin', section: 'huoyi'), isFalse);
      // DS 原生条目（带 type）是鸿蒙那家的货，形态再像也不进。
      expect(
          inSection(
              format: 'fxp1',
              url: 'packages/a.exe',
              entryType: 'live',
              section: 'huoyi'),
          isFalse);
    });

    test('内置段与未登记段全量（现行形态不被清空）', () {
      for (final section in ['hongmeng', '', 'unknown-pack']) {
        expect(inSection(format: 'fxp1', url: 'a.exe', section: section),
            isTrue);
        expect(inSection(url: 'a.idjplugin', section: section), isTrue);
        expect(
            inSection(entryType: 'live', section: section), isTrue);
      }
    });
  });

  group('已装分账（DS 台账链）', () {
    const m3u = '#EXTM3U\n'
        '#EXTINF:-1 group-title="央视",CCTV-1\n'
        'https://example.com/cctv1.m3u8\n';

    String liveJson(String name) => jsonEncode({
      'lives': [
        {'name': name, 'url': 'https://example.com/$name.m3u', 'epg': ''},
      ],
    });

    MarketPluginEntry dsLiveEntry(String id, List<int> bytes) =>
        MarketPluginEntry(
          pluginId: id,
          name: '测试直播-$id',
          version: '1.0.0',
          url: 'packages/$id.json',
          format: '',
          sha256: '',
          size: bytes.length,
          stations: 0,
          category: 'app',
          updatedAt: '',
          entryType: 'live',
          md5: md5.convert(bytes).toString(),
          platforms: const ['android'],
        );

    test('装/切包/恢复内置/再切回四态：两本账独立、互不删除', () async {
      final bytesA = utf8.encode(liveJson('甲组'));
      final bytesB = utf8.encode(liveJson('乙组'));
      final entryA = dsLiveEntry('live-a', bytesA);
      final entryB = dsLiveEntry('live-b', bytesB);
      LiveSubscriptionStore.fetchTextForTest = (_) async => m3u;
      final prefs = await SharedPreferences.getInstance();

      // 内置账装 A：落在历史键。
      PluginMarketStore.downloadBytesForTest = (_) async => bytesA;
      expect((await store.install(entryA)).ok, isTrue);
      expect(await store.installedVersions(), containsPair('live-a', '1.0.0'));
      expect(prefs.getString('ds_market_ledger_v1'), contains('live-a'));

      // 切火蚁：读火蚁账（空），A 不是被删、是账换了。
      binding.bind(huoyiPackManifest);
      expect(await store.installedVersions(), isNot(contains('live-a')));

      // 火蚁账装 B：落在带分账键后缀的物理键，内置账一字未动。
      PluginMarketStore.downloadBytesForTest = (_) async => bytesB;
      expect((await store.install(entryB)).ok, isTrue);
      final huoyiInstalled = await store.installedVersions();
      expect(huoyiInstalled, containsPair('live-b', '1.0.0'));
      expect(huoyiInstalled, isNot(contains('live-a')));
      expect(prefs.getString('ds_market_ledger_v1__installed@huoyi'),
          contains('live-b'));
      expect(prefs.getString('ds_market_ledger_v1'), contains('live-a'));
      expect(prefs.getString('ds_market_ledger_v1'),
          isNot(contains('live-b')));

      // 恢复内置：读回内置账，B 不串进来。
      binding.restoreBuiltin();
      final builtinInstalled = await store.installedVersions();
      expect(builtinInstalled, containsPair('live-a', '1.0.0'));
      expect(builtinInstalled, isNot(contains('live-b')));

      // 再切火蚁：B 还在（切换从不删账）。
      binding.bind(huoyiPackManifest);
      expect(await store.installedVersions(), containsPair('live-b', '1.0.0'));

      // 在火蚁账卸载 B：只动火蚁账，内置账的 A 还在。
      final un = await store.uninstall(entryB);
      expect(un.ok, isTrue);
      expect(await store.installedVersions(), isNot(contains('live-b')));
      binding.restoreBuiltin();
      expect(await store.installedVersions(), containsPair('live-a', '1.0.0'));
    });
  });

  group('已装分账（插件版本表链）', () {
    test('idj 插件装进火蚁账：版本表按包隔离，恢复内置读不到', () async {
      final bytes =
          File('test/fixtures/idj_chengguo.idjplugin').readAsBytesSync();
      final entry = MarketPluginEntry(
        pluginId: 'com.idj.ext.chengguo',
        name: '橙果短剧',
        version: '1.2.0',
        url: 'packages/chengguo.idjplugin',
        format: '',
        sha256: '',
        size: bytes.length,
        stations: 1,
        category: 'idj',
        updatedAt: '',
      );
      binding.bind(huoyiPackManifest);
      PluginMarketStore.downloadBytesForTest = (_) async => bytes;
      final outcome = await store.install(entry);
      expect(outcome.ok, isTrue, reason: outcome.message);
      expect(await store.installedVersions(),
          containsPair('com.idj.ext.chengguo', '1.2.0'));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('fxp_market_installed_v1__installed@huoyi'),
          contains('com.idj.ext.chengguo'));
      expect(prefs.getString('fxp_market_installed_v1'), isNull);

      binding.restoreBuiltin();
      expect(await store.installedVersions(),
          isNot(contains('com.idj.ext.chengguo')));
      // 切回来还在：隔离不是删除。
      binding.bind(huoyiPackManifest);
      expect(await store.installedVersions(),
          containsPair('com.idj.ext.chengguo', '1.2.0'));
    });
  });

  group('归属段呈现（真索引夹具）', () {
    test('火蚁段只列 .exe 仓条目 141/200，内置段全量', () async {
      SharedPreferences.setMockInitialValues({
        'fxp_market_cache_v1':
            File('test/fixtures/market_index.json').readAsStringSync(),
      });
      final entries = await store.load();
      expect(entries.length, 200);
      expect(store.entriesInActiveSection.length, 200);
      expect(store.activeMarketSpec.displayName, isEmpty);

      binding.bind(huoyiPackManifest);
      final huoyiEntries = store.entriesInActiveSection;
      expect(huoyiEntries.length, 141);
      expect(huoyiEntries.every((e) => e.isFxp), isTrue);
      expect(huoyiEntries.map((e) => e.pluginId),
          contains('com.fanren.plugin.py.chaoliu'));
      expect(huoyiEntries.map((e) => e.pluginId),
          isNot(contains('mediaProxy')));
      expect(store.activeMarketSpec.displayName, '火蚁插件市场');

      binding.restoreBuiltin();
      expect(store.entriesInActiveSection.length, 200);
    });
  });

  group('cores 名牌合流（变身语境同口径）', () {
    Map<String, dynamic> coreRow({
      required String id,
      String? name,
      String shell = '',
      String protocol = '',
      bool withFingerprint = true,
    }) {
      final row = <String, dynamic>{
        'pluginId': id,
        'coreVersion': '0.1.0',
        'abi': 'arm64-v8a',
        'url': 'cores/$id.so',
        'sha256': 'aabbcc',
        'size': 10,
        'updatedAt': '2026-12-04',
      };
      if (name != null) row['name'] = name;
      if (shell.isNotEmpty) row['shell'] = shell;
      if (protocol.isNotEmpty) row['protocol'] = protocol;
      if (withFingerprint) row['fingerprint'] = 107169241;
      return row;
    }

    test('ffi 解析保留（段二真装路）、缺名无效、名牌与归属门在两包语境一致', () async {
      final fixture = jsonDecode(
        File('test/fixtures/market_index.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      fixture['cores'] = <Map<String, dynamic>>[
        coreRow(
          id: 'com.hongmeng.yingshi.core.fqapi',
          name: '鸿蒙影视',
          shell: 'hongmeng-yingshi',
        ),
        coreRow(id: 'com.fanren.core.fqapi', name: '凡人影视', shell: 'fanren'),
        // 火蚁形态芯：protocol=ffi、无 FRB 指纹——段二起解析
        // 保留（本壳有 Moyi 真装路），但不许被误读成 FRB 芯：
        // 接口面必须是 Moyi 种、归属标火蚁。
        coreRow(
          id: 'com.huoyi.core.moyi',
          name: '火蚁',
          shell: 'huoyi',
          protocol: 'ffi',
          withFingerprint: false,
        ),
        coreRow(id: 'com.hongmeng.yingshi.core.noname', name: null),
      ];
      SharedPreferences.setMockInitialValues({
        'fxp_market_cache_v1': jsonEncode(fixture),
      });

      for (final bindHuoyi in [false, true]) {
        if (bindHuoyi) {
          binding.bind(huoyiPackManifest);
        } else {
          binding.restoreBuiltin();
        }
        await store.load();
        final ids = store.coreEntries.map((e) => e.pluginId).toList();
        expect(ids.length, 3, reason: 'bindHuoyi=$bindHuoyi');
        expect(ids, contains('com.hongmeng.yingshi.core.fqapi'));
        expect(ids, contains('com.fanren.core.fqapi'));
        expect(ids, contains('com.huoyi.core.moyi'));
        expect(ids, isNot(contains('com.hongmeng.yingshi.core.noname')));
        final moyi = store.coreEntries
            .firstWhere((e) => e.pluginId == 'com.huoyi.core.moyi');
        expect(moyi.isFfi, isTrue);
        expect(moyi.attributionLabel, contains('火蚁'));
        final own = store.coreEntries
            .firstWhere((e) => e.pluginId == 'com.hongmeng.yingshi.core.fqapi');
        expect(own.name, '鸿蒙影视');
        expect(own.attributionLabel, '自研（主）');
        final foreign = store.coreEntries
            .firstWhere((e) => e.pluginId == 'com.fanren.core.fqapi');
        expect(foreign.attributionLabel, contains('外来芯'));
        // 插件侧不被 cores 污染（与既有口径同数；段二建路后
        // 可装数 154，DS Python 运行时专项 +1 → 155，见
        // market_compat_test 聚合口径）。
        expect(store.entries.length, 200);
        expect(store.entries.where((e) => e.installable).length, 155);
      }
    });
  });

  group('市场页随包呈现（widget）', () {
    Map<String, dynamic> miniIndex() => <String, dynamic>{
      'name': '测试市场',
      'plugins': <Map<String, dynamic>>[
        {
          'pluginId': 'com.fanren.plugin.py.teststation',
          'name': '火蚁段可见站',
          'version': '1.0.0',
          'url': 'packages/teststation.exe',
          'format': 'fxp1',
          'sha256': 'abc',
          'size': 10,
          'stations': 1,
          'category': '影视',
          'updatedAt': '2026-12-04',
        },
        {
          'pluginId': 'ds-live-x',
          'name': '鸿蒙段直播包',
          'version': '1.0.0',
          'url': 'packages/ds-live.json',
          'format': '',
          'type': 'live',
          'category': 'app',
          'md5': 'abc',
          'platforms': ['android'],
          'updatedAt': '2026-12-04',
        },
        {
          'pluginId': 'com.idj.ext.demo',
          'name': '文本插件某',
          'version': '1.0.0',
          'url': 'packages/demo.idjplugin',
          'format': '',
          'sha256': 'abc',
          'size': 10,
          'stations': 1,
          'category': 'idj',
          'updatedAt': '2026-12-04',
        },
      ],
    };

    testWidgets('火蚁段：标题换包市场名、只列 .exe 条目；恢复内置全回', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'fxp_market_cache_v1': jsonEncode(miniIndex()),
      });
      binding.bind(huoyiPackManifest);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: PluginMarketSection()),
          ),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('火蚁插件市场'), findsOneWidget);
      expect(find.text('火蚁段可见站'), findsOneWidget);
      expect(find.text('鸿蒙段直播包'), findsNothing);
      expect(find.text('文本插件某'), findsNothing);

      // 恢复内置：绑定监听触发重读，标题与货架全回原样。
      binding.restoreBuiltin();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('插件市场'), findsOneWidget);
      expect(find.text('鸿蒙段直播包'), findsOneWidget);
      expect(find.text('文本插件某'), findsOneWidget);
    });
  });
}
