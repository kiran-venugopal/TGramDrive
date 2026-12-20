import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'tgram_colors.dart';

class TGramTypography {
  TGramTypography._();

  static TextTheme buildTextTheme(
    TextTheme base,
    Color onSurface,
    Color onVariant,
  ) {
    TextStyle sans(
      double size,
      FontWeight weight,
      double height,
      double letterSpacing,
      Color color,
    ) {
      try {
        return GoogleFonts.googleSansFlex(
          fontSize: size,
          fontWeight: weight,
          height: height / size,
          letterSpacing: letterSpacing,
          color: color,
        );
      } catch (_) {
        return TextStyle(
          fontFamily: 'Google Sans Flex',
          fontSize: size,
          fontWeight: weight,
          height: height / size,
          letterSpacing: letterSpacing,
          color: color,
        );
      }
    }

    return base.copyWith(
      displayLarge: sans(40, FontWeight.w700, 44, -0.5, onSurface),
      displayMedium: sans(28, FontWeight.w700, 34, -0.25, onSurface),
      headlineLarge: sans(24, FontWeight.w700, 30, -0.2, onSurface),
      headlineMedium: sans(20, FontWeight.w600, 26, -0.1, onSurface),
      headlineSmall: sans(18, FontWeight.w600, 24, 0, onSurface),
      titleLarge: sans(18, FontWeight.w600, 24, 0, onSurface),
      titleMedium: sans(16, FontWeight.w600, 22, 0, onSurface),
      titleSmall: sans(14, FontWeight.w600, 20, 0, onSurface),
      bodyLarge: sans(15, FontWeight.w400, 22, 0, onSurface),
      bodyMedium: sans(14, FontWeight.w400, 20, 0, onSurface),
      bodySmall: sans(12, FontWeight.w400, 16, 0.1, onVariant),
      labelLarge: sans(14, FontWeight.w600, 18, 0.1, onSurface),
      labelMedium: sans(12, FontWeight.w500, 16, 0.2, onSurface),
      labelSmall: sans(12, FontWeight.w500, 14, 0.2, onVariant),
    );
  }

  static TextStyle mono({
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
  }) {
    const features = [FontFeature.tabularFigures()];
    try {
      return GoogleFonts.splineSansMono(
        fontSize: fontSize,
        fontWeight: fontWeight,
        height: (fontSize + 4) / fontSize,
        color: color,
      ).copyWith(fontFeatures: features);
    } catch (_) {
      return TextStyle(
        fontFamily: 'Spline Sans Mono',
        fontSize: fontSize,
        fontWeight: fontWeight,
        height: (fontSize + 4) / fontSize,
        color: color,
        fontFeatures: features,
      );
    }
  }
}

class TGramPalette extends ThemeExtension<TGramPalette> {
  const TGramPalette({
    required this.surfaceDim,
    required this.surfaceContainerLowest,
    required this.surfaceContainerLow,
    required this.surfaceContainer,
    required this.surfaceContainerHigh,
    required this.surfaceContainerHighest,
    required this.surfaceVariant,
    required this.outlineVariant,
    required this.onSurfaceVariant,
    required this.brandBlue,
    required this.primary,
    required this.onPrimary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.tertiary,
    required this.secondaryContainer,
    required this.onSecondaryContainer,
    required this.successContainer,
    required this.onSuccessContainer,
    required this.warningContainer,
    required this.onWarningContainer,
  });

  final Color surfaceDim;
  final Color surfaceContainerLowest;
  final Color surfaceContainerLow;
  final Color surfaceContainer;
  final Color surfaceContainerHigh;
  final Color surfaceContainerHighest;
  final Color surfaceVariant;
  final Color outlineVariant;
  final Color onSurfaceVariant;
  final Color brandBlue;
  final Color primary;
  final Color onPrimary;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color tertiary;
  final Color secondaryContainer;
  final Color onSecondaryContainer;
  final Color successContainer;
  final Color onSuccessContainer;
  final Color warningContainer;
  final Color onWarningContainer;

