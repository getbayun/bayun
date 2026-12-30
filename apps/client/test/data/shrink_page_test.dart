// SPDX-License-Identifier: MPL-2.0

import 'dart:typed_data';
import 'dart:ui';

import 'package:bayun/data/page_thumbnails.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Uint8List> picture(int width, int height) async {
    final recorder = PictureRecorder();
    Canvas(recorder).drawPaint(Paint()..color = const Color(0xFF336699));
    final image = await recorder.endRecording().toImage(width, height);
    final file = await image.toByteData(format: ImageByteFormat.png);
    return file!.buffer.asUint8List();
  }

  Future<(int, int)> sizeOf(Uint8List file) async {
    final codec = await instantiateImageCodec(file);
    final image = (await codec.getNextFrame()).image;
    return (image.width, image.height);
  }

  test('makes a page as wide as a thumbnail', () async {
    final small = await shrinkPage(await picture(1200, 1800));
    expect(await sizeOf(small!), (240, 360));
  });

  test('a small page does not grow', () async {
    final small = await shrinkPage(await picture(100, 150));
    expect(await sizeOf(small!), (100, 150));
  });

  test('leaves out a very large page and a damaged one', () async {
    expect(await shrinkPage(await picture(3000, 4100)), isNull);
    expect(await shrinkPage(Uint8List.fromList([1, 2, 3])), isNull);
    expect(await shrinkPage(Uint8List(0)), isNull);
  });
}
