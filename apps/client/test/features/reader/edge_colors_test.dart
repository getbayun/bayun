// SPDX-License-Identifier: MPL-2.0

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:bayun/features/reader/edge_colors.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const red = Color(0xFFC03020);
  const green = Color(0xFF209040);
  const blue = Color(0xFF2040C0);
  const white = Color(0xFFFFFFFF);

  // Making the edge smaller mixes in a little of the corners.
  Matcher isAbout(Color color) => isSameColorAs(color, threshold: 0.02);

  /// A page with a frame that has another colour on every side.
  Future<ui.Image> page({Color? bottomHalf}) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    void fill(Rect place, Color color) =>
        canvas.drawRect(place, Paint()..color = color);
    fill(const Rect.fromLTWH(0, 0, 200, 300), const Color(0xFF808080));
    fill(const Rect.fromLTWH(0, 0, 200, 10), green);
    fill(const Rect.fromLTWH(0, 290, 200, 10), white);
    if (bottomHalf != null) {
      fill(const Rect.fromLTWH(0, 290, 100, 10), bottomHalf);
    }
    fill(const Rect.fromLTWH(0, 0, 10, 300), red);
    fill(const Rect.fromLTWH(190, 0, 10, 300), blue);
    return recorder.endRecording().toImage(200, 300);
  }

  testWidgets('finds the colour of every edge', (tester) async {
    await tester.runAsync(() async {
      final colors = await EdgeColors.find(
        MemoryImage(Uint8List(1)),
        await page(),
      );
      expect(colors.left, isAbout(red));
      expect(colors.top, isAbout(green));
      expect(colors.right, isAbout(blue));
      expect(colors.bottom, isAbout(white));
    });
  });

  testWidgets('an edge with two colours has no main one', (tester) async {
    await tester.runAsync(() async {
      final colors = await EdgeColors.find(
        MemoryImage(Uint8List(1)),
        await page(bottomHalf: Colors.black),
      );
      expect(colors.bottom, isNull);
      expect(colors.left, isAbout(red));
    });
  });

  test('paper that is a little uneven has one colour', () {
    final pixels = Uint8List.fromList([
      for (var i = 0; i < 32; i++) ...[240 + i % 8, 236 + i % 5, 220, 255],
    ]);
    final color = EdgeColors.mainColor(pixels)!;
    expect((color.r * 255).round(), closeTo(244, 2));
  });

  testWidgets('each side of the space has its own colour', (tester) async {
    Future<List<Color>> paint(Size size, List<Offset> places) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      const EdgePainter(
        EdgeColors(left: red, top: green, right: blue),
        ratio: 2 / 3,
        alignment: Alignment.center,
      ).paint(canvas, size);
      final image = await recorder.endRecording().toImage(
        size.width.round(),
        size.height.round(),
      );
      final bytes = (await image.toByteData())!;
      return [
        for (final Offset(:dx, :dy) in places)
          Color.fromARGB(
            bytes.getUint8((dy * size.width + dx).round() * 4 + 3),
            bytes.getUint8((dy * size.width + dx).round() * 4),
            bytes.getUint8((dy * size.width + dx).round() * 4 + 1),
            bytes.getUint8((dy * size.width + dx).round() * 4 + 2),
          ),
      ];
    }

    const nothing = Color(0x00000000);
    await tester.runAsync(() async {
      expect(
        await paint(const Size(400, 300), const [
          Offset(5, 5),
          Offset(200, 150),
          Offset(395, 295),
        ]),
        [red, nothing, blue],
      );
      // The bottom has no main colour, so the background stays.
      expect(
        await paint(const Size(200, 500), const [
          Offset(100, 5),
          Offset(100, 250),
          Offset(100, 495),
        ]),
        [green, nothing, nothing],
      );
    });
  });
}