  static const darkSlate = TGramPalette(
    surfaceDim: TGramColors.darkSurfaceDim,
    surfaceContainerLowest: TGramColors.darkSurfaceContainerLowest,
    surfaceContainerLow: TGramColors.darkSurfaceContainerLow,
    surfaceContainer: TGramColors.darkSurfaceContainer,
    surfaceContainerHigh: TGramColors.darkSurfaceContainerHigh,
    surfaceContainerHighest: TGramColors.darkSurfaceContainerHighest,
    surfaceVariant: TGramColors.darkSurfaceVariant,
    outlineVariant: TGramColors.darkOutlineVariant,
    onSurfaceVariant: TGramColors.darkOnSurfaceVariant,
    brandBlue: TGramColors.brandSky,
    primary: TGramColors.darkPrimary,
    onPrimary: TGramColors.darkOnPrimary,
    primaryContainer: TGramColors.darkPrimaryContainer,
    onPrimaryContainer: TGramColors.darkOnPrimaryContainer,
    tertiary: TGramColors.darkTertiary,
    secondaryContainer: TGramColors.darkSecondaryContainer,
    onSecondaryContainer: TGramColors.darkOnSecondaryContainer,
    successContainer: TGramColors.successContainer,
    onSuccessContainer: TGramColors.onSuccessContainer,
    warningContainer: TGramColors.warningContainer,
    onWarningContainer: TGramColors.onWarningContainer,
  );

  static const amoled = TGramPalette(
    surfaceDim: TGramColors.amoledBackground,
    surfaceContainerLowest: TGramColors.amoledSurfaceLowest,
    surfaceContainerLow: TGramColors.amoledSurfaceLow,
    surfaceContainer: TGramColors.amoledSurfaceContainer,
    surfaceContainerHigh: TGramColors.amoledSurfaceHigh,
    surfaceContainerHighest: Color(0xFF232833),
    surfaceVariant: Color(0xFF1A202C),
    outlineVariant: Color(0xFF262B35),
    onSurfaceVariant: TGramColors.darkOnSurfaceVariant,
    brandBlue: TGramColors.brandSky,
    primary: TGramColors.darkPrimary,
    onPrimary: TGramColors.darkOnPrimary,
    primaryContainer: TGramColors.darkPrimaryContainer,
    onPrimaryContainer: TGramColors.darkOnPrimaryContainer,
    tertiary: TGramColors.darkTertiary,
    secondaryContainer: TGramColors.darkSecondaryContainer,
    onSecondaryContainer: TGramColors.darkOnSecondaryContainer,
    successContainer: TGramColors.successContainer,
    onSuccessContainer: TGramColors.onSuccessContainer,
    warningContainer: TGramColors.warningContainer,
    onWarningContainer: TGramColors.onWarningContainer,
  );

  static const light = TGramPalette(
    surfaceDim: TGramColors.lightSurfaceDim,
    surfaceContainerLowest: TGramColors.lightSurfaceContainerLowest,
    surfaceContainerLow: TGramColors.lightSurfaceContainerLow,
    surfaceContainer: TGramColors.lightSurfaceContainer,
    surfaceContainerHigh: TGramColors.lightSurfaceContainerHigh,
    surfaceContainerHighest: TGramColors.lightSurfaceContainerHighest,
    surfaceVariant: TGramColors.lightSurfaceVariant,
    outlineVariant: TGramColors.lightOutlineVariant,
    onSurfaceVariant: TGramColors.lightOnSurfaceVariant,
    brandBlue: TGramColors.brandSky,
    primary: TGramColors.lightPrimary,
    onPrimary: TGramColors.lightOnPrimary,
    primaryContainer: TGramColors.lightPrimaryContainer,
    onPrimaryContainer: TGramColors.lightOnPrimaryContainer,
    tertiary: TGramColors.lightTertiary,
    secondaryContainer: TGramColors.lightSecondaryContainer,
    onSecondaryContainer: TGramColors.lightOnSecondaryContainer,
    successContainer: Color(0xFFDCFCE7),
    onSuccessContainer: Color(0xFF14532D),
    warningContainer: Color(0xFFFEF3C7),
    onWarningContainer: Color(0xFF78350F),
  );

