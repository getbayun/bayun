// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/features/settings/licenses_screen.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:design/design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUp(() {
    LicenseRegistry.reset();
    LicenseRegistry.addLicense(
      () => Stream.fromIterable(const [
        LicenseEntryWithLineBreaks(['zebra', 'Apple'], 'First text'),
        LicenseEntryWithLineBreaks(['zebra'], 'Second text'),
      ]),
    );
  });
  tearDown(LicenseRegistry.reset);

  Future<void> start(
    WidgetTester tester, {
    Palette palette = Palette.light,
    String language = 'en',
    double text = 1,
  }) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      MaterialApp(
        theme: bayunTheme(palette),
        locale: Locale(language),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: LicensesScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists packages by name and opens their licenses', (
    tester,
  ) async {
    await start(tester);
    expect(
      tester.getTopLeft(find.text('Apple')).dy,
      lessThan(tester.getTopLeft(find.text('zebra')).dy),
    );
    expect(find.text('1 license'), findsOneWidget);
    expect(find.text('Second text'), findsNothing);

    await tester.tap(find.text('zebra'));
    await tester.pumpAndSettle();
    expect(find.text('First text'), findsOneWidget);
    expect(find.text('Second text'), findsOneWidget);
  });

  testWidgets('counts in Polish', (tester) async {
    await start(tester, language: 'pl');
    expect(find.text('2 licencje'), findsOneWidget);
  });

  for (final palette in Palette.values) {
    testWidgets('is accessible in the ${palette.name} theme', (tester) async {
      await start(tester, palette: palette);
      await tester.tap(find.text('zebra'));
      await tester.pumpAndSettle();
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    });
  }

  testWidgets('fits a phone at 200% text size', (tester) async {
    await start(tester, text: 2, language: 'pl');
    expect(tester.takeException(), isNull);
  });
}
