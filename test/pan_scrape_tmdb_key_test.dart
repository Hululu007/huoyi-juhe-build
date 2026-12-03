// TMDB 密钥设置入口（补 S4 登记缺口）：刮削设置页 TMDB 区
// ——入口存在性、未配置说明、掩码与显示切换、已配置只报
// 状态不回显明文、存/改/清往返走 TmdbConfig 账、保存后
// 新读 TmdbConfig.load() 即时可见（刮削链读时取值）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/cloud_drive/pan_scrape_settings.dart';
import 'package:fqapp/cloud_drive/pan_scrape_settings_page.dart';
import 'package:fqapp/tmdb/tmdb_config.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// SnackBar 计时器在测试结束前必须走完，免挂起计时器报错。
Future<void> _flushSnackBar(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 9000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: PanScrapeSettingsPage(initial: PanScrapeDefaults.settings),
      ),
    );
    await _settle(tester);
  }

  group('TMDB 密钥设置入口', () {
    testWidgets('未配置：入口在、状态未配置、说明在、掩码默认开可切换', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await pumpPage(tester);

      final field = find.byKey(const ValueKey('pan-setting-tmdb-key'));
      expect(field, findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('pan-setting-tmdb-status'))).data,
        '未配置',
      );
      // 未配置说明：TMDB 只补元数据、不填走公开源回退。
      expect(find.textContaining('不填也能用'), findsOneWidget);
      expect(find.textContaining('不参与分类判定'), findsOneWidget);
      // 清除按钮未配置时不可点。
      final clearButton = tester.widget<TextButton>(
        find.byKey(const ValueKey('pan-setting-tmdb-clear')),
      );
      expect(clearButton.onPressed, isNull);

      // 默认掩码，点眼睛切换为明文再切回。
      TextField textField() => tester.widget<TextField>(field);
      expect(textField().obscureText, isTrue);
      await tester.tap(find.byKey(const ValueKey('pan-setting-tmdb-toggle')));
      await _settle(tester);
      expect(textField().obscureText, isFalse);
      await tester.tap(find.byKey(const ValueKey('pan-setting-tmdb-toggle')));
      await _settle(tester);
      expect(textField().obscureText, isTrue);
    });

    testWidgets('已配置：只显示已配置状态、输入框不回显明文', (tester) async {
      SharedPreferences.setMockInitialValues({
        TmdbConfig.keyApiKey: 'preset-secret-key',
      });
      await pumpPage(tester);

      expect(
        tester.widget<Text>(find.byKey(const ValueKey('pan-setting-tmdb-status'))).data,
        '已配置',
      );
      // 明文 Key 不得出现在页面任何文本里。
      expect(find.textContaining('preset-secret-key'), findsNothing);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('pan-setting-tmdb-key')),
      );
      expect(field.controller!.text, isEmpty);
      expect(field.decoration!.hintText, contains('覆盖'));
      // 已配置时清除可点。
      final clearButton = tester.widget<TextButton>(
        find.byKey(const ValueKey('pan-setting-tmdb-clear')),
      );
      expect(clearButton.onPressed, isNotNull);
    });

    testWidgets('存/改/清往返：全走 TmdbConfig 账且不伤其它字段', (tester) async {
      SharedPreferences.setMockInitialValues({
        TmdbConfig.keyApiBase: 'https://tmdb.example.com',
      });
      await pumpPage(tester);
      final field = find.byKey(const ValueKey('pan-setting-tmdb-key'));

      // 存。
      await tester.enterText(field, 'key-one');
      await tester.tap(find.byKey(const ValueKey('pan-setting-tmdb-save')));
      await _settle(tester);
      expect(find.textContaining('已保存'), findsOneWidget);
      var loaded = await TmdbConfig.load();
      expect(loaded.apiKey, 'key-one');
      expect(loaded.apiBase, 'https://tmdb.example.com');
      // 保存后输入框清空、状态转已配置。
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('pan-setting-tmdb-status'))).data,
        '已配置',
      );
      await _flushSnackBar(tester);

      // 改（覆盖）。
      await tester.enterText(field, 'key-two');
      await tester.tap(find.byKey(const ValueKey('pan-setting-tmdb-save')));
      await _settle(tester);
      loaded = await TmdbConfig.load();
      expect(loaded.apiKey, 'key-two');
      await _flushSnackBar(tester);

      // 空输入保存不冲掉已有 Key，给中文提示。
      await tester.tap(find.byKey(const ValueKey('pan-setting-tmdb-save')));
      await _settle(tester);
      expect(find.textContaining('请先输入'), findsOneWidget);
      loaded = await TmdbConfig.load();
      expect(loaded.apiKey, 'key-two');
      await _flushSnackBar(tester);

      // 清。
      await tester.tap(find.byKey(const ValueKey('pan-setting-tmdb-clear')));
      await _settle(tester);
      expect(find.textContaining('已清除'), findsOneWidget);
      loaded = await TmdbConfig.load();
      expect(loaded.apiKey, isEmpty);
      expect(loaded.configured, isFalse);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('pan-setting-tmdb-status'))).data,
        '未配置',
      );
      await _flushSnackBar(tester);
    });

    testWidgets('保存后即时可见：刮削链同款新读 load() 立刻拿到新 Key', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await pumpPage(tester);
      // 保存前新读为空（刮削链 TmdbService/自动队列均是
      // 取数时 TmdbConfig.load() 现读，无静态缓存）。
      expect((await TmdbConfig.load()).configured, isFalse);

      await tester.enterText(
        find.byKey(const ValueKey('pan-setting-tmdb-key')),
        'fresh-key',
      );
      await tester.tap(find.byKey(const ValueKey('pan-setting-tmdb-save')));
      await _settle(tester);

      final reread = await TmdbConfig.load();
      expect(reread.apiKey, 'fresh-key');
      expect(reread.configured, isTrue);
      await _flushSnackBar(tester);
    });
  });
}
