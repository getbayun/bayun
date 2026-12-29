// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/features/reader/page_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String layOut(
    int count, {
    bool isPaired = true,
    bool isFirstAlone = true,
    Set<int> wide = const {},
  }) => layOutPages(
    count,
    isPaired: isPaired,
    isFirstAlone: isFirstAlone,
    isWide: wide.contains,
  ).map((screen) => screen.join('+')).join(' ');

  test('the first page and one without a pair stand alone', () {
    expect(layOut(5), '0 1+2 3+4');
    expect(layOut(4), '0 1+2 3');
    expect(layOut(4, isFirstAlone: false), '0+1 2+3');
    expect(layOut(1), '0');
    expect(layOut(0), '');
  });

  test('a wide page stands alone and new pairs begin after it', () {
    expect(layOut(8, wide: {3}), '0 1+2 3 4+5 6+7');
    expect(layOut(8, wide: {4}), '0 1+2 3 4 5+6 7');
    expect(layOut(4, isFirstAlone: false, wide: {0}), '0 1+2 3');
  });

  test('a narrow screen shows one page at a time', () {
    expect(layOut(3, isPaired: false, wide: {1}), '0 1 2');
  });
}
