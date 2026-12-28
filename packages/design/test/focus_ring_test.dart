// SPDX-License-Identifier: MPL-2.0

import 'package:design/design.dart';
import 'package:design/src/focus_ring.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final scroll = ScrollController();

  Future<void> pumpButtons(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => FocusRing(child: child!),
      home: ListView(
        controller: scroll,
        children: [
          for (var i = 0; i < 20; i++)
            TextButton(onPressed: () {}, child: Text('Button $i')),
        ],
      ),
    ),
  );

  Rect? ring(WidgetTester tester) =>
      (tester
                  .widget<CustomPaint>(
                    find
                        .descendant(
                          of: find.byType(FocusRing),
                          matching: find.byType(CustomPaint),
                        )
                        .first,
                  )
                  .foregroundPainter!
              as FocusRingPainter)
          .target
          .value;

  Rect button(WidgetTester tester, int index) => tester.getRect(
    find.descendant(
      of: find.widgetWithText(TextButton, 'Button $index'),
      matching: find.byType(InkWell),
    ),
  );

  testWidgets('follows the keyboard', (tester) async {
    await pumpButtons(tester);
    expect(ring(tester), isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(ring(tester), button(tester, 0));

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(ring(tester), button(tester, 1));
  });

  testWidgets('stays on the control while the page scrolls', (tester) async {
    await pumpButtons(tester);
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    }
    await tester.pumpAndSettle();
    final before = ring(tester)!;

    scroll.jumpTo(50);
    await tester.pumpAndSettle();
    expect(ring(tester), before.translate(0, -50));
  });

  testWidgets('leaves a text field its own border', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => FocusRing(child: child!),
        home: const Scaffold(body: TextField(autofocus: true)),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.highlightMode, FocusHighlightMode.traditional);
    expect(ring(tester), isNull);
  });

  testWidgets('disappears after a touch', (tester) async {
    await pumpButtons(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(ring(tester), isNotNull);

    await tester.tap(find.text('Button 1'));
    await tester.pumpAndSettle();
    expect(ring(tester), isNull);
  });
}
