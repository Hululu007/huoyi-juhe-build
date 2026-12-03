import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/pages/transform/huoyi_desktop_home.dart';
import 'package:fqapp/services/transform/huoyi_pack.dart';
import 'package:fqapp/services/transform/transform_settings_store.dart';

/// 火蚁桌面首页（S3）：图标来自本壳入口、点按分发、长按编辑、
/// Win7/XP 皮肤切换走变身账、图标顺序落账读回。
void main() {
  late Directory root;
  late TransformSettingsStore store;
  late HuoyiDesktopPrefs prefs;
  late List<HuoyiDesktopEntry> entries;
  late List<HuoyiDesktopEntry> tapped;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('huoyi_desktop_');
    store = TransformSettingsStore(supportDirectory: () async => root);
    await store.switchTo(huoyiPackManifest.settings);
    prefs = HuoyiDesktopPrefs(store: store);
    await prefs.load();
    entries = huoyiDesktopEntries(actressUnlocked: true);
    tapped = [];
  });

  tearDown(() async {
    prefs.dispose();
    await root.delete(recursive: true);
  });

  Widget host({bool neon = false}) {
    return MaterialApp(
      home: Scaffold(
        body: HuoyiDesktopHome(
          entries: entries,
          prefs: prefs,
          currentTabId: 'home',
          packName: '火蚁',
          neon: neon,
          onEntryTap: tapped.add,
        ),
      ),
    );
  }

  test('入口全集与默认顺序：七页签＋四功能，页签带 tabId、功能带 actionId', () {
    expect(entries.map((e) => e.id), kHuoyiDesktopDefaultOrder);
    for (final entry in entries) {
      expect(entry.isTab, entry.tabId != null);
      if (entry.isTab) {
        expect(entry.actionId, isNull);
      } else {
        expect(entry.actionId, isNotNull);
      }
    }
    final search = entries.firstWhere((e) => e.id == 'search');
    expect(search.actionId, 'search');
    // 渐变两两不撞（桌面上一眼分得清）。
    final gradients = entries.map((e) => e.gradient.join()).toSet();
    expect(gradients.length, entries.length);
  });

  test('顺序规整：未知/重复丢弃、缺项按默认补末尾、没存过回默认', () {
    expect(resolveDesktopIconOrder(null, kHuoyiDesktopDefaultOrder),
        kHuoyiDesktopDefaultOrder);
    expect(
      resolveDesktopIconOrder(['settings', 'mine', 'settings', 'nope'],
          kHuoyiDesktopDefaultOrder),
      ['settings', 'mine', ...kHuoyiDesktopDefaultOrder.where(
        (id) => id != 'settings' && id != 'mine',
      )],
    );
  });

  testWidgets('Win7 桌面：墙纸/图标列/任务栏在位，点图标分发入口', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();

    expect(find.byKey(const ValueKey('huoyi-desktop')), findsOneWidget);
    expect(find.byKey(const ValueKey('huoyi-wallpaper-win7')), findsOneWidget);
    expect(find.byKey(const ValueKey('huoyi-taskbar')), findsOneWidget);
    expect(find.byKey(const ValueKey('win7-start-button')), findsOneWidget);
    // 默认顺序第一个图标是「我的」。
    expect(find.byKey(const ValueKey('win7-desktop-icon-mine')), findsOneWidget);
    expect(find.text('我的'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('win7-desktop-icon-drama')));
    expect(tapped.map((e) => e.id), ['drama']);
    expect(tapped.single.tabId, 'drama');
  });

  testWidgets('长按进编辑态：完成钮出现且点图标不分发，点完成退出', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();

    await tester.longPress(find.byKey(const ValueKey('win7-desktop-icon-home')));
    await tester.pump();
    expect(find.byKey(const ValueKey('huoyi-desktop-edit-done')), findsOneWidget);
    expect(find.text('拖动图标换位'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('win7-desktop-icon-drama')));
    expect(tapped, isEmpty);

    await tester.tap(find.byKey(const ValueKey('huoyi-desktop-edit-done')));
    await tester.pump();
    expect(find.byKey(const ValueKey('huoyi-desktop-edit-done')), findsNothing);
  });

  testWidgets('开始菜单：列全入口、皮肤切 XP 落变身账且任务栏换 Luna 形态', (tester) async {
    // 开始菜单 11 个入口＋皮肤行较高，测试面加高免滚动干扰。
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host());
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('win7-start-button')));
    await tester.pump();
    expect(find.byKey(const ValueKey('huoyi-start-menu')), findsOneWidget);
    expect(find.byKey(const ValueKey('huoyi-start-entry-search')), findsOneWidget);
    expect(find.text('火蚁'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('huoyi-skin-xp')));
    // setSkin 先改内存态、落盘后才发通知：让真实文件 IO 跑完再 pump。
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(prefs.skin, HuoyiDesktopSkin.xp);
    expect(find.byKey(const ValueKey('xp-start-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('huoyi-wallpaper-xp')), findsOneWidget);
    expect(find.text('开始'), findsOneWidget);
    // 落账：火蚁账里 desktopSkin=xp，读回仍是 xp。
    expect(await store.read<String>(HuoyiDesktopPrefs.skinKey), 'xp');
    final reread = HuoyiDesktopPrefs(store: store);
    addTearDown(reread.dispose);
    await reread.load();
    expect(reread.skin, HuoyiDesktopSkin.xp);
  });

  testWidgets('开始菜单点入口：分发并收起菜单', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host());
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('win7-start-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('huoyi-start-entry-settings')));
    await tester.pump();
    expect(tapped.map((e) => e.id), ['settings']);
    expect(tapped.single.actionId, 'settings');
    expect(find.byKey(const ValueKey('huoyi-start-menu')), findsNothing);
  });

  testWidgets('编辑态拖动互换：第一个图标拖到第二个上，两者换位并落账', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();
    await tester.longPress(find.byKey(const ValueKey('win7-desktop-icon-mine')));
    await tester.pump();
    expect(find.byKey(const ValueKey('huoyi-desktop-edit-done')), findsOneWidget);

    final from = tester.getCenter(find.byKey(const ValueKey('win7-desktop-icon-mine')));
    final to = tester.getCenter(find.byKey(const ValueKey('win7-desktop-icon-home')));
    final gesture = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(to);
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(prefs.iconOrder.take(2), ['home', 'mine']);
    expect(await store.read<List<dynamic>>(HuoyiDesktopPrefs.iconOrderKey),
        isNotNull);
  });

  testWidgets('霓虹态：桌面照常渲染（光晕层在位、不报错）', (tester) async {
    await tester.pumpWidget(host(neon: true));
    await tester.pump();
    expect(find.byKey(const ValueKey('huoyi-desktop')), findsOneWidget);
    expect(find.byKey(const ValueKey('win7-desktop-icon-mine')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('桌面偏好落账隔离：写在火蚁账、内置 transform 账读不到', () async {
    await prefs.setSkin(HuoyiDesktopSkin.xp);
    await prefs.saveIconOrder(['settings', ...kHuoyiDesktopDefaultOrder.where((id) => id != 'settings')]);
    final huoyi = await store.snapshotOf('huoyi');
    expect(huoyi[HuoyiDesktopPrefs.skinKey], 'xp');
    expect((huoyi[HuoyiDesktopPrefs.iconOrderKey] as List).first, 'settings');
    final builtin = await store.snapshotOf('builtin');
    expect(builtin.containsKey(HuoyiDesktopPrefs.skinKey), isFalse);
    expect(builtin.containsKey(HuoyiDesktopPrefs.iconOrderKey), isFalse);
  });
}
