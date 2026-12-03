import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';
import 'package:fqapp/services/live_subscriptions.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// DS 条目市场分发全链（DS-1/2/3）：下载（注入）→ md5 校验 →
/// 分发落地 → 台账 → 卸载，平台通道用 mock 承接，断言真实落盘/
/// 订阅/调起记录，不测系统安装器本身（归安卓侧）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final store = PluginMarketStore.instance;
  late Directory supportDir;
  late Directory publicRoot;
  String? installedApkPath;
  var installApkCalls = 0;
  var requestAccessCalls = 0;
  Object? installApkError;

  const appUpdateChannel = MethodChannel('fqapp/appupdate');
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  MarketPluginEntry dsEntry({
    required String id,
    required String type,
    required List<int> bytes,
    String category = 'app',
    int? sizeOverride,
  }) {
    return MarketPluginEntry(
      pluginId: id,
      name: '测试条目-$id',
      version: '1.0.0',
      url: 'packages/$id.bin',
      format: '',
      sha256: '',
      size: sizeOverride ?? bytes.length,
      stations: 0,
      category: category,
      updatedAt: '',
      entryType: type,
      md5: md5.convert(bytes).toString(),
      platforms: const ['android'],
      pkg: 'dev.test.$id',
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('ds_support_');
    publicRoot = await Directory.systemTemp.createTemp('ds_public_');
    installedApkPath = null;
    installApkCalls = 0;
    requestAccessCalls = 0;
    installApkError = null;
    LiveSubscriptionStore.instance.resetForTest();

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathProviderChannel, (call) async {
      if (call.method == 'getApplicationSupportDirectory') {
        return supportDir.path;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(appUpdateChannel, (call) async {
      switch (call.method) {
        case 'apkInfo':
          return <String, dynamic>{
            'packageName': 'dev.aigw.app',
            'versionName': '2.2.0',
            'versionCode': 121,
          };
        case 'installApk':
          installApkCalls++;
          installedApkPath = (call.arguments as Map)['path'] as String;
          final error = installApkError;
          if (error != null) throw error;
          return null;
        default:
          return null;
      }
    });

    PluginMarketStore.downloadBytesForTest = null;
    PluginMarketStore.dsPublicRootForTest = () async => publicRoot.path;
    PluginMarketStore.dsAllFilesAccessForTest = () async => true;
    PluginMarketStore.dsRequestAccessForTest = () async {
      requestAccessCalls++;
      return true;
    };
    PluginMarketStore.appUpdateBridgeForTest = null;
  });

  tearDown(() async {
    PluginMarketStore.resetTestHooks();
    LiveSubscriptionStore.instance.resetForTest();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathProviderChannel, null);
    messenger.setMockMethodCallHandler(appUpdateChannel, null);
    if (await supportDir.exists()) await supportDir.delete(recursive: true);
    if (await publicRoot.exists()) await publicRoot.delete(recursive: true);
  });

  group('DS-1 真 APK 分发', () {
    final apkBytes = utf8.encode('PK\x03\x04-fake-apk-payload');

    test('下载→md5→落盘→调起安装器→台账，卸载只删记录', () async {
      final entry = dsEntry(id: 'aigw', type: 'apk', bytes: apkBytes);
      PluginMarketStore.downloadBytesForTest = (_) async => apkBytes;

      final outcome = await store.install(entry);
      expect(outcome.ok, isTrue);
      expect(outcome.message, contains('已调起系统安装'));
      expect(installApkCalls, 1);
      expect(installedApkPath, isNotNull);
      final landed = File(installedApkPath!);
      expect(await landed.exists(), isTrue);
      expect(await landed.readAsBytes(), apkBytes);
      // 台账：installedVersions 合并 DS 台账，界面认已装。
      expect((await store.installedVersions())['aigw'], '1.0.0');

      final un = await store.uninstall(entry);
      expect(un.ok, isTrue);
      expect(un.message, contains('安装记录'));
      expect(await store.installedVersions(), isNot(contains('aigw')));
    });

    test('md5 不符拒装，安装器零调起', () async {
      final entry = dsEntry(id: 'aigw', type: 'apk', bytes: apkBytes);
      final tampered = utf8.encode('PK\x03\x04-tampered');
      PluginMarketStore.downloadBytesForTest = (_) async => tampered;

      final outcome = await store.install(entry);
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('MD5'));
      expect(installApkCalls, 0);
      expect(await store.installedVersions(), isNot(contains('aigw')));
    });

    test('没开未知来源权限：桥文案原样转达，不登记台账', () async {
      final entry = dsEntry(id: 'aigw', type: 'apk', bytes: apkBytes);
      PluginMarketStore.downloadBytesForTest = (_) async => apkBytes;
      installApkError = PlatformException(
        code: 'install_permission',
        message: '请先允许本应用安装未知应用，然后回来重新点安装',
      );

      final outcome = await store.install(entry);
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('安装未知应用'));
      expect(await store.installedVersions(), isNot(contains('aigw')));
    });
  });

  group('DS-2 直播配置分发', () {
    // iptv-ccsh-1.1.0.json 真包原文。
    const liveJson =
        '{"lives": [{"name": "IPTV-CCSH 全量", "url": "https://gh-proxy.com/https://raw.githubusercontent.com/CCSH/IPTV/refs/heads/main/live.m3u", "ua": "", "epg": "https://gh-proxy.com/https://github.com/CCSH/IPTV/raw/refs/heads/main/e.xml.gz"}, {"name": "IPTV-CCSH 精简", "url": "https://gh-proxy.com/https://raw.githubusercontent.com/CCSH/IPTV/refs/heads/main/live_lite.m3u", "ua": ""}]}';
    final liveBytes = utf8.encode(liveJson);
    const m3u = '#EXTM3U\n'
        '#EXTINF:-1 group-title="央视",CCTV-1\n'
        'https://example.com/cctv1.m3u8\n'
        '#EXTINF:-1 group-title="央视",CCTV-2\n'
        'https://example.com/cctv2.m3u8\n';

    test('解析→逐条落订阅（带快照计数）→台账，卸载删订阅', () async {
      final entry = dsEntry(id: 'iptv-ccsh', type: 'live', bytes: liveBytes);
      PluginMarketStore.downloadBytesForTest = (_) async => liveBytes;
      LiveSubscriptionStore.fetchTextForTest = (_) async => m3u;

      final outcome = await store.install(entry);
      expect(outcome.ok, isTrue);
      expect(outcome.message, contains('2 条直播订阅'));

      final subs = LiveSubscriptionStore.instance.items;
      expect(subs.length, 2);
      expect(subs.map((s) => s.name), containsAll(['IPTV-CCSH 全量', 'IPTV-CCSH 精简']));
      final full = subs.firstWhere((s) => s.name == 'IPTV-CCSH 全量');
      expect(full.isUrl, isTrue);
      expect(full.epg, contains('e.xml.gz'));
      expect(full.channelCount, 2);
      // 消费端可见：订阅能出频道。
      expect(LiveSubscriptionStore.instance.channelsFor(full).length, 2);
      expect((await store.installedVersions())['iptv-ccsh'], '1.0.0');

      final un = await store.uninstall(entry);
      expect(un.ok, isTrue);
      expect(LiveSubscriptionStore.instance.items, isEmpty);
      expect(await store.installedVersions(), isNot(contains('iptv-ccsh')));
    });

    test('内容拉不到：订阅照样建，文案如实说待刷新', () async {
      final entry = dsEntry(id: 'iptv-ccsh', type: 'live', bytes: liveBytes);
      PluginMarketStore.downloadBytesForTest = (_) async => liveBytes;
      LiveSubscriptionStore.fetchTextForTest =
          (_) async => throw StateError('网络不通');

      final outcome = await store.install(entry);
      expect(outcome.ok, isTrue);
      expect(outcome.message, contains('稍后刷新拉取'));
      expect(LiveSubscriptionStore.instance.items.length, 2);
    });
  });

  group('DS-3 游戏资源包分发', () {
    List<int> buildPack() {
      final archive = Archive();
      void add(String name, String content) {
        final data = utf8.encode(content);
        archive.addFile(ArchiveFile(name, data.length, data));
      }

      add('source.json', '{"target":"dsplayer","dirs":["game"]}');
      add('game/nes/动作类/a.nes', 'ROM-A');
      add('game/nes/b.nes', 'ROM-B');
      return ZipEncoder().encode(archive);
    }

    test('解压落 dsplayer/game → 台账，卸载删目录', () async {
      final packBytes = buildPack();
      final entry = dsEntry(id: 'nes-games', type: 'source', bytes: packBytes);
      PluginMarketStore.downloadBytesForTest = (_) async => packBytes;

      final outcome = await store.install(entry);
      expect(outcome.ok, isTrue);
      expect(outcome.message, contains('2 个游戏文件'));
      final rom = File('${publicRoot.path}/dsplayer/game/nes/动作类/a.nes');
      expect(await rom.exists(), isTrue);
      expect(await rom.readAsString(), 'ROM-A');
      expect(
        await File('${publicRoot.path}/dsplayer/source-nes-games.json')
            .exists(),
        isTrue,
      );
      expect((await store.installedVersions())['nes-games'], '1.0.0');

      final un = await store.uninstall(entry);
      expect(un.ok, isTrue);
      expect(await Directory('${publicRoot.path}/dsplayer/game/nes').exists(),
          isFalse);
      expect(
        await File('${publicRoot.path}/dsplayer/source-nes-games.json')
            .exists(),
        isFalse,
      );
    });

    test('没有全部文件访问：先跳设置页，不落盘', () async {
      final packBytes = buildPack();
      final entry = dsEntry(id: 'nes-games', type: 'source', bytes: packBytes);
      PluginMarketStore.downloadBytesForTest = (_) async => packBytes;
      PluginMarketStore.dsAllFilesAccessForTest = () async => false;

      final outcome = await store.install(entry);
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('全部文件访问'));
      expect(requestAccessCalls, 1);
      expect(await Directory('${publicRoot.path}/dsplayer').exists(), isFalse);
    });
  });
}
