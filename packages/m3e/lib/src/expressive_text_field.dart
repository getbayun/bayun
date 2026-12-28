// Copyright 2020 The Android Open Source Project
// Copyright 2026 The Bayun contributors
// SPDX-License-Identifier: Apache-2.0
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//
// Changed from the original: a port to Flutter of the tonal colours and the
// rounded shape in TextFieldDefaults.kt of Compose Material 3. PROVENANCE.md
// has the exact version and README.md the differences.

import 'package:material_ui/material_ui.dart';

const _corner = Radius.circular(16);
const _connectedCorner = Radius.circular(4);

/// The filled text field of Material 3 Expressive, as a theme for the usual
/// `TextField` and `TextFormField`.
///
/// A field shouldn't set its own border, because that brings back the old look.
///
/// See <https://m3.material.io/components/text-fields/overview>.
InputDecorationThemeData expressiveTextFieldTheme(ColorScheme colors) {
  final label = WidgetStateTextStyle.resolveWith(
    (states) => TextStyle(
      color: states.contains(WidgetState.disabled)
          ? colors.onSurfaceVariant.withValues(alpha: 0.38)
          : !states.contains(WidgetState.error)
          ? colors.onSurfaceVariant
          // The error colour is too weak on the darker fill of a hovered field.
          : states.contains(WidgetState.hovered)
          ? colors.onErrorContainer
          : colors.error,
    ),
  );
  return InputDecorationThemeData(
    filled: true,
    fillColor: WidgetStateColor.resolveWith(
      (states) => states.contains(WidgetState.disabled)
          ? colors.surfaceContainer.withValues(alpha: 0.38)
          : states.contains(WidgetState.error)
          ? colors.errorContainer
          : colors.surfaceContainer,
    ),
    hoverColor: colors.onSurface.withValues(alpha: 0.08),
    labelStyle: label,
    floatingLabelStyle: label,
    helperStyle: WidgetStateTextStyle.resolveWith(
      (states) => TextStyle(
        color: states.contains(WidgetState.disabled)
            ? colors.onSurface.withValues(alpha: 0.38)
            : colors.onSurface,
      ),
    ),
    border: _border(colors, const BorderRadius.all(_corner)),
  );
}

InputBorder _border(ColorScheme colors, BorderRadius radius) =>
    WidgetStateInputBorder.resolveWith(
      (states) => _FieldBorder(
        radius,
        borderSide: states.contains(WidgetState.focused)
            ? BorderSide(
                width: 2,
                color: states.contains(WidgetState.error)
                    ? colors.error
                    : colors.primary,
              )
            : BorderSide.none,
      ),
    );

/// A few text fields that belong together, such as a login and a password,
/// almost touching. Material advises at most three.
class ConnectedTextFields extends StatelessWidget {
  /// Connects [children] from top to bottom.
  const new({required this.children, super.key});

  /// The fields, each a `TextField` or a widget with one inside.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = InputDecorationTheme.of(context);
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 2,
      children: [
        for (final (index, child) in children.indexed)
          InputDecorationTheme(
            data: theme.copyWith(
              border: _border(
                colors,
                BorderRadius.vertical(
                  top: index == 0 ? _corner : _connectedCorner,
                  bottom: index == children.length - 1
                      ? _corner
                      : _connectedCorner,
                ),
              ),
            ),
            child: child,
          ),
      ],
    );
  }
}

/// The shape of a filled field, with a line all around it.
///
/// `OutlineInputBorder` would move the label onto the line, and
/// `UnderlineInputBorder` draws the line only at the bottom.
class _FieldBorder extends InputBorder {
  const new(this.radius, {super.borderSide});

  new lerp(_FieldBorder a, _FieldBorder b, double t)
    : this(
        BorderRadius.lerp(a.radius, b.radius, t)!,
        borderSide: BorderSide.lerp(a.borderSide, b.borderSide, t),
      );

  final BorderRadius radius;

  @override
  bool get isOutline => false;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  _FieldBorder copyWith({BorderSide? borderSide}) =>
      _FieldBorder(radius, borderSide: borderSide ?? this.borderSide);

  @override
  _FieldBorder scale(double t) =>
      _FieldBorder(radius * t, borderSide: borderSide.scale(t));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(radius.toRRect(rect).deflate(borderSide.width));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(radius.toRRect(rect));

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is _FieldBorder ? _FieldBorder.lerp(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is _FieldBorder ? _FieldBorder.lerp(this, b, t) : super.lerpTo(b, t);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) {
    if (borderSide.style == BorderStyle.none) return;
    canvas.drawRRect(
      radius.toRRect(rect).deflate(borderSide.width / 2),
      borderSide.toPaint(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _FieldBorder &&
      other.radius == radius &&
      other.borderSide == borderSide;

  @override
  int get hashCode => Object.hash(radius, borderSide);
}
