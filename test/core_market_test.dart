import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/app_update.dart';
import 'package:fqapp/services/core_library_binary.dart';
import 'package:fqapp/services/core_library_manager.dart';
import 'package:fqapp/services/fxp/market_core.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';
import 'package:fqapp/src/rust/core_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 核心上市场（C 件）单测：
/// - cores 条目严校验（核心名称必填、缺名判无效、不许顶替）；
/// - 索引 cores 段与 plugins 段分开计数，插件兼容点绿点数不被
///   cores 污染；
/// - 点装全链：元数据预检（指纹/ABI/壳版本，下载前拦）→ 下载 →
///   sha256 验校验 → B 共用预检 checkCoreContract → B 同链导入
///   importDownloadedCore（日记同源落核心名称）。
const _shellHash = 107169241;
const _upstreamHash = -284957787;
const _unknownHash = 424242;

Map<String, dynamic> coreRow({
  String id = 'com.hongmeng.yingshi.core.fqapi',
  String? name = '鸿蒙影视',
  String coreVersion = '0.1.0',
  String abi = 'x86_64',
  Object? fingerprint = _shellHash,
  String sha256 = 'aabbcc',
  String shellCompat = '',
  bool dropFingerprint = false,
}) {
  final row = <String, dynamic>{
    'pluginId': id,
    'coreVersion': coreVersion,
    'abi': abi,
    'url': 'cores/fqapi_core-test.so',
    'sha256': sha256,
    'shellCompat': shellCompat,
    'size': 123,
    'updatedAt': '2026-12-03',
  };
  if (name != null) row['name'] = name;
  if (!dropFingerprint) row['fingerprint'] = fingerprint;
  return row;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MarketCoreEntry 严校验', () {
    test('合格条目解析全字段', () {
      final entry = MarketCoreEntry.fromJson(coreRow())!;
      expect(entry.name, '鸿蒙影视');
      expect(entry.coreVersion, '0.1.0');
      expect(entry.abi, 'x86_64');
      expect(entry.fingerprint, _shellHash);
      expect(entry.interfaceKind, CoreInterfaceKind.bundled);
      expect(entry.attributionLabel, '自研（主）');
    });

    test('缺核心名称判无效（不许拿 pluginId/文件名顶替）', () {
      expect(MarketCoreEntry.fromJson(coreRow(name: null)), isNull);
      expect(MarketCoreEntry.fromJson(coreRow(name: '')), isNull);
      expect(MarketCoreEntry.fromJson(coreRow(name: '   ')), isNull);
    });

    test('缺 coreVersion / abi / fingerprint / sha256 任一判无效', () {
      final noVersion = coreRow()..remove('coreVersion');
      final noAbi = coreRow()..remove('abi');
      final noSha = coreRow()..remove('sha256');
      expect(MarketCoreEntry.fromJson(noVersion), isNull);
      expect(MarketCoreEntry.fromJson(noAbi), isNull);
      expect(MarketCoreEntry.fromJson(coreRow(dropFingerprint: true)), isNull);
      expect(MarketCoreEntry.fromJson(noSha), isNull);
    });

    test('指纹以 num 形态给（JSON 数字）也能解析；未登记指纹归属为空', () {
      final entry = MarketCoreEntry.fromJson(
        coreRow(fingerprint: _unknownHash.toDouble()),
      )!;
      expect(entry.fingerprint, _unknownHash);
      expect(entry.interfaceKind, isNull);
      expect(entry.attributionLabel, '接口未登记');
    });

    test('上游指纹归属为上游（兼容）', () {
      final entry = MarketCoreEntry.fromJson(
        coreRow(fingerprint: _upstreamHash),
      )!;
      expect(entry.interfaceKind, CoreInterfaceKind.upstream);
      expect(entry.attributionLabel, '上游（兼容）');
    });
  });

  group('coreShellCompatAllows', () {
    final shell = AppVersion(2026, 12, 19);

    test('空串不限', () {
      expect(coreShellCompatAllows('', shell), isTrue);
    });

    test('>= / < 组合与 == 口径', () {
      expect(coreShellCompatAllows('>=2026.12.19', shell), isTrue);
      expect(coreShellCompatAllows('>=2026.12.20', shell), isFalse);
      expect(coreShellCompatAllows('>=2026.12.0,<2027.1.0', shell), isTrue);
      expect(coreShellCompatAllows('2026.12.19', shell), isTrue);
      expect(coreShellCompatAllows('2026.12.18', shell), isFalse);
    });

    test('写了读不懂的范围按不放行', () {
      expect(coreShellCompatAllows('>=latest', shell), isFalse);
    });
  });

  group('索引 cores 段解析（与插件分开计数）', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PluginMarketStore.resetTestHooks();
    });

    test('cores 段解析进独立列表，插件 200 条与绿点 72 不被污染', () async {
      final fixture = jsonDecode(
        File('test/fixtures/market_index.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      fixture['cores'] = <Map<String, dynamic>>[
        coreRow(),
        coreRow(
          id: 'com.hongmeng.yingshi.core.upstream',
          name: '鸿蒙影视',
          fingerprint: _upstreamHash,
        ),
        coreRow(id: 'com.hongmeng.yingshi.core.noname', name: null),
        coreRow(id: 'com.hongmeng.yingshi.core.nofp', dropFingerprint: true),
      ];
      SharedPreferences.setMockInitialValues({
        'fxp_market_cache_v1': jsonEncode(fixture),
      });
      final store = PluginMarketStore.instance;
      final entries = await store.load();
      expect(entries.length, 200);
      // 无效核心条目（缺名/缺指纹）整条丢弃，只剩 2 条合格的。
      expect(store.coreEntries.length, 2);
      expect(store.coreEntries.map((e) => e.pluginId), [
        'com.hongmeng.yingshi.core.fqapi',
        'com.hongmeng.yingshi.core.upstream',
      ]);
      // 插件兼容点聚合与 market_compat_test 同口径：段二建路后
      // 绿 154、红 46（夹具 200 条口径）；DS Python 运行时专项
      // 再 +1（import 的 python 翻绿）→ 绿 155、红 45。
      final universal = entries.where((e) => e.installable).length;
      expect(universal, 155);
    });
  });

  group('installCore 点装全链（native fixtures）', () {
    final store = PluginMarketStore.instance;
    late Directory fixtureDir;
    late Directory support;
    late Directory stagingRoot;
    var nativeFixturesReady = false;
    late List<int> goodBytes;
    late List<int> upstreamBytes;
    late List<int> unknownBytes;
    var downloadCalls = 0;
    List<int> bytesToServe = const [];

    const pathProviderChannel = MethodChannel(
      'plugins.flutter.io/path_provider',
    );

    setUpAll(() async {
      fixtureDir = await Directory.systemTemp.createTemp('core-market-');
      final source = File('${fixtureDir.path}/fixture.c');
      await source.writeAsString('''
int frb_get_rust_content_hash(void) { return HASH_VALUE; }
void frb_dart_fn_deliver_output(void) {}
void fq_desktop_media_open(void) {}
void fq_desktop_media_free(void) {}
void fq_desktop_media_close(void) {}
''');
      Future<List<int>?> compile(String name, int hash) async {
        final output = '${fixtureDir.path}/$name';
        final result = await Process.run('cc', [
          '-shared',
          '-fPIC',
          '-DHASH_VALUE=$hash',
          '-o',
          output,
          source.path,
        ]);
        if (result.exitCode != 0 || !File(output).existsSync()) return null;
        return File(output).readAsBytes();
      }

      if (Platform.isLinux) {
        final good = await compile('good.so', _shellHash);
        final upstream = await compile('upstream.so', _upstreamHash);
        final unknown = await compile('unknown.so', _unknownHash);
        if (good != null && upstream != null && unknown != null) {
          nativeFixturesReady = true;
          goodBytes = good;
          upstreamBytes = upstream;
          unknownBytes = unknown;
        }
      }
    });

    tearDownAll(() async {
      if (await fixtureDir.exists()) {
        await fixtureDir.delete(recursive: true);
      }
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      PluginMarketStore.resetTestHooks();
      support = await Directory.systemTemp.createTemp('core-market-mgr-');
      stagingRoot = await Directory.systemTemp.createTemp('core-market-dl-');
      downloadCalls = 0;
      bytesToServe = const [];
      CoreLibraryManager.setInstanceForTest(
        CoreLibraryManager(
          supportDirectory: () async => support,
          targetOverride: CoreLibraryTarget.linuxX64,
        ),
      );
      PluginMarketStore.coreAbiForTest = 'x86_64';
      PluginMarketStore.coreShellVersionForTest = AppVersion(2026, 12, 19);
      PluginMarketStore.coreDownloadBytesForTest = (entry) async {
        downloadCalls++;
        return bytesToServe;
      };
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, (call) async {
            if (call.method == 'getApplicationSupportDirectory') {
              return stagingRoot.path;
            }
            return null;
          });
    });

    tearDown(() async {
      CoreLibraryManager.setInstanceForTest(null);
      PluginMarketStore.resetTestHooks();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, null);
      if (await support.exists()) await support.delete(recursive: true);
      if (await stagingRoot.exists()) {
        await stagingRoot.delete(recursive: true);
      }
    });

    MarketCoreEntry entryFor({
      required List<int> bytes,
      int fingerprint = _shellHash,
      String abi = 'x86_64',
      String shellCompat = '',
      String? sha256Override,
      String id = 'com.hongmeng.yingshi.core.fqapi',
    }) {
      return MarketCoreEntry.fromJson(
        coreRow(
          id: id,
          fingerprint: fingerprint,
          abi: abi,
          shellCompat: shellCompat,
          sha256: sha256Override ?? sha256.convert(bytes).toString(),
        ),
      )!;
    }

    Future<Map<String, dynamic>> journal() async {
      final file = File('${support.path}/backend/core_library.json');
      if (!await file.exists()) return const {};
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    }

    test('正常条目走通全链：日记同源落核心名称、市场账记版本', () async {
      if (!nativeFixturesReady) {
        markTestSkipped('cc unavailable or not on Linux');
        return;
      }
      bytesToServe = goodBytes;
      final outcome = await store.installCore(entryFor(bytes: goodBytes));
      expect(outcome.ok, isTrue, reason: outcome.message);
      expect(downloadCalls, 1);
      final saved = await journal();
      expect(saved['importedFile'], isNotNull);
      expect(saved['importedName'], '鸿蒙影视');
      expect(saved['interface'], 'bundled');
      expect(
        CoreLibraryManager.instance.currentState.importedDisplayName,
        '鸿蒙影视',
      );
      expect(
        (await store.installedCoreVersions())[
            'com.hongmeng.yingshi.core.fqapi'],
        '0.1.0',
      );
    });

    test('未登记指纹在下载前拦下（不下载、不落日记）', () async {
      bytesToServe = unknownBytes;
      final outcome = await store.installCore(
        entryFor(bytes: unknownBytes, fingerprint: _unknownHash),
      );
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('不兼容'));
      expect(downloadCalls, 0);
      expect((await journal())['importedFile'], isNull);
    });

    test('ABI 不匹配在下载前拦下', () async {
      bytesToServe = goodBytes;
      final outcome = await store.installCore(
        entryFor(bytes: goodBytes, abi: 'arm64-v8a'),
      );
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('架构与本机不匹配'));
      expect(downloadCalls, 0);
    });

    test('壳版本范围不合在下载前拦下', () async {
      bytesToServe = goodBytes;
      final outcome = await store.installCore(
        entryFor(bytes: goodBytes, shellCompat: '>=2027.1.0'),
      );
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('不适用于当前 App 版本'));
      expect(downloadCalls, 0);
    });

    test('sha256 不符：下载了但拦在导入前，日记不动', () async {
      if (!nativeFixturesReady) {
        markTestSkipped('cc unavailable or not on Linux');
        return;
      }
      bytesToServe = goodBytes;
      final outcome = await store.installCore(
        entryFor(bytes: goodBytes, sha256Override: '0' * 64),
      );
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('校验没通过'));
      expect(downloadCalls, 1);
      expect((await journal())['importedFile'], isNull);
    });

    test('条目自报指纹与芯自报不一致：B 预检对真文件拒收', () async {
      if (!nativeFixturesReady) {
        markTestSkipped('cc unavailable or not on Linux');
        return;
      }
      // 条目自报自研指纹（过元数据预检）、sha256 按真文件登记，
      // 但文件本体是未登记指纹的芯——checkCoreContract 现形。
      bytesToServe = unknownBytes;
      final outcome = await store.installCore(entryFor(bytes: unknownBytes));
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('核心接口与当前 App 不兼容'));
      expect(downloadCalls, 1);
      expect((await journal())['importedFile'], isNull);
    });

    test('上游兼容条目同链走通，日记归属记 upstream', () async {
      if (!nativeFixturesReady) {
        markTestSkipped('cc unavailable or not on Linux');
        return;
      }
      bytesToServe = upstreamBytes;
      final outcome = await store.installCore(
        entryFor(
          bytes: upstreamBytes,
          fingerprint: _upstreamHash,
          id: 'com.hongmeng.yingshi.core.upstream',
        ),
      );
      expect(outcome.ok, isTrue, reason: outcome.message);
      final saved = await journal();
      expect(saved['interface'], 'upstream');
      expect(saved['importedName'], '鸿蒙影视');
    });
  });
}
