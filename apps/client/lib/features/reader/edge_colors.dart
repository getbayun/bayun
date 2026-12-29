// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// The main colour along each edge of a page. `null` when an edge has none
/// (ADR-0090).
@immutable
class EdgeColors {
  const new({this.left, this.top, this.right, this.bottom});

  final Color? left;
  final Color? top;
  final Color? right;
  final Color? bottom;

  static const _places = 32;

  /// How much of the page counts as its edge.
  static const _depth = 0.01;

  /// How far two colours can be from each other to look the same, for red,
  /// green and blue together.
  static const _tolerance = 48;

  /// How many places have to look the same.
  static const _share = 0.75;

  /// The colours of the last pages, so that a page doesn't change while someone
  /// looks at it.
  static final _known = <ImageProvider, EdgeColors>{};
  static const _kept = 40;

  static EdgeColors? known(ImageProvider page) => _known[page];

  /// Looks at the pixels of [image], unless the colours of [page] are known. It
  /// disposes the image.
  static Future<EdgeColors> find(ImageProvider page, ui.Image image) async {
    try {
      final colors = _known[page] ?? await _look(image);
      _known[page] = colors;
      if (_known.length > _kept) _known.remove(_known.keys.first);
      return colors;
    } finally {
      image.dispose();
    }
  }

  static Future<EdgeColors> _look(ui.Image image) async {
    final size = Size(image.width / 1, image.height / 1);
    final x = (size.width * _depth).clamp(1, size.width).toDouble();
    final y = (size.height * _depth).clamp(1, size.height).toDouble();
    // Only the edges, one below the other, because reading a whole page back
    // from the graphics card is slow.
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final paint = Paint()..filterQuality = FilterQuality.medium;
    final edges = [
      Rect.fromLTWH(0, 0, x, size.height),
      Rect.fromLTWH(0, 0, size.width, y),
      Rect.fromLTWH(size.width - x, 0, x, size.height),
      Rect.fromLTWH(0, size.height - y, size.width, y),
    ];
    for (final (index, edge) in edges.indexed) {
      canvas.save();
      if (index.isEven) {
        // Turns an upright edge, so that all four are lines of pixels.
        canvas
          ..translate(0, index + 1)
          ..rotate(-1.5707963267948966)
          ..drawImageRect(
            image,
            edge,
            const Rect.fromLTWH(0, 0, 1, _places / 1),
            paint,
          );
      } else {
        canvas.drawImageRect(
          image,
          edge,
          Rect.fromLTWH(0, index / 1, _places / 1, 1),
          paint,
        );
      }
      canvas.restore();
    }
    final picture = recorder.endRecording();
    final small = await picture.toImage(_places, edges.length);
    picture.dispose();
    final bytes = await small.toByteData();
    small.dispose();
    Color? main(int row) => mainColor(
      Uint8List.sublistView(bytes!, row * _places * 4, (row + 1) * _places * 4),
    );
    return EdgeColors(
      left: main(0),
      top: main(1),
      right: main(2),
      bottom: main(3),
    );
  }

  /// The colour that most of [pixels] have, four bytes each.
  @visibleForTesting
  static Color? mainColor(Uint8List pixels) {
    final count = pixels.length ~/ 4;
    int middle(int channel) {
      final values = [for (var i = 0; i < count; i++) pixels[i * 4 + channel]]
        ..sort();
      return values[count ~/ 2];
    }

    final (red, green, blue) = (middle(0), middle(1), middle(2));
    var alike = 0;
    for (var i = 0; i < count; i++) {
      final distance =
          (pixels[i * 4] - red).abs() +
          (pixels[i * 4 + 1] - green).abs() +
          (pixels[i * 4 + 2] - blue).abs();
      if (pixels[i * 4 + 3] == 255 && distance <= _tolerance) alike++;
    }
    return alike < count * _share
        ? null
        : Color.fromARGB(255, red, green, blue);
  }
}

/// Fills the space around a page of [ratio] with the colours of its edges.
class EdgePainter extends CustomPainter {
  const new(this.colors, {required this.ratio, required this.alignment});

  final EdgeColors colors;

  /// The width of the page divided by its height.
  final double ratio;
  final Alignment alignment;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final fitted = applyBoxFit(BoxFit.contain, Size(ratio, 1), size);
    final page = alignment.inscribe(fitted.destination, Offset.zero & size);
    void fill(Color? color, Rect space) {
      if (color == null || space.width < 0.5 || space.height < 0.5) return;
      canvas.drawRect(space, Paint()..color = color);
    }

    fill(colors.left, Rect.fromLTRB(0, 0, page.left, size.height));
    fill(colors.right, Rect.fromLTRB(page.right, 0, size.width, size.height));
    fill(colors.top, Rect.fromLTRB(0, 0, size.width, page.top));
    fill(colors.bottom, Rect.fromLTRB(0, page.bottom, size.width, size.height));
  }

  @override
  bool shouldRepaint(EdgePainter oldDelegate) =>
      oldDelegate.colors != colors ||
      oldDelegate.ratio != ratio ||
      oldDelegate.alignment != alignment;
}
