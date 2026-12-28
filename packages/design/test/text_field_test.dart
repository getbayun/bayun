// SPDX-License-Identifier: MPL-2.0

import 'dart:math';

import 'package:design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// What a field draws: its fill and the line around it.
typedef _Look = ({Color fill, BorderSide line});

void main() {
  Future<void> show(
    WidgetTester tester,
    Widget field, {
    Palette palette = Palette.light,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: bayunTheme(palette),
      home: Scaffold(body: Center(child: field)),
    ),
  );

  Future<void> focus(WidgetTester tester, Finder field) async {
    await tester.showKeyboard(field);
    await tester.pumpAndSettle();
  }

  InputDecoration decoration(WidgetTester tester) =>
      tester.widget<InputDecorator>(find.byType(InputDecorator)).decoration;

  _Look look(WidgetTester tester, Set<WidgetState> states) => (
    fill: WidgetStateProperty.resolveAs(decoration(tester).fillColor!, states),
    line: WidgetStateProperty.resolveAs(
      decoration(tester).border!,
      states,
    ).borderSide,
  );

  testWidgets('has the measures of Material 3 Expressive', (tester) async {
    await show(
      tester,
      const TextField(
        decoration: InputDecoration(labelText: 'Label', helperText: 'Help'),
      ),
    );
    final field = tester.getTopLeft(find.byType(TextField));
    expect(tester.getTopLeft(find.text('Label')).dx - field.dx, 16);
    expect(tester.getTopLeft(find.text('Help')).dx - field.dx, 16);
    expect(tester.getCenter(find.text('Label')).dy - field.dy, 28);
    final size = tester.getSize(find.byType(TextField));

    await focus(tester, find.byType(TextField));
    expect(tester.getSize(find.byType(TextField)), size);
    // The label moves up, but stays inside.
    expect(tester.getTopLeft(find.text('Label')).dy - field.dy, 8);
  });

  testWidgets('is 56 dp high and round, without a line', (tester) async {
    await show(
      tester,
      const TextField(decoration: InputDecoration(labelText: 'Label')),
    );
    expect(tester.getSize(find.byType(TextField)).height, 56);
    expect(look(tester, {}).line, BorderSide.none);
    expect(find.byType(TextField), paints..path(color: Palette.light.surface));
  });

  for (final palette in Palette.values) {
    testWidgets('has enough contrast in the ${palette.name} theme', (
      tester,
    ) async {
      await show(
        tester,
        const TextField(decoration: InputDecoration(labelText: 'Label')),
        palette: palette,
      );
      final colors = bayunTheme(palette).colorScheme;
      final hover = decoration(tester).hoverColor!;
      for (final states in [
        <WidgetState>{},
        {WidgetState.error},
      ]) {
        final fill = look(tester, states).fill;
        for (final (background, states) in [
          (fill, states),
          (Color.alphaBlend(hover, fill), {...states, WidgetState.hovered}),
        ]) {
          final label = WidgetStateProperty.resolveAs(
            decoration(tester).labelStyle!,
            states,
          ).color!;
          expect(_contrast(label, background), greaterThan(4.5));
          expect(_contrast(palette.text, background), greaterThan(4.5));
        }
        // The line is the only sign of the focus besides the cursor.
        final line = look(tester, {...states, WidgetState.focused}).line;
        expect(line.width, 2);
        expect(_contrast(line.color, fill), greaterThan(3));
        expect(_contrast(line.color, palette.background), greaterThan(3));
      }
      expect(_contrast(colors.error, palette.background), greaterThan(4.5));
    });
  }

  testWidgets('connected fields share one shape', (tester) async {
    await show(
      tester,
      const ConnectedTextFields(
        children: [TextField(), TextField(), TextField()],
      ),
    );
    Rect rect(int i) => tester.getRect(find.byType(TextField).at(i));
    expect(rect(1).top - rect(0).bottom, 2);
    expect(rect(2).top - rect(1).bottom, 2);

    Path outline(int i) => WidgetStateProperty.resolveAs(
      tester
          .widget<InputDecorator>(find.byType(InputDecorator).at(i))
          .decoration
          .border!,
      <WidgetState>{},
    ).getOuterPath(const Rect.fromLTWH(0, 0, 200, 56));
    // A point 2 dp from both edges is inside a corner of 4 dp, not of 16 dp.
    bool square(int i, {required bool top}) =>
        outline(i).contains(Offset(2, top ? 2 : 54));
    expect(square(0, top: true), isFalse);
    expect(square(0, top: false), isTrue);
    expect(square(1, top: true), isTrue);
    expect(square(1, top: false), isTrue);
    expect(square(2, top: true), isTrue);
    expect(square(2, top: false), isFalse);
  });
}

double _contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}
