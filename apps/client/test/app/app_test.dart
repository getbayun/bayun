// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/app/app.dart';
import 'package:design/design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> start(
    WidgetTester tester, {
    String language = 'en',
    Palette palette = Palette.light,
    double text = 1,
    Size size = const Size(360, 640),
    String address = '/',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher
      ..localesTestValue = [Locale(language)]
      ..platformBrightnessTestValue = palette.brightness
      ..textScaleFactorTestValue = text
      ..defaultRouteNameTestValue = address;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(const BayunApp());
    await tester.pumpAndSettle();
  }

  Finder heading(String text) =>
      find.descendant(of: find.byType(ListView), matching: find.text(text));

  for (final palette in Palette.values) {
    testWidgets('every screen is accessible in the ${palette.name} theme', (
      tester,
    ) async {
      await start(tester, palette: palette);
      final theme = Theme.of(tester.element(heading('Library')));
      expect(theme.colorScheme.surface, palette.background);

      for (final place in ['Library', 'Settings']) {
        await tester.tap(find.text(place).last);
        await tester.pumpAndSettle();
        final semantics = tester.getSemantics(heading(place));
        expect(semantics.getSemanticsData().headingLevel, 1);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      }
    });
  }

  testWidgets('speaks Polish, also in the texts of Flutter', (tester) async {
    await start(tester, language: 'pl');
    expect(heading('Biblioteka'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Ustawienia').last).label,
      startsWith('Ustawienia\nKarta 2'),
    );
  });

  testWidgets('speaks English when it has no translation', (tester) async {
    await start(tester, language: 'ja');
    expect(heading('Library'), findsOneWidget);
  });

  testWidgets('opens the screen from the address', (tester) async {
    await start(tester, address: '/settings');
    expect(heading('Settings'), findsOneWidget);
  });

  testWidgets('opens the library when the address is wrong', (tester) async {
    await start(tester, address: '/no-such-screen');
    expect(heading('Library'), findsOneWidget);
  });

  testWidgets('licenses open over settings and back leads there', (
    tester,
  ) async {
    await start(tester, address: '/settings');
    await tester.tap(find.text('Open source licenses'));
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsNothing);
    expect(heading('Settings'), findsOneWidget);
  });

  testWidgets('sets the title of the window', (tester) async {
    final titles = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setApplicationSwitcherDescription') {
          final arguments = call.arguments as Map<Object?, Object?>;
          titles.add(arguments['label']! as String);
        }
        return null;
      },
    );
    await start(tester);
    expect(titles.last, 'Library · Bayun');
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    expect(titles.last, 'Settings · Bayun');
  });

  for (final language in ['en', 'pl']) {
    testWidgets('fits a phone at 200% text size in $language', (tester) async {
      await start(tester, language: language, text: 2, address: '/settings');
      expect(tester.takeException(), isNull);
      await start(tester, language: language, text: 2);
      expect(tester.takeException(), isNull);
    });
  }
}
