import 'package:flutter/material.dart';

import 'glass/glass.dart';

class AppTheme {
  static const lightSurface = Color(0xFFF7F4F8);
  static const lightCard = Color(0xFFFFFFFF);
  static const lightSurface2 = Color(0xFFEFE9F1);
  static const lightText = Color(0xFF1D1B20);
  static const lightTextDim = Color(0xFF5F5B66);
  static const lightDivider = Color(0xFFE2DDE5);
  static const darkSurface = Color(0xFF1E1E24);
  static const darkCard = Color(0xFF262630);
  static const darkSurface2 = Color(0xFF2A2A33);
  static const darkText = Color(0xFFF2EEF5);
  static const darkTextDim = Color(0xFFB4AEBC);
  static const darkDivider = Color(0xFF3A3845);
  static const brandPink = Color(0xFFE58BB8); // 淡粉（品牌主色）
  static const dangerRed = Color(0xFFC93A62);
  static const darkDangerRed = Color(0xFFF06A8C);

  static ThemeData build({bool dark = false}) {
    final scheme = dark
        ? ColorScheme.dark(
            surface: darkSurface,
            surfaceContainerHighest: darkSurface2,
            primary: brandPink,
            onPrimary: Colors.white,
            secondary: brandPink,
            onSurface: darkText,
            onSurfaceVariant: darkTextDim,
            outline: const Color(0xFF8F8998),
            outlineVariant: const Color(0xFF4A4757),
            error: darkDangerRed,
          )
        : ColorScheme.light(
            surface: lightSurface,
            surfaceContainerHighest: lightSurface2,
            primary: brandPink,
            onPrimary: Colors.white,
            secondary: brandPink,
            onSurface: lightText,
            onSurfaceVariant: lightTextDim,
            outline: const Color(0xFF8A8490),
            error: dangerRed,
          );
    final text = dark ? darkText : lightText;
    final dim = dark ? darkTextDim : lightTextDim;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: dark ? darkSurface : lightSurface,
      cardColor: dark ? darkCard : lightCard,
      dividerColor: dark ? darkDivider : lightDivider,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      textTheme: TextTheme(
        bodyMedium: TextStyle(color: text, fontSize: 14),
        bodySmall: TextStyle(color: dim, fontSize: 12),
        titleLarge: TextStyle(
          color: text,
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(kRadiusButton)),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(kRadiusButton)),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(kRadiusButton)),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadiusButton)),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kGlassRadius)),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(kRadiusButton)),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(kGlassInnerRadius)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(kGlassInnerRadius)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(kGlassInnerRadius)),
      ),
    );
  }
}

class BackgroundPreset {
  static const colors = <Color>[
    Color(0xFFF7F4F8), // 0 默认（同主题表面色，与标题栏一致）
    Color(0xFFF7F3EA), // 1 米白
    Color(0xFFFAEEF3), // 2 淡粉
    Color(0xFFEAF4F2), // 3 浅青
    Color(0xFFEAF1F8), // 4 淡蓝
    Color(0xFFEDF4E9), // 5 淡绿
    Color(0xFFF8F2E0), // 6 淡黄
    Color(0xFFECECEC), // 7 浅灰
    Color(0xFF1E1E24), // 8 深色
  ];
  static const labels = [
    '默认',
    '米白',
    '淡粉',
    '浅青',
    '淡蓝',
    '淡绿',
    '淡黄',
    '浅灰',
    '深色',
  ];
}
