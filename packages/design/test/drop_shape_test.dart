// SPDX-License-Identifier: MPL-2.0

import 'package:design/design.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const box = Rect.fromLTWH(10, 20, 100, 100);

  for (final side in AxisDirection.values) {
    test('the tip reaches the place, $side', () {
      final isLying = axisDirectionToAxis(side) == Axis.horizontal;
      for (final place in [120.0, 150.0, 180.0]) {
        // The bubble starts at 100 and is 100 long.
        final path = DropShape(
          place: place,
          length: 200,
          side: side,
          radius: 24,
        ).getOuterPath(box);
        final along = place - DropShape.startOf(place, 100, 200);
        Offset at(double depth) => switch (side) {
          AxisDirection.right => Offset(box.right - depth, box.top + along),
          AxisDirection.left => Offset(box.left + depth, box.top + along),
          AxisDirection.down => Offset(box.left + along, box.bottom - depth),
          AxisDirection.up => Offset(box.left + along, box.top + depth),
        };
        expect(path.contains(at(5)), isTrue, reason: '$place');
        expect(path.contains(at(-1)), isFalse, reason: '$place');
        final bounds = path.getBounds();
        expect(bounds.expandToInclude(box), box);
        expect(isLying ? bounds.height : bounds.width, closeTo(100, 0.1));
      }
    });
  }

  test('a bubble stays along the whole thing', () {
    expect(DropShape.startOf(5, 100, 200), 0);
    expect(DropShape.startOf(100, 100, 200), 50);
    expect(DropShape.startOf(195, 100, 200), 100);
    // There is no room for it.
    expect(DropShape.startOf(50, 100, 80), 0);
  });
}
