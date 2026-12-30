// SPDX-License-Identifier: MPL-2.0

import 'package:design/src/palette.dart';
import 'package:design/src/shown_back_transitions.dart';
import 'package:m3e/m3e.dart';
import 'package:material_ui/material_ui.dart';

/// The Material 3 Expressive theme of Bayun in the colours of [palette].
ThemeData bayunTheme(Palette palette) {
  final colors =
      ColorScheme.fromSeed(
        seedColor: Palette.light.text,
        brightness: palette.brightness,
      ).copyWith(
        primary: palette.button,
        onPrimary: palette.buttonText,
        surface: palette.background,
        onSurface: palette.text,
        onSurfaceVariant: palette.secondaryText,
        surfaceContainerLowest: palette.surface,
        surfaceContainerLow: palette.surface,
        surfaceContainer: palette.surface,
        surfaceContainerHigh: palette.surface,
        surfaceContainerHighest: palette.surface,
      );
  const expressive = StyleVariant.material3Expressive;
  return ThemeData(
    colorScheme: colors,
    typography: Typography.material2025(
      colorScheme: colors,
      typeface: _typeface,
    ),
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: const ShownBackTransitionsBuilder(),
      },
    ),
    inputDecorationTheme: expressiveTextFieldTheme(colors),
    elevatedButtonTheme: const ElevatedButtonThemeData(variant: expressive),
    filledButtonTheme: const FilledButtonThemeData(variant: expressive),
    outlinedButtonTheme: const OutlinedButtonThemeData(variant: expressive),
    textButtonTheme: const TextButtonThemeData(variant: expressive),
    sliderTheme: const SliderThemeData(
      // The current look. Without this Flutter draws the one from 2023.
      // ignore: deprecated_member_use
      year2023: false,
    ),
    iconButtonTheme: const IconButtonThemeData(variant: expressive),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      variant: expressive,
    ),
    // On the web and on computers Material makes targets smaller than 48 dp.
    materialTapTargetSize: MaterialTapTargetSize.padded,
    visualDensity: VisualDensity.standard,
  );
}

const _heading = TextStyle(
  fontFamily: 'packages/design/SofiaSansCondensed',
  fontWeight: FontWeight.w800,
);
const _text = TextStyle(fontFamily: 'packages/design/SofiaSans');

const _typeface = TextTheme(
  displayLarge: _heading,
  displayMedium: _heading,
  displaySmall: _heading,
  headlineLarge: _heading,
  headlineMedium: _heading,
  headlineSmall: _heading,
  titleLarge: _heading,
  titleMedium: _text,
  titleSmall: _text,
  bodyLarge: _text,
  bodyMedium: _text,
  bodySmall: _text,
  labelLarge: _text,
  labelMedium: _text,
  labelSmall: _text,
);
