// SPDX-License-Identifier: MPL-2.0

import 'dart:math';
import 'dart:ui';

import 'package:design/design.dart';
import 'package:flutter_test/flutter_test.dart';

/// The contrast of two colours as WCAG 2.2 defines it.
double contrast(Color a, Color b) {
  final light = max(a.computeLuminance(), b.computeLuminance());
  final dark = min(a.computeLuminance(), b.computeLuminance());
  return (light + 0.05) / (dark + 0.05);
}

void main() {
  for (final palette in Palette.values) {
    group('${palette.name} theme', () {
      final backgrounds = [palette.background, palette.surface];

      test('text is readable', () {
        for (final background in backgrounds) {
          expect(contrast(palette.text, background), greaterThan(4.5));
          expect(contrast(palette.secondaryText, background), greaterThan(4.5));
        }
        expect(contrast(palette.buttonText, palette.button), greaterThan(4.5));

        final colors = bayunTheme(palette).colorScheme;
        for (final (text, background) in [
          for (final background in backgrounds) (colors.error, background),
          (colors.onErrorContainer, colors.errorContainer),
          (colors.onSecondaryContainer, colors.secondaryContainer),
        ]) {
          expect(contrast(text, background), greaterThan(4.5));
        }
      });

      test('graphics with a meaning are visible', () {
        for (final background in backgrounds) {
          expect(contrast(palette.button, background), greaterThan(3));
          expect(contrast(palette.bookmark, background), greaterThan(3));
          expect(contrast(palette.editionEdges, background), greaterThan(3));
        }
      });

      test('one line of the focus ring is always visible', () {
        final behind = [...backgrounds, palette.button, palette.bookmark];
        for (final color in behind) {
          final dark = contrast(Palette.light.text, color);
          final light = contrast(Palette.light.surface, color);
          expect(max(dark, light), greaterThan(3));
        }
      });
    });
  }
}
