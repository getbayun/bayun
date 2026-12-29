// SPDX-License-Identifier: MPL-2.0

import 'package:material_ui/material_ui.dart';

/// The head of the cat from the logo in one colour, for places without a
/// picture. A screen reader doesn't hear it.
class CatMark extends StatelessWidget {
  /// Creates a mark.
  const new({required this.size, required this.color, super.key});

  /// Its width. It is a little higher.
  final double size;

  /// The colour. What is behind shows through the eyes.
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(size, size * _Cat.height / _Cat.width),
    painter: _Cat(color),
  );
}

class _Cat extends CustomPainter {
  const new(this.color);

  final Color color;

  // The part of the logo with the head.
  static const double width = 560;
  static const double height = 616;

  @override
  void paint(Canvas canvas, Size size) {
    final head = Path()
      ..moveTo(512, 232)
      ..cubicTo(474, 229, 446, 232, 420, 240)
      ..cubicTo(392, 176, 346, 118, 288, 78)
      ..cubicTo(250, 150, 232, 250, 244, 352)
      ..cubicTo(222, 420, 232, 500, 268, 556)
      ..cubicTo(318, 640, 420, 692, 512, 694)
      ..cubicTo(604, 692, 706, 640, 756, 556)
      ..cubicTo(792, 500, 802, 420, 780, 352)
      ..cubicTo(792, 250, 774, 150, 736, 78)
      ..cubicTo(678, 118, 632, 176, 604, 240)
      ..cubicTo(578, 232, 550, 229, 512, 232)
      ..close();
    final eye = Path()
      ..moveTo(-82, -16)
      ..cubicTo(-40, -62, 40, -56, 82, 12)
      ..cubicTo(34, 58, -46, 50, -82, -16)
      ..close();
    final pupil = Path()
      ..addOval(
        Rect.fromCenter(center: const Offset(0, -2), width: 38, height: 92),
      );
    final hole = Path.combine(PathOperation.difference, eye, pupil);
    final mirrored = hole.transform(Matrix4.diagonal3Values(-1, 1, 1).storage);
    // With this rule the direction of the mirrored eye doesn't matter.
    final cat = Path()
      ..fillType = PathFillType.evenOdd
      ..addPath(head, Offset.zero)
      ..addPath(hole, const Offset(386, 436))
      ..addPath(mirrored, const Offset(638, 436));
    canvas
      ..scale(size.width / width)
      ..translate(-(512 - width / 2), -78)
      ..drawPath(cat, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Cat oldDelegate) => color != oldDelegate.color;
}
