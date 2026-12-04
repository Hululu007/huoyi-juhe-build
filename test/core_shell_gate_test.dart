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

/// 市场核心归属门对齐（2026-12-04）：统一 cores 格式的 `shell`
/// 归属字段进本线模型与点装链。
///
/// 背景：两家自家芯 FRB 指纹同为 107169241、桥面同构但芯内路由
/// 集不同——只靠指纹注册表，凡人芯会被误归「自研（主）」，点装
/// 也分不出归属。本批实证口径：
/// - 统一格式样本（test/fixtures/cores_unified.json，与凡人侧
///   xiuxian_hmtomato_market_core_compare_20261204/cores_unified.json
///   逐字节同源）两条都解析得出、都在市场可见；
/// - 归属判定两条分得开：自家条目仍「自研（主）」，凡人条目
///   标「外来芯（凡人）」，不再被指纹归属盖过去；
/// - 点装三道门同凡人口径同序（归属→指纹→版本）：自家条目
///   全链走通；凡人条目在下载前被归属门拒，下载/导入计数为 0，
///   报错含「不兼容」与对方归属名；
/// - protocol=ffi 条目（2026-12-04 段二改口径）：不再整条
///   跳过——本壳有 Moyi 运行时，ffi 解析保留、点装走符号门＋
///   握手种门真装路；未知协议种才进跳过账。
const _shellHash = 107169241;

List<Map<String, dynamic>> unifiedRows() {
  final decoded = jsonDecode(
    File('test/fixtures/cores_unified.json').readAsStringSync(),
  ) as List<dynamic>;
  return decoded.cast<Map<String, dynamic>>();
}

Map<String, dynamic> fanrenRow() =>
    unifiedRows().firstWhere((r) => r['shell'] == 'fanren');

