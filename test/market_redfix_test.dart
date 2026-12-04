import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_index_data.dart';
import 'package:fqapp/actress/jav_code_meta.dart';
import 'package:fqapp/services/app_update.dart';
import 'package:fqapp/services/core_library_binary.dart';
import 'package:fqapp/services/core_library_manager.dart';
import 'package:fqapp/services/fxp/fxp_package.dart';
import 'package:fqapp/services/fxp/market_compat.dart';
import 'package:fqapp/services/fxp/market_core.dart';
import 'package:fqapp/services/fxp/module_store.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';
import 'package:fqapp/services/idj_plugin_store.dart';
import 'package:fqapp/services/jar_bridge.dart';
import 'package:fqapp/services/live_subscriptions.dart';
import 'package:fqapp/services/py_bridge.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 段二红点清零专项（2026-12-04）：逐类建路的点装全程证据——
/// 判定单一事实源守卫、模块消费端（C-03/C-05/C-08/C-11/C-12）、
/// K-5 索引标准路（落点＋manifest＋每次读复算 sha＋装卸失效
/// 缓存＋加载器真读出）、data 包认不出文件整单点名、jar/直播
/// 真包点装出登记、idj FXPK 点装、ffi 核心真装入账、cores
/// 跳过账（全列口径的数据面）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory support;

  MarketPluginEntry entryOf({
    required String pluginId,
    required List<int> bytes,
    String name = '测试包',
    String version = '1.0.0',
    String category = '影视',
  }) {
    return MarketPluginEntry.fromJson({
      'pluginId': pluginId,
      'name': name,
      'version': version,
      'url': 'packages/${pluginId.split('.').last}.exe',
      'format': 'fxp1',
      'sha256': sha256.convert(bytes).toString(),
      'size': bytes.length,
      'stations': 0,
      'category': category,
      'updatedAt': '2026-12-04',
    })!;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PluginMarketStore.resetTestHooks();
    ActressIndexDataStore.resetForTest();
    ActressModuleStore.pyValidatorForTest = null;
    support = await Directory.systemTemp.createTemp('redfix_');
    ActressIndexDataStore.supportDirectoryForTest = support;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async {
      if (call.method == 'getApplicationSupportDirectory') return support.path;
      if (call.method == 'getApplicationDocumentsDirectory') {
        return support.path;
      }
      if (call.method == 'getTemporaryDirectory') return support.path;
      return null;
    });
    SourceRegistry.instance.debugResetForTest();
  });

  tearDown(() async {
    PluginMarketStore.resetTestHooks();
    ActressIndexDataStore.resetForTest();
    ActressModuleStore.pyValidatorForTest = null;
    JarBridge.debugForceSupported = null;
    IdjPluginStore.probeHandler = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    if (await support.exists()) await support.delete(recursive: true);
  });

  group('判定单一事实源（格式层白名单直引）', () {
    test('白名单每个 moduleId 都不许落进「不在认领名单」分支', () {
      expect(fxpKnownModuleIds, contains('actress'));
      for (final id in fxpKnownModuleIds) {
        final verdict = classifyModuleCompat('com.fanren.plugin.module.$id');
        expect(
          verdict.reason,
          isNot(contains('认领名单')),
          reason: '$id 被判定集误伤（与格式层白名单不同步）',
        );
      }
    });

    test('名单外模块红点且原因带认领名单口径', () {
      final verdict =
          classifyModuleCompat('com.fanren.plugin.module.unknownx');
      expect(verdict.universal, isFalse);
      expect(verdict.reason, contains('认领名单'));
    });
  });

  group('模块消费端（actress 标准件对表）', () {
    List<int> actressModulePkg({String descriptorId = 'actress'}) {
      final moduleJson = jsonEncode({
        'id': descriptorId,
        'name': '演员库',
        'sources': [
          {
            'file': 'py/missav.py',
            'name': 'MissAV',
            'homeUrl': 'https://missav.example',
          },
          {
            'file': 'py/chaoliu.py',
            'name': '潮流',
            'homeUrl': 'https://chaoliu.example',
          },
        ],
        'data': ['data/extra.txt'],
      });
      return buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.module.actress',
        name: '演员库模块',
        version: '1.0.0',
        module: {'id': 'actress'},
        payloads: [
          (type: 'module', name: 'module.json', bytes: utf8.encode(moduleJson)),
          (
            type: 'module',
            name: 'py/missav.py',
            bytes: utf8.encode('class Spider:\n  pass\n'),
          ),
          (
            type: 'module',
            name: 'py/chaoliu.py',
            bytes: utf8.encode('class Spider:\n  pass\n'),
          ),
          (
            type: 'module',
            name: 'data/extra.txt',
            bytes: utf8.encode('EXTRA-DATA'),
          ),
        ],
      );
    }

    test('点装全程通：登记出 py 路径表（C-11）、data 可读（C-12）、卸载注销（C-08）',
        () async {
      ActressModuleStore.pyValidatorForTest = (_) async => const PyValidation(
            ok: true,
            hasSpider: true,
            missing: [],
            error: '',
          );
      final bytes = actressModulePkg();
      final entry = entryOf(
        pluginId: 'com.fanren.plugin.module.actress',
        bytes: bytes,
        name: '演员库模块',
        category: 'app',
      );
      PluginMarketStore.downloadBytesForTest = (_) async => bytes;
      final store = PluginMarketStore.instance;
      final outcome = await store.install(entry);
      expect(outcome.ok, isTrue, reason: outcome.message);

      final modules = ActressModuleStore.instance;
      await modules.reload();
      expect(modules.actressInstalled, isTrue);
      final pyPaths = await modules.actressPyPaths();
      expect(pyPaths.keys,
          containsAll(['actressmod_missav', 'actressmod_chaoliu']));
      final data = await modules.readDataFile('actress', 'data/extra.txt');
      expect(utf8.decode(data!), 'EXTRA-DATA');

      final un = await store.uninstall(entry);
      expect(un.ok, isTrue, reason: un.message);
      await modules.reload();
      expect(modules.actressInstalled, isFalse);
    });

    test('描述 id 与包头声明对不上整包拒装（C-03），不落任何账', () async {
      final bytes = actressModulePkg(descriptorId: 'other');
      final entry = entryOf(
        pluginId: 'com.fanren.plugin.module.actress',
        bytes: bytes,
        name: '演员库模块',
        category: 'app',
      );
      PluginMarketStore.downloadBytesForTest = (_) async => bytes;
      final outcome = await PluginMarketStore.instance.install(entry);
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('对不上'));
      await ActressModuleStore.instance.reload();
      expect(ActressModuleStore.instance.actressInstalled, isFalse);
    });
  });

  group('K-5 索引标准路', () {
    test('落点＋manifest＋每次读复算 sha：改坏落盘文件即视为没有', () async {
      final payload = GZipCodec().encode(utf8.encode('TEST-001||测试标题\n'));
      final result = await ActressIndexDataStore.installFiles(
        pluginId: ActressIndexDataStore.indexPluginId,
        files: {'jav_code_meta.txt.gz': payload, 'mystery.txt': [1, 2, 3]},
      );
      expect(result.installed, ['jav_code_meta.txt.gz']);
      expect(result.unknownNames, ['mystery.txt']);
      final dir = Directory(
          '${support.path}/apk_plugins/${ActressIndexDataStore.indexPluginId}/data');
      expect(await File('${dir.path}/jav_code_meta.txt.gz').exists(), isTrue);
      expect(
          await File(
                  '${support.path}/apk_plugins/${ActressIndexDataStore.indexPluginId}/data_manifest.json')
              .exists(),
          isTrue);
      expect(
          await ActressIndexDataStore.readFileBytes('jav_code_meta.txt.gz'),
          payload);
      // 落盘被改坏：sha 复算不过 → 视为没有（加载器回内置兜底）。
      await File('${dir.path}/jav_code_meta.txt.gz')
          .writeAsBytes([9, 9, 9], flush: true);
      expect(
          await ActressIndexDataStore.readFileBytes('jav_code_meta.txt.gz'),
          isNull);
    });

    test('装完加载器真读出、卸后回内置（JavCodeMeta 全程）', () async {
      final payload = GZipCodec().encode(
          utf8.encode('TEST-001||外置标题\nTEST-002||另一部\n'));
      await ActressIndexDataStore.installFiles(
        pluginId: ActressIndexDataStore.indexPluginId,
        files: {'jav_code_meta.txt.gz': payload},
      );
      final meta = await JavCodeMeta.instance;
      expect(meta.metaForCode('TEST-001'), isNotNull);
      expect(meta.metaForCode('TEST-001')!.title, '外置标题');

      final removed = await ActressIndexDataStore.uninstall(
          ActressIndexDataStore.indexPluginId);
      expect(removed, isTrue);
      final back = await JavCodeMeta.instance;
      expect(back.metaForCode('TEST-001'), isNull);
    });

    test('data 包里认不出的文件整单失败并点名', () async {
      final bytes = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.data.actress_index',
        name: '索引数据包',
        version: '1.0.0',
        payloads: [
          (type: 'data', name: 'mystery.bin', bytes: [1, 2, 3]),
        ],
      );
      final entry = entryOf(
        pluginId: 'com.fanren.plugin.data.actress_index',
        bytes: bytes,
        name: '索引数据包',
        category: '数据',
      );
      PluginMarketStore.downloadBytesForTest = (_) async => bytes;
      final outcome = await PluginMarketStore.instance.install(entry);
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('mystery.bin'));
    });
  });

  group('jar / 直播真包点装', () {
    MarketPluginEntry sampleEntry(String fileName) {
      final bytes = File('test/fixtures/samples/$fileName').readAsBytesSync();
      final parsed = parseFxpPackage(bytes);
      return entryOf(
        pluginId: parsed.manifest.pluginId,
        bytes: bytes,
        name: parsed.manifest.name,
        version: parsed.manifest.version,
      );
    }

    test('jar 真包：点装登记 jarImport 站行、卸载摘除', () async {
      JarBridge.debugForceSupported = true;
      final file = File(
          'test/fixtures/samples/com_fanren_plugin_jar_zakahgdjv.fxp');
      final bytes = await file.readAsBytes();
      final entry = sampleEntry(file.path.split('/').last);
      PluginMarketStore.downloadBytesForTest = (_) async => bytes;
      final store = PluginMarketStore.instance;
      final outcome = await store.install(entry);
      expect(outcome.ok, isTrue, reason: outcome.message);
      final registry = SourceRegistry.instance;
      await registry.load();
      final jarSites = registry.custom
          .where((e) => e.kind == SourceKind.jarImport)
          .toList();
      expect(jarSites, isNotEmpty);
      expect(
        jarSites.first.extra['configId'],
        startsWith('fxp_com_fanren_plugin_jar_'),
      );
      // jar 载荷真落盘（运行时吃本地路径）。
      expect(await File(jarSites.first.address).exists(), isTrue);

      final un = await store.uninstall(entry);
      expect(un.ok, isTrue, reason: un.message);
      await registry.load();
      expect(
        registry.custom.where((e) => e.kind == SourceKind.jarImport),
        isEmpty,
      );
    });

    test('直播真包：点装落订阅、卸载摘除', () async {
      final file =
          File('test/fixtures/samples/com_fanren_plugin_live_zipai.fxp');
      final bytes = await file.readAsBytes();
      final entry = sampleEntry(file.path.split('/').last);
      PluginMarketStore.downloadBytesForTest = (_) async => bytes;
      final store = PluginMarketStore.instance;
      final liveStore = LiveSubscriptionStore.instance;
      await liveStore.load();
      final before = liveStore.items.length;
      final outcome = await store.install(entry);
      expect(outcome.ok, isTrue, reason: outcome.message);
      await liveStore.load();
      expect(liveStore.items.length, before + 1);
      final un = await store.uninstall(entry);
      expect(un.ok, isTrue, reason: un.message);
      await liveStore.load();
      expect(liveStore.items.length, before);
    });
  });

  group('idj FXPK 点装', () {
    test('随包 JS 载荷进 idj 仓库', () async {
      IdjPluginStore.probeHandler =
          ({required pluginId, required script, required manifest}) async {};
      const script =
          'export default { home(){}, category(){}, search(){}, '
          'detail(){}, play(){} };';
      final bundle = jsonEncode({
        'manifest': {
          'schema': 1,
          'id': 'com.idj.ext.demo',
          'name': '演示插件',
          'version': '1.0.0',
          'entry': 'main.js',
          'type': 'video',
          'adult': false,
          'capabilities': ['home', 'category', 'search', 'detail', 'play'],
          'permissions': {
            'http': ['example.com'],
            'media': ['example.com'],
            'cloudflare': false,
            'storage': false,
            'login': false,
          },
        },
        'files': {'main.js': script},
      });
      final bytes = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.idj.testdemo',
        name: '演示 JS 包',
        version: '1.0.0',
        payloads: [
          (type: 'idj', name: 'demo.idjplugin', bytes: utf8.encode(bundle)),
        ],
      );
      final entry = entryOf(
        pluginId: 'com.fanren.plugin.idj.testdemo',
        bytes: bytes,
        name: '演示 JS 包',
        category: 'idj',
      );
      PluginMarketStore.downloadBytesForTest = (_) async => bytes;
      final outcome = await PluginMarketStore.instance.install(entry);
      expect(outcome.ok, isTrue, reason: outcome.message);
      final installed =
          await SourceRegistry.instance.idjStore.listInstalled();
      expect(
          installed.map((p) => p.entry.pluginId), contains('com.idj.ext.demo'));
    });
  });

  group('ffi 核心真装路（R-6，与变身 S2 Moyi 适配同路）', () {
    test('夹具 Moyi 芯点装入账：日记 interface=moyi', () async {
      final managerSupport =
          await Directory.systemTemp.createTemp('redfix_core_');
      addTearDown(() async {
        CoreLibraryManager.setInstanceForTest(null);
        if (await managerSupport.exists()) {
          await managerSupport.delete(recursive: true);
        }
      });
      CoreLibraryManager.setInstanceForTest(
        CoreLibraryManager(
          supportDirectory: () async => managerSupport,
          targetOverride: CoreLibraryTarget.linuxX64,
        ),
      );
      PluginMarketStore.coreAbiForTest = 'x86_64';
      PluginMarketStore.coreShellVersionForTest = AppVersion(2026, 12, 19);
      final fixture =
          await File('test/transform/fixtures/libmoyi_fixture.so')
              .readAsBytes();
      PluginMarketStore.coreDownloadBytesForTest = (_) async => fixture;
      final entry = MarketCoreEntry.fromJson({
        'pluginId': 'com.huoyi.core.moyi',
        'name': '火蚁芯（夹具）',
        'version': '1.0.0',
        'coreVersion': '1.0.0',
        'abi': 'x86_64',
        'url': 'cores/libmoyi_core.so',
        'sha256': sha256.convert(fixture).toString(),
        'protocol': 'ffi',
      })!;
      final outcome = await PluginMarketStore.instance.installCore(entry);
      expect(outcome.ok, isTrue, reason: outcome.message);
      final journalFile =
          File('${managerSupport.path}/backend/core_library.json');
      final journal =
          jsonDecode(await journalFile.readAsString()) as Map<String, dynamic>;
      expect(journal['interface'], 'moyi');
      expect(
        (await PluginMarketStore.instance
            .installedCoreVersions())['com.huoyi.core.moyi'],
        '1.0.0',
      );
    });
  });

  group('跳过账（全列口径数据面）', () {
    test('cores 严校验没过的与未知协议种都进账带中文原因', () async {
      final index = {
        'name': '测试市场',
        'plugins': [
          {'name': '缺 id 的插件行'},
        ],
        'cores': [
          {
            'pluginId': 'com.example.core.noname',
            'version': '1.0.0',
            'coreVersion': '1.0.0',
            'abi': 'arm64-v8a',
            'url': 'cores/x.so',
            'sha256': 'a' * 64,
            'fingerprint': 107169241,
            'protocol': 'frb',
          },
          {
            'pluginId': 'com.example.core.weird',
            'name': '怪协议芯',
            'version': '1.0.0',
            'coreVersion': '1.0.0',
            'abi': 'arm64-v8a',
            'url': 'cores/y.so',
            'sha256': 'b' * 64,
            'fingerprint': 107169241,
            'protocol': 'weird',
          },
        ],
      };
      SharedPreferences.setMockInitialValues({
        'fxp_market_cache_v1': jsonEncode(index),
      });
      final store = PluginMarketStore.instance;
      await store.load();
      expect(store.coreEntries, isEmpty);
      final skippedCores =
          store.skippedEntries.where((e) => e.kind == 'cores').toList();
      expect(skippedCores.length, 2);
      expect(
        skippedCores.map((e) => e.id),
        containsAll(
            ['com.example.core.noname', 'com.example.core.weird']),
      );
      expect(skippedCores.every((e) => e.reason.isNotEmpty), isTrue);
      expect(
        store.skippedEntries.where((e) => e.kind == 'plugins').length,
        1,
      );
    });
  });
}
