import 'package:flutter/material.dart';

/// Color tokens matching `televault_design_system.md` ("TGramDrive Dark Slate & Cobalt").
class TGramColors {
  TGramColors._();

  static const Color brandBlue = Color(0xFF4D8EFF);

  // Status colors
  static const Color success = Color(0xFF15803D);
  static const Color onSuccess = Color(0xFFFFFFFF);
  static const Color successContainer = Color(0xFF14532D);
  static const Color onSuccessContainer = Color(0xFFDCFCE7);

  static const Color warning = Color(0xFFD97706);
  static const Color onWarning = Color(0xFF2A2A2A);
  static const Color warningContainer = Color(0xFF451A03);
  static const Color onWarningContainer = Color(0xFFFDE68A);

  // Dark Slate palette (primary default)
  static const Color darkPrimary = Color(0xFF1F63D8);
  static const Color darkOnPrimary = Color(0xFFFFFFFF);
  static const Color darkPrimaryContainer = Color(0xFF1D4ED8);
  static const Color darkOnPrimaryContainer = Color(0xFFDBEAFE);
  static const Color darkSecondary = Color(0xFF81AAFF);
  static const Color darkOnSecondary = Color(0xFF001A42);
  static const Color darkSecondaryContainer = Color(0xFF1E293B);
  static const Color darkOnSecondaryContainer = Color(0xFF93C5FD);
  static const Color darkTertiary = Color(0xFFFFB786);
  static const Color darkOnTertiary = Color(0xFF502400);
  static const Color darkTertiaryContainer = Color(0xFFDF7412);
  static const Color darkOnTertiaryContainer = Color(0xFF351600);
  static const Color darkError = Color(0xFFFFB4AB);
  static const Color darkOnError = Color(0xFF690005);
  static const Color darkErrorContainer = Color(0xFF93000A);
  static const Color darkOnErrorContainer = Color(0xFFFFDAD6);

  static const Color darkBackground = Color(0xFF181A1F);
  static const Color darkOnBackground = Color(0xFFF3F4F6);
  static const Color darkSurface = Color(0xFF181A1F);
  static const Color darkSurfaceDim = Color(0xFF121418);
  static const Color darkSurfaceBright = Color(0xFF2A2E37);
  static const Color darkSurfaceContainerLowest = Color(0xFF14161A);
  static const Color darkSurfaceContainerLow = Color(0xFF1D2026);
  static const Color darkSurfaceContainer = Color(0xFF22252C);
  static const Color darkSurfaceContainerHigh = Color(0xFF2A2E37);
  static const Color darkSurfaceContainerHighest = Color(0xFF323642);
  static const Color darkOnSurface = Color(0xFFF3F4F6);
  static const Color darkSurfaceVariant = Color(0xFF252A36);
  static const Color darkOnSurfaceVariant = Color(0xFF9CA3AF);
  static const Color darkOutline = Color(0xFF6B7280);
  static const Color darkOutlineVariant = Color(0xFF2E323C);

  // AMOLED pure black preset
  static const Color amoledBackground = Color(0xFF000000);
  static const Color amoledSurfaceLowest = Color(0xFF08090B);
  static const Color amoledSurfaceLow = Color(0xFF0E1014);
  static const Color amoledSurfaceContainer = Color(0xFF14171D);
  static const Color amoledSurfaceHigh = Color(0xFF1D212A);

  // Light palette
  static const Color lightPrimary = Color(0xFF0058BE);
  static const Color lightOnPrimary = Color(0xFFFFFFFF);
  static const Color lightPrimaryContainer = Color(0xFF2170E4);
  static const Color lightOnPrimaryContainer = Color(0xFFFEFCFF);
  static const Color lightSecondary = Color(0xFF495E8A);
  static const Color lightOnSecondary = Color(0xFFFFFFFF);
  static const Color lightSecondaryContainer = Color(0xFFB6CCFF);
  static const Color lightOnSecondaryContainer = Color(0xFF405682);
  static const Color lightError = Color(0xFFBA1A1A);
  static const Color lightOnError = Color(0xFFFFFFFF);
  static const Color lightErrorContainer = Color(0xFFFFDAD6);
  static const Color lightOnErrorContainer = Color(0xFF93000A);
  static const Color lightBackground = Color(0xFFF9F9FF);
  static const Color lightOnBackground = Color(0xFF1A1C21);
  static const Color lightSurface = Color(0xFFF9F9FF);
  static const Color lightSurfaceContainerLowest = Color(0xFFFFFFFF);
  static const Color lightSurfaceContainerLow = Color(0xFFF3F3FA);
  static const Color lightSurfaceContainer = Color(0xFFEDEDF4);
  static const Color lightSurfaceContainerHigh = Color(0xFFE8E7EF);
  static const Color lightSurfaceContainerHighest = Color(0xFFE2E2E9);
  static const Color lightOnSurface = Color(0xFF1A1C21);
  static const Color lightSurfaceVariant = Color(0xFFDEE2F2);
  static const Color lightOnSurfaceVariant = Color(0xFF424754);
  static const Color lightOutline = Color(0xFF727785);
  static const Color lightOutlineVariant = Color(0xFFC2C6D6);
}

enum TGramThemePreset {
  darkSlate,
  amoled,
  system,
}
