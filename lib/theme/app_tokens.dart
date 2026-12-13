import 'package:flutter/material.dart';

/// Consistent spacing scale (4/8dp rhythm).
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Consistent corner radii tokens matching soft glassmorphic surfaces.
abstract final class AppRadius {
  static const double sm = 10;
  static const double md = 16;
  static const double lg = 22;
  static const double xl = 28;
  static const double pill = 999;
}

/// Consistent vector icon size tokens.
abstract final class AppIconSize {
  static const double sm = 18;
  static const double md = 20;
  static const double lg = 24;
}

/// Shared layout bounds for phone and tablet.
abstract final class AppLayout {
  static const double maxContentWidth = 720;
  static const double railBreakpoint = 720;
  static const double navClearance = 104;
}

/// Semantic color + glassmorphism tokens for Light and Dark modes.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.bg,
    required this.bgGradientTop,
    required this.bgGradientBottom,
    required this.orbPrimary,
    required this.orbAccent,
    required this.glassFill,
    required this.glassFillElevated,
    required this.glassBorder,
    required this.glassShadow,
    required this.surface,
    required this.surfaceSubtle,
    required this.primary,
    required this.onPrimary,
    required this.primarySoft,
    required this.textPrimary,
    required this.textSecondary,
    required this.border,
    required this.coral,
    required this.sunny,
    required this.navy,
    required this.success,
    required this.warning,
    required this.danger,
  });

  final Color bg;
  final Color bgGradientTop;
  final Color bgGradientBottom;
  final Color orbPrimary;
  final Color orbAccent;
  final Color glassFill;
  final Color glassFillElevated;
  final Color glassBorder;
  final Color glassShadow;
  final Color surface;
  final Color surfaceSubtle;
  final Color primary;
  final Color onPrimary;
  final Color primarySoft;
  final Color textPrimary;
  final Color textSecondary;
  final Color border;
  final Color coral;
  final Color sunny;
  final Color navy;
  final Color success;
  final Color warning;
  final Color danger;

  static const AppColors light = AppColors(
    bg: Color(0xFFE6F7FF),
    bgGradientTop: Color(0xFFD4F1FB),
    bgGradientBottom: Color(0xFFEEF4FF),
    orbPrimary: Color(0xFF7DD3FC),
    orbAccent: Color(0xFFFF6B4A),
    glassFill: Color(0xBFFFFFFF),
    glassFillElevated: Color(0xE6FFFFFF),
    glassBorder: Color(0xE6FFFFFF),
    glassShadow: Color(0x141B1F3B),
    surface: Color(0xFFFFFFFF),
    surfaceSubtle: Color(0xB8DCEEF7),
    primary: Color(0xFF2F5BFF),
    onPrimary: Color(0xFFFFFFFF),
    primarySoft: Color(0x1F2F5BFF),
    textPrimary: Color(0xFF1B1F3B),
    textSecondary: Color(0xFF5B6478),
    border: Color(0xB8CFE3F0),
    coral: Color(0xFFFF6B4A),
    sunny: Color(0xFFFFC531),
    navy: Color(0xFF1B1F3B),
    success: Color(0xFF15803D),
    warning: Color(0xFFB45309),
    danger: Color(0xFFDC2626),
  );

  static const AppColors dark = AppColors(
    bg: Color(0xFF0B1020),
    bgGradientTop: Color(0xFF121833),
    bgGradientBottom: Color(0xFF090D1A),
    orbPrimary: Color(0xFF2F5BFF),
    orbAccent: Color(0xFFFF6B4A),
    glassFill: Color(0xB3141B33),
    glassFillElevated: Color(0xD91B2342),
    glassBorder: Color(0x26FFFFFF),
    glassShadow: Color(0x4A000000),
    surface: Color(0xFF121830),
    surfaceSubtle: Color(0x991E2644),
    primary: Color(0xFF4D74FF),
    onPrimary: Color(0xFFFFFFFF),
    primarySoft: Color(0x284D74FF),
    textPrimary: Color(0xFFF4F6FA),
    textSecondary: Color(0xFF9AA3B8),
    border: Color(0x24FFFFFF),
    coral: Color(0xFFFF6B4A),
    sunny: Color(0xFFFFC531),
    navy: Color(0xFF1B1F3B),
    success: Color(0xFF4ADE80),
    warning: Color(0xFFFBBF24),
    danger: Color(0xFFF87171),
  );

  @override
  AppColors copyWith({
    Color? bg,
    Color? bgGradientTop,
    Color? bgGradientBottom,
    Color? orbPrimary,
    Color? orbAccent,
    Color? glassFill,
    Color? glassFillElevated,
    Color? glassBorder,
    Color? glassShadow,
    Color? surface,
    Color? surfaceSubtle,
    Color? primary,
    Color? onPrimary,
    Color? primarySoft,
    Color? textPrimary,
    Color? textSecondary,
    Color? border,
    Color? coral,
    Color? sunny,
    Color? navy,
    Color? success,
    Color? warning,
    Color? danger,
  }) {
    return AppColors(
      bg: bg ?? this.bg,
      bgGradientTop: bgGradientTop ?? this.bgGradientTop,
      bgGradientBottom: bgGradientBottom ?? this.bgGradientBottom,
      orbPrimary: orbPrimary ?? this.orbPrimary,
      orbAccent: orbAccent ?? this.orbAccent,
      glassFill: glassFill ?? this.glassFill,
      glassFillElevated: glassFillElevated ?? this.glassFillElevated,
      glassBorder: glassBorder ?? this.glassBorder,
      glassShadow: glassShadow ?? this.glassShadow,
      surface: surface ?? this.surface,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      primarySoft: primarySoft ?? this.primarySoft,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      border: border ?? this.border,
      coral: coral ?? this.coral,
      sunny: sunny ?? this.sunny,
      navy: navy ?? this.navy,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      bg: Color.lerp(bg, other.bg, t)!,
      bgGradientTop: Color.lerp(bgGradientTop, other.bgGradientTop, t)!,
      bgGradientBottom:
          Color.lerp(bgGradientBottom, other.bgGradientBottom, t)!,
      orbPrimary: Color.lerp(orbPrimary, other.orbPrimary, t)!,
      orbAccent: Color.lerp(orbAccent, other.orbAccent, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      glassFillElevated:
          Color.lerp(glassFillElevated, other.glassFillElevated, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      glassShadow: Color.lerp(glassShadow, other.glassShadow, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      primarySoft: Color.lerp(primarySoft, other.primarySoft, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      border: Color.lerp(border, other.border, t)!,
      coral: Color.lerp(coral, other.coral, t)!,
      sunny: Color.lerp(sunny, other.sunny, t)!,
      navy: Color.lerp(navy, other.navy, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}

/// Shorthand accessor for semantic glass colors.
extension AppColorsContext on BuildContext {
  AppColors get appColors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.light;
}
