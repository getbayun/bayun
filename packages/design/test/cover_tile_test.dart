// SPDX-License-Identifier: MPL-2.0

import 'package:design/design.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const size = Size(200, 300);
  BookmarkPainter painter(double progress) =>
      BookmarkPainter(progress: progress, color: Palette.light.bookmark);

  test('the bookmark is as long as the progress', () {
    expect(painter(0.5).place(size).height, 150);
    expect(painter(1).place(size).height, 300);
  });

  test('a short bookmark still looks like one', () {
    final place = painter(0.01).place(size);
    expect(place.height, greaterThan(place.width));
  });

  Future<void> show(WidgetTester tester, Widget tile) => tester.pumpWidget(
    MaterialApp(
      theme: bayunTheme(Palette.light),
      home: Material(
        child: Center(child: SizedBox(width: 168, height: 330, child: tile)),
      ),
    ),
  );

  testWidgets('a tile without progress has no bookmark', (tester) async {
    Finder bookmark() => find.byWidgetPredicate(
      (one) => one is CustomPaint && one.foregroundPainter is BookmarkPainter,
    );
    await show(
      tester,
      const CoverTile(image: null, title: 'Senvar', detail: '3 volumes'),
    );
    expect(bookmark(), findsNothing);
    await show(
      tester,
      const CoverTile(
        image: null,
        title: 'Senvar',
        detail: '1 of 3 read',
        progress: 1 / 3,
      ),
    );
    expect(bookmark(), findsOneWidget);
  });

  testWidgets('a screen reader hears one button', (tester) async {
    await show(
      tester,
      CoverTile(
        image: null,
        title: 'Senvar',
        detail: '1 of 3 read',
        onTap: () {},
      ),
    );
    final node = tester.getSemantics(find.byType(CoverTile));
    expect(node.label, 'Senvar\n1 of 3 read');
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(node.flagsCollection.isButton, isTrue);
  });
}
