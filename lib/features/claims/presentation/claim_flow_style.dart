import 'package:flutter/material.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';

/// Focused incident-reporting layouts using Travla's shared green palette.
abstract final class ClaimFlowColors {
  static const ink = AppColors.ink;
  static const muted = AppColors.muted;
  static const primary = AppColors.forest700;
  static const primaryDark = AppColors.forest800;
  static const primarySoft = AppColors.forest50;
  static const canvas = AppColors.canvas;
  static const border = AppColors.border;
  static const white = AppColors.white;
  static const danger = AppColors.danger;
  static const warning = Color(0xFF90621F);
}

ThemeData claimFlowTheme(BuildContext context) {
  final base = Theme.of(context);
  final scheme = ColorScheme.fromSeed(
    seedColor: ClaimFlowColors.primary,
    primary: ClaimFlowColors.primary,
    surface: ClaimFlowColors.white,
    onSurface: ClaimFlowColors.ink,
    error: ClaimFlowColors.danger,
  );
  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Roboto',
    colorScheme: scheme,
    scaffoldBackgroundColor: ClaimFlowColors.canvas,
    textTheme: base.textTheme.apply(
      bodyColor: ClaimFlowColors.ink,
      displayColor: ClaimFlowColors.ink,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: ClaimFlowColors.canvas,
      foregroundColor: ClaimFlowColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: ClaimFlowColors.ink,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: ClaimFlowColors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 17),
      labelStyle: const TextStyle(color: ClaimFlowColors.muted, fontSize: 13),
      hintStyle: const TextStyle(color: ClaimFlowColors.muted, fontSize: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: ClaimFlowColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: ClaimFlowColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(
          color: ClaimFlowColors.primary,
          width: 1.5,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        side: const BorderSide(color: ClaimFlowColors.border),
      ),
    ),
    dividerColor: ClaimFlowColors.border,
  );
}
