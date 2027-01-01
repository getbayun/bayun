// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/downloads.dart';
import 'package:bayun/features/settings/licenses_screen.dart';
import 'package:bayun/routes.dart';
import 'package:design/design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../fakes/start_app.dart';

void main() {
  Future<void> start(
    WidgetTester tester, {
    String language = 'en',
    Palette palette = Palette.light,
    double text = 1,
    Size size = const Size(360, 640),
    String address = '/',
  }) => startApp(
    tester,
    connection: connectedToTavi,
    language: language,
    palette: palette,
    text: text,
    size: size,
    address: address,
  );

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

  testWidgets('back from the licenses leads to the settings', (tester) async {
    await start(tester, address: '/settings');
    await tester.tap(find.text('Open source licenses'));
    // The loading indicator never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LicensesScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LicensesScreen), findsNothing);
    expect(heading('Settings'), findsOneWidget);
  });

  testWidgets('the first row stands level with the menu of the rail', (
    tester,
  ) async {
    const size = Size(1280, 800);
    Rect at(Finder finder) => tester.getRect(finder);
    final menu = find.byIcon(Icons.menu);
    for (final (address, title) in [
      (Routes.library, 'Library'),
      (Routes.settings, 'Settings'),
    ]) {
      await startApp(
        tester,
        connection: connectedToTavi,
        address: address,
        size: size,
      );
      expect(at(heading(title)).center.dy, at(menu).center.dy);
    }
    for (final (address, title) in [
      (Routes.addDevice, 'Connect a device'),
      (Routes.licenses, 'Open source licenses'),
    ]) {
      await startApp(
        tester,
        connection: connectedToTavi,
        address: address,
        size: size,
      );
      final arrow = at(find.byType(BackButtonIcon));
      expect(arrow.center.dy, at(menu).center.dy);
      expect(at(heading(title)).left, arrow.left);
    }
  });

  testWidgets('a tapped notification opens its place', (tester) async {
    final taps = StreamController<Uri>();
    addTearDown(taps.close);
    await startApp(
      tester,
      connection: connectedToTavi,
      overrides: [
        queueTransferProvider.overrideWithValue((
          run: () {},
          channelName: () => '',
          taps: () => taps.stream,
        )),
      ],
    );
    expect(heading('Library'), findsOneWidget);
    taps.add(Uri(path: Routes.settings));
    await tester.pumpAndSettle();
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

  for (final (name, size) in [
    ('bar', const Size(360, 640)),
    ('rail', const Size(1280, 720)),
  ]) {
    testWidgets('Tab reaches the $name from every place', (tester) async {
      await start(tester, size: size);
      for (final (place, address) in [
        ('Settings', Routes.settings),
        ('Library', Routes.library),
      ]) {
        final center = tester.getCenter(find.text(place).last);
        var reached = false;
        for (var i = 0; i < 20 && !reached; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          // A cover scrolls into view first.
          await tester.pumpAndSettle();
          final focus = FocusManager.instance.primaryFocus!;
          reached = focus is! FocusScopeNode && focus.rect.contains(center);
        }
        expect(reached, isTrue, reason: place);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        // Not the heading, because the library stays where it was scrolled to.
        expect(addressOf(tester), address);
      }
    });
  }

  testWidgets('Tab goes through the rail and then through the place', (
    tester,
  ) async {
    await start(tester, size: const Size(1280, 720), address: '/settings');
    final stops = [
      find.byIcon(Icons.menu),
      find.text('Library'),
      find.byIcon(Icons.settings),
      find.text('Connect a device'),
    ].map(tester.getCenter).toList();
    final order = <int>[];
    // Twice as many as there are, so that a whole round is in it.
    for (var i = 0; i < 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focus = FocusManager.instance.primaryFocus!.rect;
      order.add(stops.indexWhere(focus.contains));
    }
    final first = order.indexOf(0);
    expect(order.sublist(first, first + 4), [0, 1, 2, 3]);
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
