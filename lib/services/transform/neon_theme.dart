import 'package:flutter/material.dart';

/// 霓虹主题组（变身包主题键 `huoyi_neon` 的实现，S3 界面段）。
///
/// 形态参照火蚁 tree_104 的 lib/neon 视觉系统（深紫黑底＋紫/粉/青
/// 霓虹色＋发光描边＋多光源氛围底），配色与组件全部在本壳自写，
/// 不搬火蚁代码。本文件只提供配色与 ThemeData 工厂，不持业务状态：
/// 宿主在变身包激活且包主题键为 huoyi_neon 时用 [createNeonTheme]
/// 替换现行主题；恢复内置即切回 AppTheme，两边互不污染。
///
/// 双亮度都成立（本线规矩：新面在浅/深两套外观下都要自绘成立）：
/// 深色是霓虹本色（深紫黑底＋亮霓虹）；浅色走浅紫白底＋深紫字，
/// 霓虹色降为强调色（主色紫、辅色青、点缀粉），描边与发光减弱
/// 但不成灰。墨水屏不走本工厂（宿主仍优先 AppTheme 的墨水屏主题）。
abstract final class NeonPalette {
  // 底与面（深色）。
  static const Color bg = Color(0xFF120B20);
  static const Color bgDeep = Color(0xFF0B0617);
  static const Color surface = Color(0xFF191029);
  static const Color surfaceHigh = Color(0xFF22143A);
  static const Color surfaceGlass = Color(0xFF1B1030);

  // 底与面（浅色）。
  static const Color bgLight = Color(0xFFF3EFFF);
  static const Color bgLightDeep = Color(0xFFE7DEFF);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color surfaceHighLight = Color(0xFFEFE8FF);

  // 霓虹主色（两亮度共用色相，浅色下主色取深一档保证对比）。
  static const Color purple = Color(0xFFB14BFF);
  static const Color purpleDeep = Color(0xFF7B2BD6);
  static const Color violet = Color(0xFF7B4BFF);
  static const Color pink = Color(0xFFFF4FA3);
  static const Color pinkDeep = Color(0xFFD6247A);
  static const Color cyan = Color(0xFF33E1FF);
  static const Color cyanDeep = Color(0xFF0E7FA8);
  static const Color blue = Color(0xFF5B8CFF);

  // 文字。
  static const Color textOnDark = Color(0xFFFFFFFF);
  static const Color textDimOnDark = Color(0xFFB4A5CE);
  static const Color textFaintOnDark = Color(0xFF7E6E9C);
  static const Color textOnLight = Color(0xFF221244);
  static const Color textDimOnLight = Color(0xFF5B4A86);

  // 描边。
  static const Color lineOnDark = Color(0xFF3A2560);
  static const Color lineOnLight = Color(0xFFD5C8F5);

  /// 紫→青对角渐变（霓虹描边的招牌渐变）。
  static const LinearGradient edgeGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [purple, cyan],
  );

  /// 粉→紫横向渐变（热区/主按钮）。
  static const LinearGradient hotGradient = LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [Color(0xFFFF5FC8), Color(0xFF8A5BFF)],
  );

  /// 整页纵向渐变（深色画布：顶蓝紫→中深紫→底冷紫黑）。
  static const LinearGradient pageGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0, 0.45, 1],
    colors: [Color(0xFF1B0F32), Color(0xFF100A1E), Color(0xFF141622)],
  );

  /// 霓虹发光影：给定颜色的半透明扩散影。
  static BoxShadow bloom(Color color, {double blur = 22, double alpha = 0.45}) =>
      BoxShadow(color: color.withValues(alpha: alpha), blurRadius: blur);
}

