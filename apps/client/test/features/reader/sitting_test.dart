// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/features/reader/reader_controller.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final evening = DateTime.utc(2026, 12, 29, 20);
  DateTime at(int minutes) => evening.add(Duration(minutes: minutes));
  T when<T>(int minutes, T Function() act) =>
      withClock(Clock.fixed(at(minutes)), act);

  test('a long break ends a session and the next turn begins another', () {
    final sitting = when(0, () => Sitting(3));
    expect(when(4, () => sitting.moveTo(4)), isNull);
    expect(when(20, () => sitting.moveTo(5)), (
      startedAt: at(0),
      endedAt: at(4),
      firstPage: 3,
      lastPage: 4,
    ));
    expect(when(22, () => sitting.moveTo(6)), isNull);
    expect(when(24, sitting.end), (
      startedAt: at(20),
      endedAt: at(24),
      firstPage: 4,
      lastPage: 6,
    ));
    expect(when(25, sitting.end), isNull);
  });

  test('a comic left open counts only until the last turn', () {
    final sitting = when(0, () => Sitting(0));
    when(2, () => sitting.moveTo(1));
    expect(when(90, sitting.end)!.endedAt, at(2));
  });

  test('a look without turning a page is no session', () {
    expect(when(3, when(0, () => Sitting(0)).end), isNull);
  });
}
