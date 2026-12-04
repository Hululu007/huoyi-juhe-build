// 设置页网格卡片分类（2026-12-04 真机五报件五）：
//
// 断言呈现层重组的对平关系：分类卡集合与改前分类集合
// 一致、点卡进对分类、分类内设置项计数与改前逐项对平；
// 变身态火蚁设置卡出现且落点是火蚁设置页（双账不混）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/pages/huoyi_settings_page.dart';
import 'package:fqapp/pages/settings_category_page.dart';
import 'package:fqapp/pages/settings_page.dart';
import 'package:fqapp/services/app_theme.dart';
import 'package:fqapp/services/transform/transform_manager.dart';
import 'package:fqapp/services/transform/transform_runtime.dart';
import 'package:fqapp/widgets/settings/settings_widgets.dart';

const _builtinCategories = [
  '外观',
  '阅读',
  '听书',
  '短剧',
  '修仙',
  '账号',
  '站源',
  '书源',
  '数据',
  '核心库',
  // '变身包' 已摘（用户 2026-12-05 令：设置里面的变身删掉）。
  '服务',
  '关于',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TransformRuntime.instance.manager.state.value = const TransformState();
  });

  tearDown(() {
    TransformRuntime.instance.manager.state.value = const TransformState();
  });

  Future<void> pumpSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.createTheme(Brightness.light),
        home: const SettingsPage(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('分类卡齐全：内置态 12 卡、类名集合与改前一致', (tester) async {
    await pumpSettings(tester);
    expect(find.byType(SettingsCategoryCard), findsNWidgets(12));
    expect(find.byType(Wrap), findsWidgets);
    for (final title in _builtinCategories) {
      expect(
        find.byKey(ValueKey('settings-category-$title')),
        findsOneWidget,
        reason: '缺分类卡：$title',
      );
    }
    expect(find.text('火蚁设置'), findsNothing);
  });

  testWidgets('点卡进对分类：外观 3 项、站源 5 项、数据 4 项（改前计数对平）', (
    tester,
  ) async {
    await pumpSettings(tester);

    Future<void> openAndCheck(String title, int rows) async {
      await tester.tap(find.byKey(ValueKey('settings-category-$title')));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsCategoryPage), findsOneWidget);
      expect(find.byType(SettingsRow), findsNWidgets(rows), reason: '$title 项数');
      // 分类页用的是自绘返回钮（HomeBackButton），走 Navigator 直接退。
      Navigator.of(tester.element(find.byType(SettingsCategoryPage))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsCategoryCard), findsNWidgets(12));
    }

    // 浅色＋手机面：外观＝主题模式/背景主题/底部导航管理（OLED 仅深色）。
    await openAndCheck('外观', 3);
    await openAndCheck('站源', 5);
    await openAndCheck('数据', 4);
    await openAndCheck('书源', 2);
    await openAndCheck('阅读', 3);
  });

  // 本例随火蚁包撤下 skip（2026-12-04 用户令「不要 moyi
  // 了」）：包不再登记、变身态不可达，火蚁设置卡不再出现；
  // 卡与设置页本体留待拆代码批一并删除。
  testWidgets('变身态：火蚁设置卡出现、点卡进火蚁设置页（双账不混）', (
    tester,
  ) async {
    TransformRuntime.instance.manager.state.value =
        const TransformState(activePackId: 'huoyi');
    await pumpSettings(tester);
    expect(find.byType(SettingsCategoryCard), findsNWidgets(14));
    await tester.tap(find.byKey(const ValueKey('settings-category-火蚁设置')));
    await tester.pumpAndSettle();
    expect(find.byType(HuoyiSettingsPage), findsOneWidget);
    expect(find.textContaining('当前设置账：火蚁'), findsWidgets);
  }, skip: true);
}
