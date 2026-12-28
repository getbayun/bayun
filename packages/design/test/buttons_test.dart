// SPDX-License-Identifier: MPL-2.0

import 'package:design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Height, padding and the corners of a square and of a pressed button, from
/// <https://m3.material.io/components/buttons/specs>.
const Map<ButtonSizeVariant, (double, double, double, double)> _specs = {
  ButtonSizeVariant.xSmall: (32.0, 12.0, 12.0, 8.0),
  ButtonSizeVariant.small: (40.0, 16.0, 12.0, 8.0),
  ButtonSizeVariant.medium: (56.0, 24.0, 16.0, 12.0),
  ButtonSizeVariant.large: (96.0, 48.0, 28.0, 16.0),
  ButtonSizeVariant.xLarge: (136.0, 64.0, 28.0, 16.0),
};

void main() {
  final kinds = <String, Widget Function(ButtonStyle?)>{
    'elevated': (style) => ElevatedButton(
      style: style,
      onPressed: () {},
      child: const Text('Button'),
    ),
    'filled': (style) => FilledButton(
      style: style,
      onPressed: () {},
      child: const Text('Button'),
    ),
    'tonal': (style) => FilledButton.tonal(
      style: style,
      onPressed: () {},
      child: const Text('Button'),
    ),
    'outlined': (style) => OutlinedButton(
      style: style,
      onPressed: () {},
      child: const Text('Button'),
    ),
    'text': (style) =>
        TextButton(style: style, onPressed: () {}, child: const Text('Button')),
  };

  for (final MapEntry(key: name, value: button) in kinds.entries) {
    testWidgets('$name buttons are the ones of Material 3 Expressive', (
      tester,
    ) async {
      final container = find.descendant(
        of: find.bySubtype<ButtonStyleButton>(),
        matching: find.byType(Material),
      );
      Future<void> show(ButtonStyle? style) => tester.pumpWidget(
        MaterialApp(
          theme: bayunTheme(Palette.light),
          home: Scaffold(body: Center(child: button(style))),
        ),
      );
      void measure((double, double, double, double) spec) {
        final (height, padding, _, _) = spec;
        final outside = tester.getRect(container);
        expect(outside.height, height);
        expect(
          tester.getRect(find.text('Button')).left - outside.left,
          padding,
        );
      }

      ShapeBorder shape() => tester.widget<Material>(container).shape!;
      Matcher corners(double radius) => isA<RoundedRectangleBorder>().having(
        (shape) => shape.borderRadius,
        'borderRadius',
        BorderRadius.circular(radius),
      );

      // Without a style, as in the app: small and round.
      await show(null);
      measure(_specs[ButtonSizeVariant.small]!);
      expect(shape(), isA<StadiumBorder>());

      for (final MapEntry(key: size, value: spec) in _specs.entries) {
        await show(ButtonStyle(sizeVariant: size));
        await tester.pumpAndSettle();
        measure(spec);
        final press = await tester.startGesture(tester.getCenter(container));
        await tester.pumpAndSettle();
        expect(shape(), corners(spec.$4));
        await press.up();
        await tester.pumpAndSettle();

        await show(
          ButtonStyle(
            sizeVariant: size,
            shapeVariant: ButtonShapeVariant.square,
          ),
        );
        expect(shape(), corners(spec.$3));
      }
    });
  }
}