  @override
  TGramPalette copyWith({
    Color? surfaceDim,
    Color? surfaceContainerLowest,
    Color? surfaceContainerLow,
    Color? surfaceContainer,
    Color? surfaceContainerHigh,
    Color? surfaceContainerHighest,
    Color? surfaceVariant,
    Color? outlineVariant,
    Color? onSurfaceVariant,
    Color? brandBlue,
    Color? primary,
    Color? onPrimary,
    Color? primaryContainer,
    Color? onPrimaryContainer,
    Color? tertiary,
    Color? secondaryContainer,
    Color? onSecondaryContainer,
    Color? successContainer,
    Color? onSuccessContainer,
    Color? warningContainer,
    Color? onWarningContainer,
  }) {
    return TGramPalette(
      surfaceDim: surfaceDim ?? this.surfaceDim,
      surfaceContainerLowest:
          surfaceContainerLowest ?? this.surfaceContainerLowest,
      surfaceContainerLow: surfaceContainerLow ?? this.surfaceContainerLow,
      surfaceContainer: surfaceContainer ?? this.surfaceContainer,
      surfaceContainerHigh: surfaceContainerHigh ?? this.surfaceContainerHigh,
      surfaceContainerHighest:
          surfaceContainerHighest ?? this.surfaceContainerHighest,
      surfaceVariant: surfaceVariant ?? this.surfaceVariant,
      outlineVariant: outlineVariant ?? this.outlineVariant,
      onSurfaceVariant: onSurfaceVariant ?? this.onSurfaceVariant,
      brandBlue: brandBlue ?? this.brandBlue,
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      primaryContainer: primaryContainer ?? this.primaryContainer,
      onPrimaryContainer: onPrimaryContainer ?? this.onPrimaryContainer,
      tertiary: tertiary ?? this.tertiary,
      secondaryContainer: secondaryContainer ?? this.secondaryContainer,
      onSecondaryContainer: onSecondaryContainer ?? this.onSecondaryContainer,
      successContainer: successContainer ?? this.successContainer,
      onSuccessContainer: onSuccessContainer ?? this.onSuccessContainer,
      warningContainer: warningContainer ?? this.warningContainer,
      onWarningContainer: onWarningContainer ?? this.onWarningContainer,
    );
  }

  @override
  TGramPalette lerp(ThemeExtension<TGramPalette>? other, double t) {
    if (other is! TGramPalette) return this;
    return TGramPalette(
      surfaceDim: Color.lerp(surfaceDim, other.surfaceDim, t)!,
      surfaceContainerLowest:
          Color.lerp(surfaceContainerLowest, other.surfaceContainerLowest, t)!,
      surfaceContainerLow:
          Color.lerp(surfaceContainerLow, other.surfaceContainerLow, t)!,
      surfaceContainer:
          Color.lerp(surfaceContainer, other.surfaceContainer, t)!,
      surfaceContainerHigh:
          Color.lerp(surfaceContainerHigh, other.surfaceContainerHigh, t)!,
      surfaceContainerHighest: Color.lerp(
          surfaceContainerHighest, other.surfaceContainerHighest, t)!,
      surfaceVariant: Color.lerp(surfaceVariant, other.surfaceVariant, t)!,
      outlineVariant: Color.lerp(outlineVariant, other.outlineVariant, t)!,
      onSurfaceVariant:
          Color.lerp(onSurfaceVariant, other.onSurfaceVariant, t)!,
      brandBlue: Color.lerp(brandBlue, other.brandBlue, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      primaryContainer:
          Color.lerp(primaryContainer, other.primaryContainer, t)!,
      onPrimaryContainer:
          Color.lerp(onPrimaryContainer, other.onPrimaryContainer, t)!,
      tertiary: Color.lerp(tertiary, other.tertiary, t)!,
      secondaryContainer:
          Color.lerp(secondaryContainer, other.secondaryContainer, t)!,
      onSecondaryContainer:
          Color.lerp(onSecondaryContainer, other.onSecondaryContainer, t)!,
      successContainer:
          Color.lerp(successContainer, other.successContainer, t)!,
      onSuccessContainer:
          Color.lerp(onSuccessContainer, other.onSuccessContainer, t)!,
      warningContainer:
          Color.lerp(warningContainer, other.warningContainer, t)!,
      onWarningContainer:
          Color.lerp(onWarningContainer, other.onWarningContainer, t)!,
    );
  }
}

extension TGramThemeContext on BuildContext {
  TGramPalette get palette =>
      Theme.of(this).extension<TGramPalette>() ?? TGramPalette.darkSlate;
}

class TGramTheme {
  TGramTheme._();

