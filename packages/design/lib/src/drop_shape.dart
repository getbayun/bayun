// SPDX-License-Identifier: MPL-2.0

import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// The outline of a bubble shaped like a drop: its tip points at a [place]
/// along something, such as a strip of letters or a slider.
///
/// The bubble stands beside that thing, moved by [startOf], so that it stays
/// whole at both ends.
@immutable
class DropShape extends ShapeBorder {
  /// Creates a shape.
  const new({
    required this.place,
    required this.length,
    this.side = AxisDirection.right,
    this.radius = double.infinity,
  });

  /// How far from the top or the left the tip points.
  final double place;

  /// How long the thing is along which the bubble moves.
  final double length;

  /// Where the tip is.
  final AxisDirection side;

  /// Of the corners. By default the ends are half circles.
  final double radius;

  /// How far the tip sticks out.
  static const double tip = 14;

  /// The largest radius of the round part that the tip grows out of.
  static const double _drop = 28;

  /// How much of both sides of the tip is rounded.
  static const double _tipRounding = 5;

  /// The top or left side of a bubble that takes [size] of the [length].
  static double startOf(double place, double size, double length) =>
      (place - size / 2).clamp(0, max(0, length - size));

  @override
  EdgeInsetsGeometry get dimensions => switch (side) {
    AxisDirection.right => const EdgeInsets.only(right: tip),
    AxisDirection.left => const EdgeInsets.only(left: tip),
    AxisDirection.down => const EdgeInsets.only(bottom: tip),
    AxisDirection.up => const EdgeInsets.only(top: tip),
  };

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    // Drawn with the tip on the right, from the top left corner.
    final isLying = axisDirectionToAxis(side) == Axis.horizontal;
    final width = isLying ? rect.width : rect.height;
    final height = isLying ? rect.height : rect.width;
    final point = Offset(width, place - startOf(place, height, length));
    final round = min(_drop, min(height, width - tip) / 2);
    final center = Offset(
      width - tip - round,
      point.dy.clamp(round, height - round),
    );
    // Lines from the tip touch the round part without a bend.
    final toTip = point - center;
    final spread = acos(round / toTip.distance);
    final above = toTip.direction - spread;
    final below = toTip.direction + spread;
    Offset beside(double angle) {
      final line = center + Offset.fromDirection(angle, round) - point;
      return point + line / line.distance * _tipRounding;
    }

    final upper = beside(above);
    final lower = beside(below);
    final drop = Path()
      ..arcTo(
        Rect.fromCircle(center: center, radius: round),
        below,
        2 * (pi - spread),
        true,
      )
      ..lineTo(upper.dx, upper.dy)
      ..quadraticBezierTo(point.dx, point.dy, lower.dx, lower.dy)
      ..close();
    final body = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 0, width - tip, height),
          Radius.circular(min(radius, min(height, width - tip) / 2)),
        ),
      );
    final path = Path.combine(PathOperation.union, body, drop);
    final Rect(:left, top: up, :right, bottom: down) = rect;
    // The numbers of a matrix go column by column.
    return path.transform(
      Float64List.fromList(switch (side) {
        AxisDirection.right => [
          1,
          0,
          0,
          0,
          0,
          1,
          0,
          0,
          0,
          0,
          1,
          0,
          left,
          up,
          0,
          1,
        ],
        AxisDirection.left => [
          -1,
          0,
          0,
          0,
          0,
          1,
          0,
          0,
          0,
          0,
          1,
          0,
          right,
          up,
          0,
          1,
        ],
        AxisDirection.down => [
          0,
          1,
          0,
          0,
          1,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
          left,
          up,
          0,
          1,
        ],
        AxisDirection.up => [
          0,
          -1,
          0,
          0,
          1,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
          left,
          down,
          0,
          1,
        ],
      }),
    );
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => DropShape(
    place: place * t,
    length: length * t,
    side: side,
    radius: radius * t,
  );

  @override
  bool operator ==(Object other) =>
      other is DropShape &&
      other.place == place &&
      other.length == length &&
      other.side == side &&
      other.radius == radius;

  @override
  int get hashCode => Object.hash(place, length, side, radius);
}
