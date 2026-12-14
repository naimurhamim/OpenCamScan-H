import 'package:flutter/material.dart';

import 'app_tokens.dart';

/// Builds frosted glassmorphism Light & Dark Material 3 themes with bundled Manrope typography.
abstract final class AppTheme {
  static const String fontFamily = 'Manrope';
  static const List<String> _fontFallback = [
    'Noto Sans Bengali',
    'sans-serif',
  ];

  static ThemeData light() => _build(Brightness.light, AppColors.light);

  static ThemeData dark() => _build(Brightness.dark, AppColors.dark);

  /// Navy pill CTA button style inspired by the clean "Get Started" demo aesthetic.
  static ButtonStyle navyPillButtonStyle(AppColors colors, {bool dark = false}) {
    return FilledButton.styleFrom(
      backgroundColor: dark ? colors.primary : colors.navy,
      foregroundColor: Colors.white,
      minimumSize: const Size(52, 50),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xl,
        vertical: AppSpacing.md,
      ),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      textStyle: const TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: _fontFallback,
        fontSize: 15,
        fontWeight: FontWeight.w700,
      ),
    );
  }

  static ThemeData _build(Brightness brightness, AppColors colors) {
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: fontFamily,
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: colors.primary,
        onPrimary: colors.onPrimary,
        primaryContainer: colors.primarySoft,
        onPrimaryContainer: colors.textPrimary,
        secondary: colors.navy,
        onSecondary: Colors.white,
        secondaryContainer: colors.surfaceSubtle,
        onSecondaryContainer: colors.textPrimary,
        tertiary: colors.coral,
        onTertiary: Colors.white,
        error: colors.danger,
        onError: Colors.white,
        surface: colors.surface,
        onSurface: colors.textPrimary,
        onSurfaceVariant: colors.textSecondary,
        outline: colors.border,
        outlineVariant: colors.border,
      ),
    );

    final textTheme = _buildTextTheme(base.textTheme, colors);

    return base.copyWith(
      scaffoldBackgroundColor: Colors.transparent,
      textTheme: textTheme,
      extensions: [colors],
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: colors.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: colors.textPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        color: colors.glassFill,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: colors.glassBorder, width: 1),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colors.border,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.glassFillElevated,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        hintStyle: textTheme.bodyMedium?.copyWith(color: colors.textSecondary),
        labelStyle: textTheme.bodyMedium?.copyWith(color: colors.textSecondary),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: colors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: colors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: colors.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: colors.danger),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: colors.glassFill,
        selectedColor: colors.glassFillElevated,
        side: BorderSide(color: colors.border),
        labelStyle: textTheme.labelMedium?.copyWith(
          color: colors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          minimumSize: const Size(48, 46),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: brightness == Brightness.dark
              ? const Color(0xFF0D1016)
              : Colors.white,
          foregroundColor: colors.textPrimary,
          minimumSize: const Size(48, 46),
          elevation: 0,
          side: BorderSide(color: colors.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colors.textPrimary,
          minimumSize: const Size(48, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: colors.textPrimary,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: colors.glassBorder),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colors.textPrimary,
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: colors.surface),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
    );
  }

  static TextTheme _buildTextTheme(TextTheme source, AppColors colors) {
    TextStyle? style(TextStyle? base, {bool secondary = false}) {
      if (base == null) return null;
      return base.copyWith(
        fontFamily: fontFamily,
        fontFamilyFallback: _fontFallback,
        color: secondary ? colors.textSecondary : colors.textPrimary,
      );
    }

    return source.copyWith(
      displaySmall: style(source.displaySmall),
      headlineMedium: style(source.headlineMedium),
      headlineSmall: style(source.headlineSmall),
      titleLarge: style(source.titleLarge),
      titleMedium: style(source.titleMedium),
      titleSmall: style(source.titleSmall),
      bodyLarge: style(source.bodyLarge),
      bodyMedium: style(source.bodyMedium),
      bodySmall: style(source.bodySmall, secondary: true),
      labelLarge: style(source.labelLarge),
      labelMedium: style(source.labelMedium, secondary: true),
      labelSmall: style(source.labelSmall, secondary: true),
    );
  }
}
