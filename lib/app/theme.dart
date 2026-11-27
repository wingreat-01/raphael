import 'package:flutter/material.dart';

/// RAPHAEL colour palette: dark navy/black base with cyan + electric blue light.
abstract final class RaphaelColors {
  static const Color void_ = Color(0xFF03060C);
  static const Color navy = Color(0xFF060D1A);
  static const Color surface = Color(0xFF0A1424);
  static const Color surfaceHigh = Color(0xFF0F1D33);
  static const Color cyan = Color(0xFF00E5FF);
  static const Color electric = Color(0xFF2E7BFF);
  static const Color ice = Color(0xFFBFF6FF);
  static const Color violet = Color(0xFF8A9BFF);
  static const Color error = Color(0xFFFF4D6A);
  // Avatar palette (matches the gold reference artwork).
  static const Color gold = Color(0xFFFFC447);
  static const Color amber = Color(0xFFFF8F1F);
  static const Color success = Color(0xFF3DF5B0);
  static const Color textPrimary = Color(0xFFE6F7FF);
  static const Color textMuted = Color(0xFF7F95B2);
  static const Color stroke = Color(0x3300E5FF);
}

abstract final class RaphaelTheme {
  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: RaphaelColors.cyan,
      onPrimary: RaphaelColors.void_,
      secondary: RaphaelColors.electric,
      onSecondary: Colors.white,
      surface: RaphaelColors.surface,
      onSurface: RaphaelColors.textPrimary,
      surfaceContainerHighest: RaphaelColors.surfaceHigh,
      error: RaphaelColors.error,
      outline: RaphaelColors.stroke,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: RaphaelColors.void_,
      splashFactory: InkSparkle.splashFactory,
    );

    final text = base.textTheme.apply(
      bodyColor: RaphaelColors.textPrimary,
      displayColor: RaphaelColors.textPrimary,
    );

    return base.copyWith(
      textTheme: text.copyWith(
        titleLarge: text.titleLarge?.copyWith(
          fontWeight: FontWeight.w300,
          letterSpacing: 6,
        ),
        titleMedium: text.titleMedium?.copyWith(
          fontWeight: FontWeight.w400,
          letterSpacing: 1.2,
        ),
        labelSmall: text.labelSmall?.copyWith(letterSpacing: 2),
      ),
      dividerTheme: const DividerThemeData(
        color: RaphaelColors.stroke,
        thickness: 1,
        space: 1,
      ),
      iconTheme: const IconThemeData(color: RaphaelColors.ice),
      drawerTheme: const DrawerThemeData(
        backgroundColor: RaphaelColors.navy,
        surfaceTintColor: Colors.transparent,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: RaphaelColors.navy.withValues(alpha: 0.92),
        indicatorColor: RaphaelColors.cyan.withValues(alpha: 0.16),
        surfaceTintColor: Colors.transparent,
        height: 64,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => TextStyle(
            fontSize: 11,
            letterSpacing: 1.2,
            color: s.contains(WidgetState.selected)
                ? RaphaelColors.cyan
                : RaphaelColors.textMuted,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            color: s.contains(WidgetState.selected)
                ? RaphaelColors.cyan
                : RaphaelColors.textMuted,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: RaphaelColors.navy,
        indicatorColor: RaphaelColors.cyan.withValues(alpha: 0.16),
        selectedIconTheme: const IconThemeData(color: RaphaelColors.cyan),
        unselectedIconTheme:
            const IconThemeData(color: RaphaelColors.textMuted),
        selectedLabelTextStyle: const TextStyle(
          color: RaphaelColors.cyan,
          fontSize: 11,
          letterSpacing: 1.2,
        ),
        unselectedLabelTextStyle: const TextStyle(
          color: RaphaelColors.textMuted,
          fontSize: 11,
          letterSpacing: 1.2,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? RaphaelColors.cyan
              : RaphaelColors.textMuted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? RaphaelColors.cyan.withValues(alpha: 0.3)
              : RaphaelColors.surfaceHigh,
        ),
        trackOutlineColor:
            const WidgetStatePropertyAll(RaphaelColors.stroke),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: InputBorder.none,
        hintStyle: TextStyle(color: RaphaelColors.textMuted),
      ),
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: RaphaelColors.cyan,
        selectionColor: Color(0x5500E5FF),
        selectionHandleColor: RaphaelColors.cyan,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        },
      ),
    );
  }
}
