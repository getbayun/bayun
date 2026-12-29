// SPDX-License-Identifier: Apache-2.0

import 'dart:ui' show CheckedState;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3e/m3e.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> show(
    WidgetTester tester, {
    double width = 720,
    double text = 1,
    ThemeData? theme,
    ValueChanged<String>? onChanged,
  }) {
    var selected = 'ltr';
    return tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Material(
          child: Center(
            child: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(text)),
              child: SizedBox(
                width: width,
                child: StatefulBuilder(
                  builder: (context, setState) => ConnectedButtons(
                    label: 'Direction',
                    values: const {
                      'ltr': 'To the right',
                      'rtl': 'To the left',
                      'strip': 'Strip',
                    },
                    selected: selected,
                    onChanged: (value) {
                      setState(() => selected = value);
                      onChanged?.call(value);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Rect button(WidgetTester tester, String label) => tester.getRect(
    find.ancestor(
      of: find.text(label),
      matching: find.byType(AnimatedContainer),
    ),
  );

  BorderRadius corners(WidgetTester tester, String label) {
    final container = tester.widget<AnimatedContainer>(
      find.ancestor(
        of: find.text(label),
        matching: find.byType(AnimatedContainer),
      ),
    );
    return (container.decoration! as BoxDecoration).borderRadius!.resolve(
      TextDirection.ltr,
    );
  }

  const full = Radius.circular(20);
  const inner = Radius.circular(8);

  testWidgets('has the sizes and shapes of Material', (tester) async {
    await show(tester);
    final first = button(tester, 'To the right');
    final second = button(tester, 'To the left');
    expect(first.height, 40);
    expect(second.left - first.right, 2);
    expect(first.width, moreOrLessEquals(second.width));
    expect(corners(tester, 'To the right'), const BorderRadius.all(full));
    expect(corners(tester, 'To the left'), const BorderRadius.all(inner));
    expect(
      corners(tester, 'Strip'),
      const BorderRadius.horizontal(left: inner, right: full),
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  });

  testWidgets('a touch chooses', (tester) async {
    final chosen = <String>[];
    await show(tester, onChanged: chosen.add);
    await tester.tap(find.text('Strip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Strip'));
    expect(chosen, ['strip']);
    expect(corners(tester, 'Strip'), const BorderRadius.all(full));
  });

  testWidgets('is one stop for a keyboard, and arrows choose', (tester) async {
    final chosen = <String>[];
    await show(tester, onChanged: chosen.add);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(chosen, ['rtl', 'strip']);
  });

  testWidgets('a screen reader hears radio buttons', (tester) async {
    await show(tester);
    expect(find.semantics.byLabel('Direction'), findsOne);
    final flags = [
      for (final label in ['To the right', 'To the left'])
        find.semantics.byLabel(label).evaluate().single.flagsCollection,
    ];
    expect(flags.every((one) => one.isInMutuallyExclusiveGroup), isTrue);
    expect(flags.map((one) => one.isChecked), [
      CheckedState.isTrue,
      CheckedState.isFalse,
    ]);
  });

  testWidgets('long labels stand below each other', (tester) async {
    await show(tester, text: 3);
    expect(tester.takeException(), isNull);
    expect(
      button(tester, 'To the left').top,
      greaterThan(button(tester, 'To the right').bottom),
    );
    expect(button(tester, 'Strip').width, 720);
  });

  for (final theme in [ThemeData.light(), ThemeData.dark()]) {
    testWidgets('has contrast in the ${theme.brightness.name} theme', (
      tester,
    ) async {
      await show(tester, theme: theme);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    });
  }
}
