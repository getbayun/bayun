// SPDX-License-Identifier: MPL-2.0

import 'package:material_ui/material_ui.dart';

/// The colours of one theme. ADR-0030 has the table and the reasons.
enum Palette {
  /// The colours of the light theme.
  light(
    brightness: Brightness.light,
    background: Color(0xFFE4EBE7),
    surface: Color(0xFFF6FAF7),
    text: Color(0xFF0E2F2B),
    secondaryText: Color(0xFF3F5C55),
    button: Color(0xFF0E2F2B),
    buttonText: Color(0xFFF6FAF7),
    bookmark: Color(0xFFC8321F),
    editionEdges: Color(0xFF47645C),
  ),

  /// The colours of the dark theme.
  dark(
    brightness: Brightness.dark,
    background: Color(0xFF0A1A18),
    surface: Color(0xFF142B27),
    text: Color(0xFFE4EBE7),
    secondaryText: Color(0xFFC3D6CD),
    button: Color(0xFFBFD3C9),
    buttonText: Color(0xFF0E2F2B),
    bookmark: Color(0xFFE2523F),
    editionEdges: Color(0xFF8FA9A0),
  );

  new({
    required this.brightness,
    required this.background,
    required this.surface,
    required this.text,
    required this.secondaryText,
    required this.button,
    required this.buttonText,
    required this.bookmark,
    required this.editionEdges,
  });

  /// The colours of the current theme.
  static Palette of(BuildContext context) => values.singleWhere(
    (palette) => palette.brightness == Theme.of(context).brightness,
  );

  /// Whether these are the colours of the light or the dark theme.
  final Brightness brightness;

  /// Behind everything else.
  final Color background;

  /// Cards, sheets and bars that lie on the background.
  final Color surface;

  /// Text and icons.
  final Color text;

  /// Text that matters less, such as the number of volumes.
  final Color secondaryText;

  /// The main button on a screen.
  final Color button;

  /// Text on the main button.
  final Color buttonText;

  /// Progress, and nothing else. Too weak for text on the light background.
  final Color bookmark;

  /// The edges behind a cover that stand for more editions.
  final Color editionEdges;
}
