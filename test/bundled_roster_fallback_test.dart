import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/pages/video_page.dart';
import 'package:fqapp/services/cultivation.dart';
import 'package:fqapp/services/drama_sites.dart';
import 'package:fqapp/services/idj_plugin_store.dart';
import 'package:fqapp/services/site_library.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:fqapp/widgets/site_grid_dialog.dart';

/// 1127 对照考古定案三修法（2026-11-29）的回归钉：
/// ①资产直读组表——站点库行缺席时，包内 roster 直读组出的
/// 内置区与装库成功时同账（2026-12-03 影视内置站摘除后，
/// 影视内置区基线为 0，见下）；
/// ②syncSqlSites 撤行护栏——盘上库还在、本程装载失败时保留
/// 存量行；库没了（文件不在）才照旧撤行；
/// ③失败上屏——装载失败原因进影视弹窗内置区空态文案。
///
/// 2026-12-03 用户令摘除内置影视站点：随包名单只剩 255 站
/// （阅读三区 124＋直播 26＋短剧原生 17＋短剧路由 backing 88），
/// 名单内 zone=video 的行全部是短剧站（按 isShortDramaSite
/// 判据路由到短剧区），影视站为 0。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    cultivationAdultTierGateDisabledForTesting = false;
  });

  tearDown(() {
    cultivationAdultTierGateDisabledForTesting = false;
  });

  group('资产直读组表', () {
    test('真 roster 资产解析出 255 站，jar 行资产/类名推导正确', () {
      final text = File(
        'assets/site_library/roster.json',
      ).readAsStringSync();
      final stations = parseBundledRosterStations(text);
      expect(stations.length, 255);
      final tingshu = stations.firstWhere((s) => s.canonId == 'go_tingshu');
      expect(tingshu.siteId, 'jar:zakatv:go_tingshu');
      expect(tingshu.jarAssetId, 'zakatv');
      expect(tingshu.className, 'go_tingshu');
      final seed = stations.firstWhere((s) => s.canonId == 'yaguo');
      expect(seed.siteId, 'seed_yaguo');
      expect(seed.isAdult, isFalse);
      // 影视内置站已摘净：名单里 zone=video 的行必须全部是
      // 短剧站（短剧区 backing），不许有影视站残留。
      for (final s in stations) {
        if (s.zone == 'video') {
          expect(
            isShortDramaSite(s.canonId, s.name),
            isTrue,
            reason: '${s.siteId} 是影视站残留',
          );
        }
      }
    });

    test('直读组表 xp=0 影视内置区 = 0（影视内置站已摘除）', () {
      final text = File(
        'assets/site_library/roster.json',
      ).readAsStringSync();
      final stations = parseBundledRosterStations(text);
      final entries = buildSqlSiteEntries(stations, bundled: true);
      final zoned = videoZoneSiteEntries(entries, 0);
      final builtin = zoned
          .where((e) => e.zone == SiteGridZone.builtin)
          .length;
      expect(builtin, 0);
    });
  });

  group('syncSqlSites 撤行护栏', () {
    final registry = SourceRegistry.instance;

    SiteLibraryStation station() => const SiteLibraryStation(
      siteId: 'seed_plain1',
      canonId: 'plain1',
      name: '普通站',
      kind: 'pyImport',
      zone: 'video',
      contentType: 'video',
      isAdult: false,
      sortOrder: 0,
      fileName: 'plain1.py',
      codeFilePath: '/tmp/plain1.py',
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      registry.debugResetForTest();
      await registry.load();
    });

    tearDown(() {
      registry.debugResetForTest();
    });

    test('装载失败保留存量行，库没了才撤行', () async {
      // 先装成一程：登记表里有 sql 行。
      registry.debugSqlStationsOverride = [station()];
      registry.debugSqlImportedOverride = true;
      registry.debugSqlBundledOverride = true;
      await registry.syncSqlSites();
      expect(
        registry.custom.any((e) => e.id == 'seed_plain1'),
        isTrue,
      );

      // 本程装载失败（盘上库还在）：行必须保留。
      registry.debugSqlImportedOverride = false;
      registry.debugSqlLoadFailedOverride = true;
      await registry.syncSqlSites();
      expect(
        registry.custom.any((e) => e.id == 'seed_plain1'),
        isTrue,
        reason: '一程装载失败不许把存量行撤掉落盘',
      );

      // 库没了（未导入且非装载失败）：照旧撤行回名单态。
      registry.debugSqlLoadFailedOverride = false;
      await registry.syncSqlSites();
      expect(
        registry.custom.any((e) => e.id == 'seed_plain1'),
        isFalse,
      );
    });
  });

  testWidgets('弹窗内置区空态显示装载失败原因', (tester) async {
    final rootDir = Directory.systemTemp.createTempSync('idj_hint_root');
    final supportDir = Directory.systemTemp.createTempSync(
      'idj_hint_support',
    );
    addTearDown(() {
      if (rootDir.existsSync()) rootDir.deleteSync(recursive: true);
      if (supportDir.existsSync()) {
        supportDir.deleteSync(recursive: true);
      }
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = IdjPluginStore(
      preferences: prefs,
      rootDir: rootDir,
      supportDir: supportDir,
      probe: ({required pluginId, required script, required manifest}) async {},
      uriValidator: (_) async {},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SiteGridDialog(
            sites: const [],
            enablePluginZone: true,
            pluginStore: store,
            builtinEmptyHint: '内置站点装载失败：示例中文原因',
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('内置站点装载失败：示例中文原因'), findsOneWidget);
  });
}
