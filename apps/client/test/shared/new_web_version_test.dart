// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/web_version.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../fakes/fake_server.dart';
import '../fakes/start_app.dart';

void main() {
  const text = 'There is a new version';
  late FakeServer server;
  late DateTime now;
  setUp(() {
    server = FakeServer()..webVersion = '"1"';
    now = DateTime(2026, 12, 29, 12);
  });

  Future<void> comeBack(WidgetTester tester, {required Duration after}) async {
    now = now.add(after);
    await withClock(Clock(() => now), () async {
      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.pumpAndSettle();
    });
  }

  Future<void> start(
    WidgetTester tester, {
    String address = '/',
    bool isBrowser = true,
    double textScale = 1,
    VoidCallback? onReload,
  }) => withClock(
    Clock(() => now),
    () => startApp(
      tester,
      connection: connectedToTavi,
      server: server,
      ownServer: isBrowser ? server.address : null,
      address: address,
      text: textScale,
      overrides: [reloadPageProvider.overrideWithValue(onReload ?? () {})],
    ),
  );

  int asked() =>
      server.requests.where((request) => request.method == 'HEAD').length;

  for (final address in ['/', '/settings']) {
    testWidgets('$address offers to load the new version', (tester) async {
      var reloads = 0;
      await start(tester, address: address, onReload: () => reloads++);
      expect(find.text(text), findsNothing);
      await comeBack(tester, after: const Duration(hours: 1));
      expect(find.text(text), findsNothing);

      server.webVersion = '"2"';
      await comeBack(tester, after: const Duration(hours: 1));
      expect(find.text(text), findsOneWidget);
      expect(reloads, 0);
      await tester.tap(find.text('Refresh'));
      expect(reloads, 1);
    });
  }

  testWidgets('it asks once in 15 minutes', (tester) async {
    await start(tester);
    expect(asked(), 1);
    await comeBack(tester, after: const Duration(minutes: 14));
    expect(asked(), 1);
    await comeBack(tester, after: const Duration(minutes: 1));
    expect(asked(), 2);
  });

  testWidgets('without an answer or a tag it says nothing', (tester) async {
    await start(tester);
    server.isOnline = false;
    await comeBack(tester, after: const Duration(hours: 1));
    server
      ..isOnline = true
      ..webVersion = null;
    await comeBack(tester, after: const Duration(hours: 1));
    expect(find.text(text), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only a browser asks', (tester) async {
    await start(tester, isBrowser: false);
    await comeBack(tester, after: const Duration(hours: 1));
    expect(asked(), 0);
  });

  testWidgets('it fits with large text and is easy to press', (tester) async {
    await start(tester, textScale: 2);
    server.webVersion = '"2"';
    await comeBack(tester, after: const Duration(hours: 1));
    expect(find.text(text), findsOneWidget);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    expect(tester.takeException(), isNull);
  });
}
