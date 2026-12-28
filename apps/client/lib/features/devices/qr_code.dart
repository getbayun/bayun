// SPDX-License-Identifier: MPL-2.0

import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';

/// Draws [data] as a QR code. Always dark on light, also in the dark theme,
/// because not every camera reads the opposite.
class QrCodeView extends StatelessWidget {
  const new({required this.data, required this.semanticsLabel, super.key});

  final String data;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticsLabel,
    image: true,
    child: AspectRatio(
      aspectRatio: 1,
      child: CustomPaint(painter: _QrPainter(data)),
    ),
  );
}

class _QrPainter extends CustomPainter {
  new(this.data);

  final String data;

  /// The standard asks for a light border of four modules.
  static const _border = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final image = QrImage(QrCode(payload: QrPayload.fromString(data)));
    final count = image.moduleCount;
    // Whole pixels, so that no thin lines show between the modules.
    final module = (size.shortestSide / (count + 2 * _border)).floorToDouble();
    final start = (size.shortestSide - module * count) / 2;
    canvas.drawRect(Offset.zero & size, Paint()..color = _light);
    final dark = Paint()
      ..color = _dark
      ..isAntiAlias = false;
    for (var row = 0; row < count; row++) {
      for (var column = 0; column < count; column++) {
        if (!image.isDark(row, column)) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            start + column * module,
            start + row * module,
            module,
            module,
          ),
          dark,
        );
      }
    }
  }

  static const _light = Color(0xFFFFFFFF);
  static const _dark = Color(0xFF000000);

  @override
  bool shouldRepaint(_QrPainter oldDelegate) => oldDelegate.data != data;
}
