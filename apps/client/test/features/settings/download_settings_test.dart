// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:bayun/data/download_settings.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/new_chapters.dart';
import 'package:bayun/data/waiting_store.dart';
import 'package:design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_downloads.dart';
import '../../fakes/fake_screen_settings_store.dart';
import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeDownloads downloads;
  late FakeScreenSettingsStore store;
  late FakeServer server;
  setUp(() {
    downloads = FakeDownloads();
    store = FakeScreenSettingsStore();
    server = FakeServer();
  });

  Map<String, Object?> saved() =>
      jsonDecode(store.values['download_settings']!) as Map<String, Object?>;

  Future<void> start(
    WidgetTester tester, {
    String address = '/settings/downloads',
    Palette palette = Palette.light,
    String language = 'en',
    double text = 1,
    bool settles = true,
  }) => startApp(
    tester,
    connection: connectedToTavi,
    server: server,
    downloads: downloads,
    screenSettings: store,
    waiting: MemoryWaitingStore(),
    address: address,
    palette: palette,
    language: language,
    text: text,
    settles: settles,
    size: const Size(360, 1000),
  );

  testWidgets('the downloads and the settings lead there', (tester) async {
    await start(tester, address: '/downloads');
    await tester.tap(find.byTooltip('Download settings'));
    await tester.pumpAndSettle();
    expect(heading('Download settings'), findsOne);
    await start(tester, address: '/settings');
    await tester.tap(find.text('Download settings'));
    await tester.pumpAndSettle();
    expect(addressOf(tester), '/settings/downloads');
  });

  testWidgets('a browser does not have them', (tester) async {
    await startApp(tester, connection: connectedToTavi, address: '/settings');
    expect(find.text('Download settings'), findsNothing);
  });

  testWidgets('saves each choice', (tester) async {
    await start(tester);
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    // What the system already has must not wait for Wi-Fi any more.
    expect(downloads.asked, ['restart']);
    for (final (index, value) in ['5', '10', '2', '3'].indexed) {
      await tester.tap(
        find.descendant(
          of: find.byType(ConnectedButtons<int>).at(index),
          matching: find.text(value),
        ),
      );
      await tester.pumpAndSettle();
    }
    expect(saved(), {
      'is_wifi_only': false,
      'at_once': 5,
      'new_chapters': 10,
      'while_reading': 2,
      'delete_after': 3,
    });
    expect(downloads.asked, ['restart', 'plan a look']);
  });

  testWidgets('looks for new chapters once it is on', (tester) async {
    await start(tester);
    expect(find.text('Nothing comes by itself?'), findsNothing);
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(saved(), containsPair('new_chapters', DownloadSettings.all));
    expect(downloads.asked, ['plan a look']);
    expect(find.textContaining('Last looked: '), findsOne);
    await tester.tap(find.text('Nothing comes by itself?'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Open the system settings'));
    await tester.tap(find.text('Open the system settings'));
    expect(downloads.asked, ['plan a look', 'open settings']);
  });

  testWidgets('helps on its own when nothing runs in the background', (
    tester,
  ) async {
    store.values['download_settings'] = '{"new_chapters": 5}';
    final before = DateTime.now().toUtc().subtract(const Duration(days: 3));
    store.values['new_chapters'] = jsonEncode(
      LastLook(
        owner: '${connectedToTavi.server} ${connectedToTavi.profileId}',
        triedAt: before,
        at: before,
      ).toJson(),
    );
    await start(tester);
    expect(find.text('Open the system settings'), findsOne);
    expect(find.text('Help for your device'), findsOne);
  });

  group('in the reader', () {
    Future<void> settle(WidgetTester tester) async {
      await tester.pump(const Duration(milliseconds: 400));
      for (var i = 0; i < 100 && tester.binding.hasScheduledFrame; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    /// Reads volume 2, at [page] of 40, turns [turns] pages and closes it.
    Future<void> read(
      WidgetTester tester, {
      required int page,
      int turns = 1,
    }) async {
      server.library.put(Uri.parse('/api/v1/renditions/12/progress'), {
        'position': {'type': 'page', 'index': page - 1},
      });
      await start(tester, address: '/series/1/read/12', settles: false);
      await settle(tester);
      for (var i = 0; i < turns; i++) {
        await tester.tapAt(const Offset(350, 500));
        await settle(tester);
      }
      await tester.binding.handlePopRoute();
      await settle(tester);
    }

    setUp(() {
      downloads.list = [
        for (final id in [1, 2])
          fakeDownload(
            id,
            state: DownloadState.ready,
            thumbnails: DownloadState.ready,
            isRead: true,
          ),
      ];
    });

    testWidgets('nothing happens at the start', (tester) async {
      await read(tester, page: 39);
      expect(downloads.asked, isEmpty);
    });

    testWidgets('opening one brings the next ones', (tester) async {
      store.values['download_settings'] = '{"while_reading": 3}';
      await read(tester, page: 5);
      expect(downloads.asked, ['add 3 after 12']);
    });

    testWidgets('finishing one deletes the one before it', (tester) async {
      store.values['download_settings'] = '{"delete_after": 2}';
      await read(tester, page: 39);
      expect(downloads.asked, ['remove 1']);
    });

    testWidgets('closing one in the middle deletes nothing', (tester) async {
      store.values['download_settings'] = '{"delete_after": 1}';
      await read(tester, page: 5);
      expect(downloads.asked, isEmpty);
    });

    testWidgets('without the server nothing is deleted', (tester) async {
      store.values['download_settings'] = '{"delete_after": 1}';
      server.library.put(Uri.parse('/api/v1/renditions/12/progress'), {
        'position': {'type': 'page', 'index': 38},
      });
      await start(tester, address: '/series/1/read/12', settles: false);
      await settle(tester);
      server.isOnline = false;
      await tester.tapAt(const Offset(350, 500));
      await settle(tester);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(downloads.asked, isEmpty);
    });
  });

  for (final palette in [Palette.light, Palette.dark]) {
    for (final language in ['en', 'pl']) {
      testWidgets('is easy to use, ${palette.brightness} $language', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        store.values['download_settings'] = '{"new_chapters": 5}';
        await start(tester, text: 2, palette: palette, language: language);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await tester.scrollUntilVisible(find.byType(TextButton), 100);
        await tester.tap(find.byType(TextButton));
        await tester.pumpAndSettle();
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        expect(tester.takeException(), isNull);
        semantics.dispose();
      });
    }
  }
}