  static ThemeData dark({bool amoled = false}) {
    final p = amoled ? TGramPalette.amoled : TGramPalette.darkSlate;
    final bg =
        amoled ? TGramColors.amoledBackground : TGramColors.darkBackground;
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bg,
      canvasColor: p.surfaceContainerLow,
      dividerColor: p.outlineVariant.withValues(alpha: 0.5),
      colorScheme: ColorScheme.dark(
        primary: TGramColors.darkPrimary,
        onPrimary: TGramColors.darkOnPrimary,
        primaryContainer: TGramColors.darkPrimaryContainer,
        onPrimaryContainer: TGramColors.darkOnPrimaryContainer,
        secondary: TGramColors.darkSecondary,
        onSecondary: TGramColors.darkOnSecondary,
        secondaryContainer: TGramColors.darkSecondaryContainer,
        onSecondaryContainer: TGramColors.darkOnSecondaryContainer,
        tertiary: TGramColors.darkTertiary,
        onTertiary: TGramColors.darkOnTertiary,
        tertiaryContainer: TGramColors.darkTertiaryContainer,
        onTertiaryContainer: TGramColors.darkOnTertiaryContainer,
        error: TGramColors.darkError,
        onError: TGramColors.darkOnError,
        errorContainer: TGramColors.darkErrorContainer,
        onErrorContainer: TGramColors.darkOnErrorContainer,
        surface: bg,
        onSurface: TGramColors.darkOnSurface,
        surfaceContainerHighest: p.surfaceContainerHighest,
        onSurfaceVariant: p.onSurfaceVariant,
        outline: TGramColors.darkOutline,
        outlineVariant: p.outlineVariant,
      ),
      textTheme: TGramTypography.buildTextTheme(
        base.textTheme,
        TGramColors.darkOnSurface,
        p.onSurfaceVariant,
      ),
      cardTheme: CardThemeData(
        color: p.surfaceContainerLow,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: p.outlineVariant.withValues(alpha: 0.55)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: p.outlineVariant.withValues(alpha: 0.6)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surfaceContainerLow,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide:
              BorderSide(color: p.outlineVariant.withValues(alpha: 0.6)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide:
              BorderSide(color: p.outlineVariant.withValues(alpha: 0.6)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide:
              const BorderSide(color: TGramColors.darkPrimary, width: 1.5),
        ),
      ),
      extensions: [p],
    );
  }

  static ThemeData light() {
    const p = TGramPalette.light;
    final base = ThemeData.light(useMaterial3: true);
    return base.copyWith(
      brightness: Brightness.light,
      scaffoldBackgroundColor: TGramColors.lightBackground,
      canvasColor: p.surfaceContainerLow,
      dividerColor: p.outlineVariant.withValues(alpha: 0.4),
      colorScheme: const ColorScheme.light(
        primary: TGramColors.lightPrimary,
        onPrimary: TGramColors.lightOnPrimary,
        primaryContainer: TGramColors.lightPrimaryContainer,
        onPrimaryContainer: TGramColors.lightOnPrimaryContainer,
        secondary: TGramColors.lightSecondary,
        onSecondary: TGramColors.lightOnSecondary,
        secondaryContainer: TGramColors.lightSecondaryContainer,
        onSecondaryContainer: TGramColors.lightOnSecondaryContainer,
        tertiary: TGramColors.lightTertiary,
        onTertiary: TGramColors.lightOnTertiary,
        tertiaryContainer: TGramColors.lightTertiaryContainer,
        onTertiaryContainer: TGramColors.lightOnTertiaryContainer,
        error: TGramColors.lightError,
        onError: TGramColors.lightOnError,
        errorContainer: TGramColors.lightErrorContainer,
        onErrorContainer: TGramColors.lightOnErrorContainer,
        surface: TGramColors.lightSurface,
        onSurface: TGramColors.lightOnSurface,
        surfaceContainerHighest: TGramColors.lightSurfaceContainerHighest,
        onSurfaceVariant: TGramColors.lightOnSurfaceVariant,
        outline: TGramColors.lightOutline,
        outlineVariant: TGramColors.lightOutlineVariant,
      ),
      textTheme: TGramTypography.buildTextTheme(
        base.textTheme,
        TGramColors.lightOnSurface,
        p.onSurfaceVariant,
      ),
      cardTheme: CardThemeData(
        color: p.surfaceContainerLowest,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: p.outlineVariant.withValues(alpha: 0.45)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: p.outlineVariant.withValues(alpha: 0.5)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surfaceContainerLowest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide:
              BorderSide(color: p.outlineVariant.withValues(alpha: 0.5)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide:
              BorderSide(color: p.outlineVariant.withValues(alpha: 0.5)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide:
              const BorderSide(color: TGramColors.lightPrimary, width: 1.5),
        ),
      ),
      extensions: const [p],
    );
  }
}
