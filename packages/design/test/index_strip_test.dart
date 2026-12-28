// SPDX-License-Identifier: MPL-2.0

import 'package:design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final places = [
    for (var i = 0; i < 26; i++)
      StripPlace(
        label: String.fromCharCode(65 + i),
        name: 'Letter $i',
        detail: '$i series',
      ),
  ];

  late List<int> chosen;
  Future<void> show(
    WidgetTester tester, {
    required double height,
    int current = 4,
    TextDirection direction = TextDirection.ltr,
  }) {
    chosen = [];
    return tester.pumpWidget(
      MaterialApp(
        theme: bayunTheme(Palette.light),
        builder: (context, child) =>
            Directionality(textDirection: direction, child: child!),
        home: Material(
          child: Align(
            alignment: AlignmentDirectional.topEnd,
            child: SizedBox(
              height: height,
              child: IndexStrip(
                places: places,
                current: current,
                onChanged: chosen.add,
                label: 'Go to a letter',
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('shows every label when there is enough height', (tester) async {
    await show(tester, height: 580);
    for (final place in places) {
      expect(find.text(place.label), findsOneWidget);
    }
  });

  testWidgets('a low strip has dots, and they work too', (tester) async {
    await show(tester, height: 260);
    expect(find.text('A'), findsOneWidget);
    expect(find.text('B'), findsNothing);
    expect(find.text('E'), findsOneWidget, reason: 'it is the current one');
    final strip = tester.getRect(find.byType(IndexStrip));
    await tester.tapAt(strip.topCenter + const Offset(0, 15));
    expect(chosen, [1]);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the bubble disappears after a while', (tester) async {
    await show(tester, height: 580);
    double opacity() =>
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;
    expect(opacity(), 0);
    await tester.tap(find.text('C'));
    await tester.pump();
    expect(opacity(), 1);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(opacity(), 0);
  });

  for (final direction in TextDirection.values) {
    testWidgets('the bubble points at its letter, ${direction.name}', (
      tester,
    ) async {
      for (final current in [0, 1, 12, 25]) {
        await show(tester, height: 580, current: current, direction: direction);
        final strip = tester.getRect(find.byType(IndexStrip));
        final bubble = find
            .ancestor(
              of: find.text('Letter $current'),
              matching: find.byType(DecoratedBox),
            )
            .first;
        final rect = tester.getRect(bubble);
        expect(rect.top, greaterThanOrEqualTo(strip.top));
        expect(rect.bottom, lessThanOrEqualTo(strip.bottom));

        final decoration =
            tester.widget<DecoratedBox>(bubble).decoration as ShapeDecoration;
        final path = decoration.shape.getOuterPath(
          rect,
          textDirection: direction,
        );
        final letter = tester.getCenter(find.text(places[current].label));
        final isLeftToRight = direction == TextDirection.ltr;
        final edge = isLeftToRight ? strip.left : strip.right;
        Offset beside(double dy) =>
            Offset(edge + (isLeftToRight ? -4 : 4), letter.dy + dy);
        expect(path.contains(beside(0)), isTrue, reason: 'place $current');
        expect(path.contains(beside(12)), isFalse, reason: 'place $current');
        expect(path.contains(beside(-12)), isFalse, reason: 'place $current');
      }
    });
  }
}
