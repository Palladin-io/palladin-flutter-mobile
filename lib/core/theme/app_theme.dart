import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_colors.dart';

abstract final class AppTheme {
  /// Light theme — warm cream background, navy text.
  static ThemeData light() {
    return ThemeData(
      brightness: Brightness.light,
      textTheme: GoogleFonts.interTextTheme(ThemeData.light().textTheme),
      scaffoldBackgroundColor: AppColors.lightBackground,
      colorScheme: const ColorScheme.light(
        primary: AppColors.brandRed,
        error: AppColors.brandRed,
        surface: AppColors.lightSurface,
        onSurface: AppColors.darkBackground,
        onPrimary: AppColors.onBrandRed,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.lightSurface,
        foregroundColor: AppColors.darkBackground,
        elevation: 0,
      ),
      datePickerTheme: _datePickerTheme(Brightness.light),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Dark theme — deep navy background, cream text.
  static ThemeData dark() {
    return ThemeData(
      brightness: Brightness.dark,
      textTheme: GoogleFonts.interTextTheme(ThemeData.dark().textTheme),
      scaffoldBackgroundColor: AppColors.darkBackground,
      colorScheme: const ColorScheme.dark(
        primary: AppColors.brandRed,
        error: AppColors.brandRed,
        surface: AppColors.darkSurface,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.darkSurface,
        foregroundColor: AppColors.onBrandRed,
        elevation: 0,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppColors.brandRed,
      ),
      datePickerTheme: _datePickerTheme(Brightness.dark),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Shared calendar-popup theme for [showDatePicker] (audit From/To filters,
  /// and any future date picker) so the dialog follows the app's light/dark
  /// surface with the brand-red accent — never Material's bare defaults.
  /// Colors come exclusively from [AppColors].
  static DatePickerThemeData _datePickerTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.lightSurface;
    final onSurface = isDark ? AppColors.onBrandRed : AppColors.darkBackground;
    final subtle = AppColors.textTertiary;

    Color? selectedBg(Set<WidgetState> states) =>
        states.contains(WidgetState.selected) ? AppColors.brandRed : null;
    Color selectedFg(Set<WidgetState> states, Color unselected) =>
        states.contains(WidgetState.selected)
        ? AppColors.onBrandRed
        : unselected;

    return DatePickerThemeData(
      backgroundColor: surface,
      // Match the tint to the surface so M3 elevation tint can't shift it.
      surfaceTintColor: surface,
      headerBackgroundColor: AppColors.brandRed,
      headerForegroundColor: AppColors.onBrandRed,
      weekdayStyle: TextStyle(color: subtle),
      dayForegroundColor: WidgetStateProperty.resolveWith(
        (states) => selectedFg(states, onSurface),
      ),
      dayBackgroundColor: WidgetStateProperty.resolveWith(selectedBg),
      todayForegroundColor: WidgetStateProperty.resolveWith(
        (states) => selectedFg(states, AppColors.brandRed),
      ),
      todayBackgroundColor: WidgetStateProperty.resolveWith(selectedBg),
      todayBorder: const BorderSide(color: AppColors.brandRed),
      yearForegroundColor: WidgetStateProperty.resolveWith(
        (states) => selectedFg(states, onSurface),
      ),
      yearBackgroundColor: WidgetStateProperty.resolveWith(selectedBg),
      cancelButtonStyle: TextButton.styleFrom(foregroundColor: subtle),
      confirmButtonStyle: TextButton.styleFrom(
        foregroundColor: AppColors.brandRed,
      ),
    );
  }
}
