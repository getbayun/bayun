// SPDX-License-Identifier: MPL-2.0

import 'package:design/design.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the cat has two eyes', (tester) async {
    await tester.pumpWidget(
      const Center(
        child: RepaintBoundary(
          child: CatMark(size: 280, color: Color(0xFF000000)),
        ),
      ),
    );
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byType(RepaintBoundary),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final pixels = await image.toByteData();
      bool isDrawn(int x, int y) =>
          pixels!.getUint8((y * image.width + x) * 4 + 3) > 127;

      expect((image.width, image.height), (560, 616));
      // The middle of an eye is 126 from the middle of the head.
      for (final side in [-1, 1]) {
        final eye = 280 + side * 126;
        expect(isDrawn(eye, 356), isTrue, reason: 'pupil $side');
        expect(isDrawn(eye - 40, 356), isFalse, reason: 'left of $side');
        expect(isDrawn(eye + 40, 356), isFalse, reason: 'right of $side');
      }
      expect(isDrawn(280, 356), isTrue);
      expect(isDrawn(5, 5), isFalse);
      image.dispose();
    });
  });
}