Map<String, dynamic> ownRow() =>
    unifiedRows().firstWhere((r) => r['shell'] == 'hongmeng-yingshi');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('统一格式样本解析与归属判定', () {
    test('两条统一条目都解析得出，历史双键同值并存不碍读', () {
      final fanren = MarketCoreEntry.fromJson(fanrenRow());
      final own = MarketCoreEntry.fromJson(ownRow());
      expect(fanren, isNotNull);
      expect(own, isNotNull);
      expect(fanren!.name, '凡人核心 · 安卓 arm64');
      expect(own!.name, '鸿蒙影视');
      // 两条指纹同值——这正是只靠指纹分不出归属的根。
      expect(fanren.fingerprint, _shellHash);
      expect(own.fingerprint, _shellHash);
      expect(fanren.shell, 'fanren');
      expect(own.shell, 'hongmeng-yingshi');
    });

    test('归属判定两条分得开：自家仍自研（主），凡人标外来芯', () {
      final fanren = MarketCoreEntry.fromJson(fanrenRow())!;
      final own = MarketCoreEntry.fromJson(ownRow())!;
      // 指纹注册表对两条给同一个接口面（同值同构，分不开）；
      expect(fanren.interfaceKind, CoreInterfaceKind.bundled);
      expect(own.interfaceKind, CoreInterfaceKind.bundled);
      // 壳归属靠 shell 字段分开：
      expect(own.isForeignShell, isFalse);
      expect(own.attributionLabel, '自研（主）');
      expect(fanren.isForeignShell, isTrue);
      expect(fanren.attributionLabel, '外来芯（凡人）');
      expect(fanren.attributionLabel, isNot('自研（主）'));
      expect(fanren.shellDisplayName, '凡人');
    });

    test('无 shell 字段的旧形态条目归属口径不变（不挑归属）', () {
      final legacy = MarketCoreEntry.fromJson(<String, dynamic>{
        'pluginId': 'com.hongmeng.yingshi.core.fqapi',
        'name': '鸿蒙影视',
        'coreVersion': '0.1.0',
        'abi': 'arm64-v8a',
        'fingerprint': _shellHash,
        'url': 'cores/fqapi_core-test.so',
        'sha256': 'aabbcc',
      })!;
      expect(legacy.shell, '');
      expect(legacy.isForeignShell, isFalse);
      expect(legacy.attributionLabel, '自研（主）');
    });

    test('未知归属标识也算外来，归属名原样带出', () {
      final row = ownRow();
      row['shell'] = 'some-other-shell';
      final entry = MarketCoreEntry.fromJson(row)!;
      expect(entry.isForeignShell, isTrue);
      expect(entry.attributionLabel, '外来芯（some-other-shell）');
    });

    test('protocol=ffi 条目解析保留（段二真装路），frb 显式声明可解析', () {
      final ffiFull = ownRow()
        ..['protocol'] = 'ffi'
        ..['name'] = '火蚁芯';
      final ffiEntry = MarketCoreEntry.fromJson(ffiFull);
      expect(ffiEntry, isNotNull);
      expect(ffiEntry!.isFfi, isTrue);
      expect(ffiEntry.interfaceKind, CoreInterfaceKind.moyi);
      expect(ffiEntry.attributionLabel, contains('火蚁'));
      // ffi 条目按规范可缺省指纹（记 0）；符号/握手缺省走
      // Moyi 种常量，不靠指纹认芯。
      final ffiNoHash = ownRow()
        ..['protocol'] = 'ffi'
        ..remove('fingerprint')
        ..remove('frbHash');
      final noHash = MarketCoreEntry.fromJson(ffiNoHash);
      expect(noHash, isNotNull);
      expect(noHash!.fingerprint, 0);
      expect(noHash.requiredSymbols, kMoyiCoreRequiredSymbols);
      expect(noHash.handshakeAction, kMoyiCoreHandshakeAction);
      final frb = ownRow()..['protocol'] = 'frb';
      expect(MarketCoreEntry.fromJson(frb), isNotNull);
    });
  });

  group('统一条目在市场索引里两条都可见', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PluginMarketStore.resetTestHooks();
    });

    test('cores 段两条都进 coreEntries，插件段计数不被污染', () async {
      final fixture = jsonDecode(
        File('test/fixtures/market_index.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      fixture['cores'] = unifiedRows();
      SharedPreferences.setMockInitialValues({
        'fxp_market_cache_v1': jsonEncode(fixture),
      });
      final store = PluginMarketStore.instance;
      final entries = await store.load();
      expect(entries.length, 200);
      expect(store.coreEntries.length, 2);
      expect(store.coreEntries.map((e) => e.pluginId), [
        'fqapi-core-android-arm64',
        'com.hongmeng.yingshi.core.fqapi',
      ]);
      // 可见且名牌照常，归属各表一面。
      final byId = {for (final e in store.coreEntries) e.pluginId: e};
      expect(
        byId['fqapi-core-android-arm64']!.attributionLabel,
        '外来芯（凡人）',
      );
      expect(
        byId['com.hongmeng.yingshi.core.fqapi']!.attributionLabel,
        '自研（主）',
      );
    });
  });

  group('installCore 归属门（native fixtures）', () {
    final store = PluginMarketStore.instance;
    late Directory fixtureDir;
    late Directory support;
    late Directory stagingRoot;
    var nativeFixturesReady = false;
    late List<int> goodBytes;
    var downloadCalls = 0;
    List<int> bytesToServe = const [];

    const pathProviderChannel = MethodChannel(
      'plugins.flutter.io/path_provider',
    );

    setUpAll(() async {
      fixtureDir = await Directory.systemTemp.createTemp('core-gate-');
      final source = File('${fixtureDir.path}/fixture.c');
      await source.writeAsString('''
int frb_get_rust_content_hash(void) { return HASH_VALUE; }
void frb_dart_fn_deliver_output(void) {}
void fq_desktop_media_open(void) {}
void fq_desktop_media_free(void) {}
void fq_desktop_media_close(void) {}
''');
      if (Platform.isLinux) {
        final output = '${fixtureDir.path}/good.so';
        final result = await Process.run('cc', [
          '-shared',
          '-fPIC',
          '-DHASH_VALUE=$_shellHash',
          '-o',
          output,
          source.path,
        ]);
        if (result.exitCode == 0 && File(output).existsSync()) {
          nativeFixturesReady = true;
          goodBytes = await File(output).readAsBytes();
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
      support = await Directory.systemTemp.createTemp('core-gate-mgr-');
      stagingRoot = await Directory.systemTemp.createTemp('core-gate-dl-');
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

    /// 统一格式条目落到本机测试形态：只换 ABI 与 sha256（对齐
    /// 夹具芯与本机目标），归属/名称/版本门等登记字段原样保留。
    MarketCoreEntry entryFor(Map<String, dynamic> row) {
      final copy = Map<String, dynamic>.from(row)
        ..['abi'] = 'x86_64'
        ..['sha256'] = sha256.convert(goodBytes).toString();
      return MarketCoreEntry.fromJson(copy)!;
    }

    Future<Map<String, dynamic>> journal() async {
      final file = File('${support.path}/backend/core_library.json');
      if (!await file.exists()) return const {};
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    }

    test('自家统一条目点装全链走通：日记归属 bundled、落核心名', () async {
      if (!nativeFixturesReady) {
        markTestSkipped('cc unavailable or not on Linux');
        return;
      }
      bytesToServe = goodBytes;
      final outcome = await store.installCore(entryFor(ownRow()));
      expect(outcome.ok, isTrue, reason: outcome.message);
      expect(downloadCalls, 1);
      final saved = await journal();
      expect(saved['importedFile'], isNotNull);
      expect(saved['importedName'], '鸿蒙影视');
      // 既有自研芯的历史账口径不被归属判定改动：interface 仍 bundled。
      expect(saved['interface'], 'bundled');
      expect(
        (await store.installedCoreVersions())[
            'com.hongmeng.yingshi.core.fqapi'],
        '0.1.0',
      );
    });

    test('凡人条目被归属门在下载前拒：零下载零导入、报错含不兼容与凡人', () async {
      bytesToServe = goodBytes;
      final outcome = await store.installCore(entryFor(fanrenRow()));
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('不兼容'));
      expect(outcome.message, contains('凡人'));
      expect(downloadCalls, 0);
      // 零导入：核心日记根本没落任何东西。
      expect((await journal())['importedFile'], isNull);
      expect(await File('${support.path}/backend/core_library.json')
          .exists(), isFalse);
    });

    test('归属门先于指纹门与版本门：三门同败也先报归属', () async {
      // 凡人条目同时把指纹改成未登记值、壳版本要求改到未来——
      // 若顺序错了会先撞指纹门/版本门；归属门在最前，报错仍是归属。
      final row = Map<String, dynamic>.from(fanrenRow())
        ..['fingerprint'] = 424242
        ..['frbHash'] = 424242
        ..['shellCompat'] = '>=2027.1.0';
      final outcome = await store.installCore(entryFor(row));
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('凡人'));
      expect(downloadCalls, 0);
    });

    test('直接构造的 ffi 条目走真装路：假芯被种门拒（有下载、零导入）', () async {
      final fakeBytes = utf8.encode('this is not a moyi core');
      final entry = MarketCoreEntry(
        pluginId: 'com.huoyi.core.moyi',
        name: '火蚁',
        coreVersion: '1.0.0',
        abi: 'x86_64',
        fingerprint: 0,
        url: 'cores/libmoyi_core.so',
        sha256: sha256.convert(fakeBytes).toString(),
        protocol: 'ffi',
      );
      bytesToServe = fakeBytes;
      final outcome = await store.installCore(entry);
      expect(outcome.ok, isFalse);
      // 与旧口径（形态门零下载直拒）的分界：ffi 路真的下载、
      // 真的验到种门才拒——不是解析层/形态层静默跳过。
      expect(downloadCalls, 1);
      expect((await journal())['importedFile'], isNull);
    });

    test('ffi 条目 ABI 不符在下载前被拦（与 FRB 同口径）', () async {
      const entry = MarketCoreEntry(
        pluginId: 'com.huoyi.core.moyi',
        name: '火蚁',
        coreVersion: '1.0.0',
        abi: 'arm64-v8a',
        fingerprint: 0,
        url: 'cores/libmoyi_core.so',
        sha256: 'aabbcc',
        protocol: 'ffi',
      );
      final outcome = await store.installCore(entry);
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('架构'));
      expect(downloadCalls, 0);
    });
  });
}
