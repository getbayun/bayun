// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_downloads.dart';
import '../../fakes/fake_screen_settings_store.dart';
import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeServer server;
  late FakeDownloads downloads;
  setUp(() {
    server = FakeServer();
    downloads = FakeDownloads();
  });

  Future<void> start(WidgetTester tester, {String address = '/'}) async {
    final settings = FakeScreenSettingsStore();
    await settings.write('download_settings', jsonEncode({'new_chapters': 3}));
    await startApp(
      tester,
      connection: connectedToTavi,
      server: server,
      downloads: downloads,
      screenSettings: settings,
      address: address,
      size: const Size(400, 1000),
    );
  }

  Future<void> pull(WidgetTester tester) async {
    final finger = await tester.startGesture(const Offset(200, 200));
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, 50));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LoadingIndicator), findsOne);
    await finger.up();
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(LoadingIndicator), findsNothing);
  }

  for (final (address, asks) in [
    ('/', '/api/v1/series/letters'),
    ('/series/1', '/api/v1/series/1'),
  ]) {
    testWidgets('pulling $address loads it and looks for new chapters', (
      tester,
    ) async {
      await start(tester, address: address);
      int asked() =>
          server.requests.where((one) => one.url.path == asks).length;
      final before = asked();
      expect(before, greaterThan(0));
      expect(downloads.asked, ['plan a look']);
      await pull(tester);
      expect(asked(), greaterThan(before));
      expect(downloads.asked, ['plan a look', 'plan a look']);
    });
  }

  testWidgets('pulling without the server says so', (tester) async {
    await start(tester);
    server.isOnline = false;
    await pull(tester);
    expect(find.text('Try again'), findsOne);
  });
}
