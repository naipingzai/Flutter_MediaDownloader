import 'package:flutter/material.dart';

import 'widgets.dart';

class AppTheme {
  static const lightSurface = Color(0xFFF7F4F8);
  static const lightCard = Color(0xFFFFFFFF);
  static const lightSurface2 = Color(0xFFEFE9F1);
  static const lightText = Color(0xFF1D1B20);
  static const lightTextDim = Color(0xFF5F5B66);
  static const lightDivider = Color(0xFFE2DDE5);
  static const brandPink = Color(0xFFE58BB8); // 淡粉（品牌主色）
  static const dangerRed = Color(0xFFC93A62);

  static ThemeData build() {
    final scheme = ColorScheme.light(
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
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: lightSurface,
      cardColor: lightCard,
      dividerColor: lightDivider,
      textTheme: const TextTheme(
        bodyMedium: TextStyle(color: lightText, fontSize: 14),
        bodySmall: TextStyle(color: lightTextDim, fontSize: 12),
        titleLarge: TextStyle(
          color: lightText,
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
            borderRadius: BorderRadius.circular(kRadiusCard)),
        backgroundColor: lightCard.withValues(alpha: .92),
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
            borderRadius: BorderRadius.circular(kRadiusButton)),
      ),
    );
  }
}