/// 按亮度造霓虹 ThemeData：组件主题（顶栏/卡片/弹窗/底表/列表/
/// 提示条）逐项自绘，不靠容器默认色（本线规矩）。
ThemeData createNeonTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final canvas = isDark ? NeonPalette.bg : NeonPalette.bgLight;
  final canvasDeep = isDark ? NeonPalette.bgDeep : NeonPalette.bgLightDeep;
  final surface = isDark ? NeonPalette.surface : NeonPalette.surfaceLight;
  final surfaceLow = isDark ? NeonPalette.bgDeep : NeonPalette.bgLight;
  final surfaceContainer = isDark
      ? NeonPalette.surfaceGlass
      : NeonPalette.surfaceHighLight;
  final surfaceHigh = isDark
      ? NeonPalette.surfaceHigh
      : NeonPalette.surfaceHighLight;
  final ink = isDark ? NeonPalette.textOnDark : NeonPalette.textOnLight;
  final muted = isDark ? NeonPalette.textDimOnDark : NeonPalette.textDimOnLight;
  final line = isDark ? NeonPalette.lineOnDark : NeonPalette.lineOnLight;
  final primary = isDark ? NeonPalette.purple : NeonPalette.purpleDeep;
  final secondary = isDark ? NeonPalette.cyan : NeonPalette.cyanDeep;
  final tertiary = isDark ? NeonPalette.pink : NeonPalette.pinkDeep;

  final scheme = ColorScheme(
    brightness: brightness,
    primary: primary,
    onPrimary: Colors.white,
    primaryContainer: isDark
        ? const Color(0xFF2A1650)
        : const Color(0xFFE4D4FF),
    onPrimaryContainer: isDark
        ? const Color(0xFFE3C8FF)
        : const Color(0xFF2A0A54),
    secondary: secondary,
    onSecondary: isDark ? const Color(0xFF04222B) : Colors.white,
    secondaryContainer: isDark
        ? const Color(0xFF0C2E3D)
        : const Color(0xFFCFF3FB),
    onSecondaryContainer: isDark
        ? const Color(0xFFBDEFFF)
        : const Color(0xFF06384A),
    tertiary: tertiary,
    onTertiary: Colors.white,
    surface: surface,
    onSurface: ink,
    surfaceContainerLowest: canvasDeep,
    surfaceContainerLow: surfaceLow,
    surfaceContainer: surfaceContainer,
    surfaceContainerHigh: surfaceHigh,
    surfaceContainerHighest: surfaceHigh,
    onSurfaceVariant: muted,
    outline: line,
    outlineVariant: line,
    error: isDark ? const Color(0xFFFFB4C8) : const Color(0xFFBA1A4A),
    onError: isDark ? const Color(0xFF5C0A24) : Colors.white,
    errorContainer: isDark
        ? const Color(0xFF5C1030)
        : const Color(0xFFFFD9E6),
    onErrorContainer: isDark
        ? const Color(0xFFFFD9E6)
        : const Color(0xFF41001A),
  );

  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    brightness: brightness,
    scaffoldBackgroundColor: canvas,
    canvasColor: canvas,
    appBarTheme: AppBarTheme(
      backgroundColor: canvas,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: ink,
        letterSpacing: -0.2,
      ),
      iconTheme: IconThemeData(size: 22, color: ink),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: line, width: 0.6),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: line, width: 0.6),
      ),
      titleTextStyle: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: ink,
      ),
      contentTextStyle: TextStyle(fontSize: 14, color: muted, height: 1.4),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surface,
      modalBackgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      dragHandleColor: line,
      dragHandleSize: const Size(36, 4),
    ),
    dividerTheme: DividerThemeData(color: line, thickness: 0.6, space: 1),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      dense: false,
      titleTextStyle: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w500,
        color: ink,
      ),
      subtitleTextStyle: TextStyle(fontSize: 12.5, color: muted),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      backgroundColor: isDark
          ? NeonPalette.surfaceHigh
          : const Color(0xFF2A1650),
      contentTextStyle: const TextStyle(fontSize: 13, color: Colors.white),
    ),
  );
}
