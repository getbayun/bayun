// SPDX-License-Identifier: MPL-2.0

import 'dart:ui' as ui;

import 'package:design/design.dart';
import 'package:flutter/foundation.dart';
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
