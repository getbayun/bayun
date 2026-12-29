// SPDX-License-Identifier: MPL-2.0

import 'dart:ui' as ui;

import 'package:design/design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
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
    final node = tester.getSemantics(find.byType(InkWell));
    expect(node.label, 'Senvar\n1 of 3 read');
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(node.flagsCollection.isButton, isTrue);
  });

  testWidgets('the highlight wraps the cover and the text evenly', (
    tester,
  ) async {
    final square = (await tester.runAsync(
      () => createTestImage(width: 400, height: 400),
    ))!;
    addTearDown(square.dispose);
    for (final image in [null, _Picture(square)]) {
      await show(
        tester,
        CoverTile(
          image: image,
          title: 'Senvar',
          detail: '3 volumes',
          onTap: () {},
        ),
      );
      await tester.pumpAndSettle();
      final highlight = tester.getRect(find.byType(InkWell));
      final cover = tester.getRect(find.byType(ClipRRect));
      final detail = tester.getRect(find.text('3 volumes'));
      expect(cover.top - highlight.top, 8);
      expect(cover.left - highlight.left, 8);
      expect(highlight.right - cover.right, 8);
      expect(highlight.bottom - detail.bottom, 8);
      expect(cover.height, image == null ? 228 : 152);
      // A lower cover doesn't move the title.
      final tile = tester.getRect(find.byType(CoverTile));
      expect(cover.bottom - tile.top, moreOrLessEquals(236, epsilon: 0.5));
    }
  });

  testWidgets('a row shows that it goes on', (tester) async {
    Future<void> showRow(int count) => tester.pumpWidget(
      MaterialApp(
        theme: bayunTheme(Palette.light),
        home: Material(
          child: Align(
            alignment: Alignment.topCenter,
            child: CoverRow(
              padding: 16,
              tiles: [
                for (var i = 0; i < count; i++)
                  CoverTile(
                    image: null,
                    title: 'Senvar $i',
                    detail: '3 volumes',
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    double shownOfLast() {
      final row = tester.getRect(find.byType(CoverRow));
      final cut = tester
          .widgetList<CoverTile>(find.byType(CoverTile))
          .map((tile) => tester.getRect(find.byWidget(tile)))
          .firstWhere((tile) => tile.right > row.right);
      return (row.right - cut.left) / cut.width;
    }

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    // Below the row.
    await mouse.addPointer(location: const Offset(0, 800));
    for (final width in [360.0, 411.0, 800.0, 1280.0]) {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = Size(width, 900);
      addTearDown(tester.view.reset);
      await showRow(20);
      expect(shownOfLast(), moreOrLessEquals(0.5, epsilon: 0.01));
    }
    expect(find.byIcon(Icons.chevron_right), findsNothing);

    await mouse.moveTo(tester.getCenter(find.byType(CoverRow)));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.chevron_left), findsNothing);
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(find.text('Senvar 0').hitTestable(), findsNothing);
    expect(find.byIcon(Icons.chevron_left), findsOneWidget);

    // Everything fits, so nothing hints at more.
    await showRow(2);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    expect(find.byIcon(Icons.chevron_left), findsNothing);
  });
}

class _Picture extends ImageProvider<_Picture> {
  const new(this.image);

  final ui.Image image;

  @override
  Future<_Picture> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Picture key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(
        SynchronousFuture(ImageInfo(image: image.clone())),
      );
}
