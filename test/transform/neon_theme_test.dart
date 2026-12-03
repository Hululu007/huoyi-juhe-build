import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/transform/neon_theme.dart';

/// 霓虹主题组：双亮度成立、组件主题自绘、霓虹色对号。
void main() {
  test('深色霓虹：深紫黑底＋紫主色＋青辅色', () {
    final theme = createNeonTheme(Brightness.dark);
    expect(theme.brightness, Brightness.dark);
    expect(theme.colorScheme.primary, NeonPalette.purple);
    expect(theme.colorScheme.secondary, NeonPalette.cyan);
    expect(theme.colorScheme.tertiary, NeonPalette.pink);
    expect(theme.scaffoldBackgroundColor, NeonPalette.bg);
    expect(theme.colorScheme.onSurface, Colors.white);
    expect(theme.useMaterial3, isTrue);
  });

  test('浅色霓虹：浅紫白底＋深紫主色＋深字，同一套色相降为强调', () {
    final theme = createNeonTheme(Brightness.light);
    expect(theme.brightness, Brightness.light);
    expect(theme.colorScheme.primary, NeonPalette.purpleDeep);
    expect(theme.colorScheme.secondary, NeonPalette.cyanDeep);
    expect(theme.scaffoldBackgroundColor, NeonPalette.bgLight);
    expect(theme.colorScheme.onSurface, NeonPalette.textOnLight);
  });

  test('两亮度组件主题都自绘（顶栏/卡片/弹窗/底表不靠默认色）', () {
    for (final brightness in Brightness.values) {
      final theme = createNeonTheme(brightness);
      expect(theme.appBarTheme.backgroundColor, theme.scaffoldBackgroundColor);
      expect(theme.appBarTheme.surfaceTintColor, Colors.transparent);
      expect(theme.cardTheme.color, theme.colorScheme.surface);
      expect(theme.dialogTheme.backgroundColor, theme.colorScheme.surface);
      expect(
        theme.bottomSheetTheme.backgroundColor,
        theme.colorScheme.surface,
      );
      expect(theme.listTileTheme.titleTextStyle?.color, theme.colorScheme.onSurface);
      expect(theme.snackBarTheme.contentTextStyle?.color, Colors.white);
    }
  });

  test('霓虹描边渐变是紫→青对角', () {
    expect(NeonPalette.edgeGradient.colors, [
      NeonPalette.purple,
      NeonPalette.cyan,
    ]);
    expect(NeonPalette.edgeGradient.begin, Alignment.topLeft);
    expect(NeonPalette.edgeGradient.end, Alignment.bottomRight);
  });
}
