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
  Future<void> show(WidgetTester tester, {required double height}) {
    chosen = [];
    return tester.pumpWidget(
      MaterialApp(
        theme: bayunTheme(Palette.light),
        home: Material(
          child: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              height: height,
              child: IndexStrip(
                places: places,
                current: 4,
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
}
