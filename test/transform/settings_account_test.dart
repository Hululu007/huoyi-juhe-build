import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/pages/huoyi_settings_page.dart';
import 'package:fqapp/pages/settings_page.dart';
import 'package:fqapp/services/app_theme.dart';
import 'package:fqapp/services/hls_ad_filter.dart';
import 'package:fqapp/services/player_menu_preferences.dart';
import 'package:fqapp/services/transform/huoyi_pack.dart';
import 'package:fqapp/services/transform/settings_account.dart';
import 'package:fqapp/services/transform/transform_manager.dart';
import 'package:fqapp/services/transform/transform_pack.dart';
import 'package:fqapp/services/transform/transform_runtime.dart';
import 'package:fqapp/services/transform/transform_settings_store.dart';
import 'package:fqapp/widgets/player/playlet_danmaku_layer.dart';
import 'package:fqapp/widgets/player/playlet_danmaku_settings.dart';
import 'package:fqapp/widgets/settings/settings_widgets.dart';

/// S5 设置段：当前账层的双账隔离与生效链判定。
///
/// 口径：同一组键、两个物理账本——内置账＝SharedPreferences、
/// 火蚁账＝变身设置账 JSON。切账后被接管的设置项必须读新账的
/// 值（火蚁账首次按出厂默认种账，不从内置账抄），写新账不动
/// 旧账，切回旧账读回旧值。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late TransformSettingsStore store;
  late SettingsAccountHub hub;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('settings_account_');
    store = TransformSettingsStore(supportDirectory: () async => root);
    hub = SettingsAccountHub.instance;
    hub.resetForTest();
    hub.attachLedger(store);
    PlayerMenuPreferences.resetForTest();
    PackPlaybackSettings.resetForTest();
  });

  tearDown(() async {
    hub.resetForTest();
    PlayerMenuPreferences.resetForTest();
    PackPlaybackSettings.resetForTest();
    await root.delete(recursive: true);
  });

  test('双账隔离：长按倍速同键两账各值，切包互不串、恢复回内置值', () async {
    hub.registerReloader(PlayerMenuPreferences.reloadForAccountSwitch);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('player_long_press_boost_rate', 1.5);

    // 内置账：读到内置的 1.5。
    await PlayerMenuPreferences.loadAll();
    expect(PlayerMenuPreferences.boostRate.value, 1.5);

    // 切火蚁账：出厂默认种账（2.0），不是从内置抄的 1.5。
    await store.switchTo(huoyiPackManifest.settings);
    await store.backfillDefaults(huoyiPackManifest.settings.defaults);
    await hub.syncWithSettingsStore(store);
    expect(hub.onLedger, isTrue);
    expect(PlayerMenuPreferences.boostRate.value, 2.0);

    // 在火蚁账里改成 2.5：只动火蚁账，内置账仍是 1.5。
    await PlayerMenuPreferences.setBoostRate(2.5);
    expect(prefs.getDouble('player_long_press_boost_rate'), 1.5);
    final huoyiSnapshot = await store.snapshotOf('huoyi');
    expect(huoyiSnapshot['player_long_press_boost_rate'], 2.5);

    // 恢复内置：读回内置的 1.5。
    await store.switchTo(builtinPackManifest.settings);
    await hub.syncWithSettingsStore(store);
    expect(hub.onLedger, isFalse);
    expect(PlayerMenuPreferences.boostRate.value, 1.5);

    // 再切火蚁：读回火蚁账自己的 2.5（没有被内置覆盖）。
    await store.switchTo(huoyiPackManifest.settings);
    await hub.syncWithSettingsStore(store);
    expect(PlayerMenuPreferences.boostRate.value, 2.5);
  });

  test('双账隔离：去广告开关在火蚁账改值不串内置账', () async {
    hub.registerReloader(AdBlockPreference.reloadForAccountSwitch);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(AdBlockPreference.enabledKey, false);

    expect(await AdBlockPreference.load(), isFalse);

    await store.switchTo(huoyiPackManifest.settings);
    await hub.syncWithSettingsStore(store);
    // 火蚁账没存过 → 出厂默认开（与内置的关不同，证明没串账）。
    expect(AdBlockPreference.enabledListenable.value, isTrue);

    await AdBlockPreference.setEnabled(false);
    expect(prefs.getBool(AdBlockPreference.enabledKey), isFalse);

    await store.switchTo(builtinPackManifest.settings);
    await hub.syncWithSettingsStore(store);
    expect(AdBlockPreference.enabledListenable.value, isFalse);
  });

  test('弹幕设置走当前账：火蚁出厂值种账＋②类两项两账隔离', () async {
    // 内置账先存一份（滚动时长 0＝官方基准、描边 0、海量关）。
    await DanmakuSettings.save(
      const DanmakuSettings(scrollDurationSec: 0, strokeWidth: 0),
    );
    final builtin = await DanmakuSettings.load();
    expect(builtin.scrollDurationSecClamped, 0);
    expect(builtin.massive, isFalse);

    // 切火蚁账：火蚁出厂值（滚动 7 秒、字重 600、描边 1.5、区域 50%）。
    await store.switchTo(huoyiPackManifest.settings);
    await store.backfillDefaults(huoyiPackManifest.settings.defaults);
    await hub.syncWithSettingsStore(store);
    final huoyi = await DanmakuSettings.load();
    expect(huoyi.scrollDurationSecClamped, 7);
    expect(huoyi.fontWeightValueClamped, 600);
    expect(huoyi.strokeWidthClamped, 1.5);
    expect(huoyi.displayAreaPercentClamped, 50);

    // ②类两项在火蚁账打开，切回内置仍是关、再切回仍是开。
    await DanmakuSettings.save(
      huoyi.copyWith(massive: true, randomColor: true),
    );
    await store.switchTo(builtinPackManifest.settings);
    await hub.syncWithSettingsStore(store);
    final builtinAgain = await DanmakuSettings.load();
    expect(builtinAgain.massive, isFalse);
    expect(builtinAgain.randomColor, isFalse);
    expect(builtinAgain.scrollDurationSecClamped, 0);

    await store.switchTo(huoyiPackManifest.settings);
    await hub.syncWithSettingsStore(store);
    final huoyiAgain = await DanmakuSettings.load();
    expect(huoyiAgain.massive, isTrue);
    expect(huoyiAgain.randomColor, isTrue);
  });

  test('②类生效链：海量弹幕抬轨道下限、随机彩色按条目稳定取色', () {
    expect(
      danmakuPortraitTrackCount(const DanmakuSettings(lineCount: 4)),
      4,
    );
    expect(
      danmakuPortraitTrackCount(
        const DanmakuSettings(lineCount: 4, massive: true),
      ),
      8,
    );
    expect(
      danmakuPortraitTrackCount(
        const DanmakuSettings(lineCount: 2, massive: true),
      ),
      8,
    );

    final white = danmakuColorFor('a', randomColor: false, alpha: 255);
    expect(white, const Color(0xFFFFFFFF));
    final first = danmakuColorFor('entry-1', randomColor: true, alpha: 255);
    final again = danmakuColorFor('entry-1', randomColor: true, alpha: 255);
    expect(first, again, reason: '同条同色、跨帧不闪');
    final colors = {
      for (var i = 0; i < 24; i++)
        danmakuColorFor('entry-$i', randomColor: true, alpha: 255),
    };
    expect(colors.length, greaterThan(1), reason: '随机彩色不是恒一色');
    final translucent = danmakuColorFor(
      'entry-1',
      randomColor: true,
      alpha: 128,
    );
    expect(translucent.a, closeTo(128 / 255, 0.01));
  });

  test('②类生效链：预加载门控只在火蚁账关时拦预取', () async {
    hub.registerReloader(PackPlaybackSettings.reloadForAccountSwitch);

    // 内置账：哪怕值被写成关，门控也不介入（内置行为一字不变）。
    await PackPlaybackSettings.setPreloadEnabled(false);
    expect(PackPlaybackSettings.prefetchBlocked, isFalse);

    // 切火蚁账：重读后按火蚁账自己的值（种账默认开）。
    await store.switchTo(huoyiPackManifest.settings);
    await store.backfillDefaults(huoyiPackManifest.settings.defaults);
    await hub.syncWithSettingsStore(store);
    expect(PackPlaybackSettings.preloadEnabled.value, isTrue);
    expect(PackPlaybackSettings.prefetchBlocked, isFalse);

    await PackPlaybackSettings.setPreloadEnabled(false);
    expect(PackPlaybackSettings.prefetchBlocked, isTrue);

    // 恢复内置：门控解除。
    await store.switchTo(builtinPackManifest.settings);
    await hub.syncWithSettingsStore(store);
    expect(PackPlaybackSettings.prefetchBlocked, isFalse);
  });

  test('出厂回填只补缺键、不覆盖用户已改的值', () async {
    await store.switchTo(huoyiPackManifest.settings);
    await store.write('player_long_press_boost_rate', 3.0);
    await store.backfillDefaults(huoyiPackManifest.settings.defaults);
    final snapshot = await store.snapshotOf('huoyi');
    expect(snapshot['player_long_press_boost_rate'], 3.0);
    expect(snapshot['is_fill_screen'], isFalse);
    expect(snapshot['danmaku_config/key_stroke_width'], 1.5);
  });

  testWidgets('设置首页：内置态无火蚁设置分类、变身态出现', (tester) async {
    final manager = TransformRuntime.instance.manager;
    addTearDown(() => manager.state.value = const TransformState());
    manager.state.value = const TransformState();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.createTheme(Brightness.light),
        home: const SettingsPage(),
      ),
    );
    await tester.pumpAndSettle();
    // 件五改版：首页分类入口是网格卡（SettingsCategoryCard），
    // 不再是 SettingsRow 行；分类集合口径不变（内置 12 类，
    // 变身包已于 2026-12-05 按用户令摘除）。
    expect(find.byType(SettingsCategoryCard), findsNWidgets(12));
    expect(find.text('火蚁设置'), findsNothing);

    manager.state.value = const TransformState(activePackId: 'huoyi');
    await tester.pumpAndSettle();
    expect(find.byType(SettingsCategoryCard), findsNWidgets(13));
    expect(find.text('火蚁设置'), findsOneWidget);
  });

  // 火蚁设置页的整页 widget 测试已随火蚁包撤下（2026-12-04
  // 用户令「不要 moyi 了」）：包不再登记，activePack 解析不
  // 到 huoyi、该页在生产中不可达；页面本体与其余火蚁界面
  // 代码留待拆代码批一并删除，本测试先行撤下。
  testWidgets('火蚁设置页：页头标明当前账、②类与网络行在位', (tester) async {
    final manager = TransformRuntime.instance.manager;
    addTearDown(() => manager.state.value = const TransformState());
    manager.state.value = const TransformState(activePackId: 'huoyi');

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.createTheme(Brightness.light),
        home: const HuoyiSettingsPage(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('当前设置账：火蚁'), findsOneWidget);
    expect(find.text('预加载'), findsOneWidget);
    expect(find.text('自动连播'), findsOneWidget);
    // 折外行要滚到才建（ListView 懒构建）：逐个滚出来验在位。
    await tester.scrollUntilVisible(find.text('海量弹幕'), 200);
    expect(find.text('海量弹幕'), findsOneWidget);
    expect(find.text('随机彩色'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('加密 DNS（DoH）'), 200);
    expect(find.text('加密 DNS（DoH）'), findsOneWidget);
  }, skip: true);
}
