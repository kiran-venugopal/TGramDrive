import 'package:flutter/material.dart';

/// Color tokens matching `tgramdrive_design_system.md` ("TGramDrive").
class TGramColors {
  TGramColors._();

  static const Color brandSky = Color(0xFF368BF9);
  static const Color brandBlue = brandSky;

  // Status colors
  static const Color success = Color(0xFF15803D);
  static const Color onSuccess = Color(0xFFFFFFFF);
  static const Color successContainer = Color(0xFF14532D);
  static const Color onSuccessContainer = Color(0xFFDCFCE7);

  static const Color warning = Color(0xFFD97706);
  static const Color onWarning = Color(0xFF2A2A2A);
  static const Color warningContainer = Color(0xFF451A03);
  static const Color onWarningContainer = Color(0xFFFDE68A);

  // Dark palette (tgramdrive_design_system.md)
  static const Color darkPrimary = Color(0xFFA9C7FF);
  static const Color darkOnPrimary = Color(0xFF003063);
  static const Color darkPrimaryContainer = Color(0xFF3D90FE);
  static const Color darkOnPrimaryContainer = Color(0xFF00244E);
  static const Color darkSecondary = Color(0xFFAEC7F7);
  static const Color darkOnSecondary = Color(0xFF143058);
  static const Color darkSecondaryContainer = Color(0xFF2E4770);
  static const Color darkOnSecondaryContainer = Color(0xFF9DB6E5);
  static const Color darkTertiary = Color(0xFFFFB782);
  static const Color darkOnTertiary = Color(0xFF4F2500);
  static const Color darkTertiaryContainer = Color(0xFFDD7509);
  static const Color darkOnTertiaryContainer = Color(0xFF3E1C00);
  static const Color darkError = Color(0xFFFFB4AB);
  static const Color darkOnError = Color(0xFF690005);
  static const Color darkErrorContainer = Color(0xFF93000A);
  static const Color darkOnErrorContainer = Color(0xFFFFDAD6);

  static const Color darkBackground = Color(0xFF10131A);
  static const Color darkOnBackground = Color(0xFFE0E2EC);
  static const Color darkSurface = Color(0xFF10131A);
  static const Color darkSurfaceDim = Color(0xFF10131A);
  static const Color darkSurfaceBright = Color(0xFF363940);
  static const Color darkSurfaceContainerLowest = Color(0xFF0B0E15);
  static const Color darkSurfaceContainerLow = Color(0xFF181C22);
  static const Color darkSurfaceContainer = Color(0xFF1C2026);
  static const Color darkSurfaceContainerHigh = Color(0xFF272A31);
  static const Color darkSurfaceContainerHighest = Color(0xFF32353C);
  static const Color darkOnSurface = Color(0xFFE0E2EC);
  static const Color darkSurfaceVariant = Color(0xFF414753);
  static const Color darkOnSurfaceVariant = Color(0xFFC1C6D5);
  static const Color darkOutline = Color(0xFF8B919F);
  static const Color darkOutlineVariant = Color(0xFF414753);
  static const Color darkInverseSurface = Color(0xFFE0E2EC);
  static const Color darkInverseOnSurface = Color(0xFF2D3038);
  static const Color darkInversePrimary = Color(0xFF005DB7);

  // AMOLED pure black preset
  static const Color amoledBackground = Color(0xFF000000);
  static const Color amoledSurfaceLowest = Color(0xFF06080B);
  static const Color amoledSurfaceLow = Color(0xFF0D1016);
  static const Color amoledSurfaceContainer = Color(0xFF12161E);
  static const Color amoledSurfaceHigh = Color(0xFF1A1F29);

  // Light palette (tgramdrive_design_system.md)
  static const Color lightPrimary = Color(0xFF005BB2);
  static const Color lightOnPrimary = Color(0xFFFFFFFF);
  static const Color lightPrimaryContainer = Color(0xFF0073DF);
  static const Color lightOnPrimaryContainer = Color(0xFFFEFCFF);
  static const Color lightSecondary = Color(0xFF465F89);
  static const Color lightOnSecondary = Color(0xFFFFFFFF);
  static const Color lightSecondaryContainer = Color(0xFFB4CDFD);
  static const Color lightOnSecondaryContainer = Color(0xFF3D5680);
  static const Color lightTertiary = Color(0xFF904900);
  static const Color lightOnTertiary = Color(0xFFFFFFFF);
  static const Color lightTertiaryContainer = Color(0xFFB45D00);
  static const Color lightOnTertiaryContainer = Color(0xFFFFFBFF);
  static const Color lightError = Color(0xFFBA1A1A);
  static const Color lightOnError = Color(0xFFFFFFFF);
  static const Color lightErrorContainer = Color(0xFFFFDAD6);
  static const Color lightOnErrorContainer = Color(0xFF93000A);
  static const Color lightBackground = Color(0xFFF9F9FF);
  static const Color lightOnBackground = Color(0xFF181C22);
  static const Color lightSurface = Color(0xFFF9F9FF);
  static const Color lightSurfaceDim = Color(0xFFD8DAE3);
  static const Color lightSurfaceBright = Color(0xFFF9F9FF);
  static const Color lightSurfaceContainerLowest = Color(0xFFFFFFFF);
  static const Color lightSurfaceContainerLow = Color(0xFFF1F3FD);
  static const Color lightSurfaceContainer = Color(0xFFECEDF7);
  static const Color lightSurfaceContainerHigh = Color(0xFFE6E8F1);
  static const Color lightSurfaceContainerHighest = Color(0xFFE0E2EC);
  static const Color lightOnSurface = Color(0xFF181C22);
  static const Color lightSurfaceVariant = Color(0xFFDDE2F2);
  static const Color lightOnSurfaceVariant = Color(0xFF414753);
  static const Color lightOutline = Color(0xFF717785);
  static const Color lightOutlineVariant = Color(0xFFC1C6D5);
}

enum TGramThemePreset {
  darkSlate,
  amoled,
  system,
}
