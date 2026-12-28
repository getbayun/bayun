// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/app/app.dart';
import 'package:design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final palette in Palette.values) {
    testWidgets('follows the ${palette.name} theme of the system', (
      tester,
    ) async {
      tester.platformDispatcher.platformBrightnessTestValue =
          palette.brightness;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(const BayunApp());

      final theme = Theme.of(tester.element(find.text('Bayun')));
      expect(theme.colorScheme.surface, palette.background);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    });
  }

  testWidgets('fits a phone at 200% text size', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const BayunApp());
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('Bayun')).width, lessThan(360));
  });
}
