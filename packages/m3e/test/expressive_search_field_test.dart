// Copyright 2026 The Bayun contributors
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:m3e/m3e.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late TextEditingController controller;
  setUp(() => controller = TextEditingController());
  tearDown(() => controller.dispose());

  Future<List<String>> show(WidgetTester tester) async {
    final changes = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Center(
            child: ExpressiveSearchField(
              controller: controller,
              label: 'Search the library',
              clearLabel: 'Clear the search',
              onChanged: changes.add,
            ),
          ),
        ),
      ),
    );
    return changes;
  }

  testWidgets('is as high as the search bar of Material 3 Expressive', (
    tester,
  ) async {
    await show(tester);
    expect(tester.getSize(find.byType(TextField)).height, 56);
  });

  testWidgets('keeps its name when it has a text', (tester) async {
    await show(tester);
    String label() => tester.getSemantics(find.byType(EditableText)).label;
    expect(label(), 'Search the library');
    await tester.enterText(find.byType(TextField), 'senvar');
    await tester.pumpAndSettle();
    expect(label(), 'Search the library');
  });

  testWidgets('a touch outside ends typing, so the keyboard goes away', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    final focus = tester
        .widget<EditableText>(find.byType(EditableText))
        .focusNode;
    expect(focus.hasFocus, isTrue);
    await tester.tapAt(const Offset(20, 20));
    await tester.pump();
    expect(focus.hasFocus, isFalse);
  });

  testWidgets('the button deletes the text and stays in the field', (
    tester,
  ) async {
    final changes = await show(tester);
    await tester.enterText(find.byType(TextField), 'senvar');
    await tester.pump();
    await tester.tap(find.byTooltip('Clear the search'));
    await tester.pumpAndSettle();
    expect(changes, ['senvar', '']);
    expect(controller.text, isEmpty);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    expect(find.byTooltip('Clear the search'), findsNothing);
  });
}
