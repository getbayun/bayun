// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/full_screen.dart';
import 'package:bayun/data/screen_settings.dart';
import 'package:bayun/features/reader/reader_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_full_screen.dart';
import '../../fakes/fake_screen_settings_store.dart';
import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeServer server;
  late FakeFullScreen browser;
  setUp(() {
    server = FakeServer();
    browser = FakeFullScreen();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 100 && tester.binding.hasScheduledFrame; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> start(
    WidgetTester tester, {
    bool isAlways = false,
    bool isAllowed = true,
  }) async {
    final store = FakeScreenSettingsStore();
    final connection = connectedToTavi;
    store.values['screen_settings ${connection.server} '
            '${connection.profileId}'] =
        '{"is_full_screen": $isAlways}';
    await startApp(
      tester,
      settles: false,
      connection: connection,
      server: server,
      screenSettings: store,
      address: '/series/1/read/12',
      size: const Size(400, 800),
      overrides: [
        fullScreenApiProvider.overrideWithValue(isAllowed ? browser : null),
      ],
    );
    await settle(tester);
  }

  Future<void> tapAt(WidgetTester tester, double share) async {
    final size = tester.getSize(find.byType(ReaderScreen));
    await tester.tapAt(Offset(size.width * share, size.height / 2));
    await settle(tester);
  }

  Future<void> press(WidgetTester tester, String button) async {
    await tester.tap(find.byTooltip(button));
    await settle(tester);
  }

  testWidgets('the button turns it on and off', (tester) async {
    await start(tester);
    await tapAt(tester, 0.9);
    expect(browser.isOn, isFalse);
    await tapAt(tester, 0.5);
    await press(tester, 'Full screen');
    expect(browser.isOn, isTrue);
    await press(tester, 'Leave full screen');
    expect(browser.isOn, isFalse);
    expect(find.byTooltip('Full screen'), findsOne);
  });

  testWidgets('closing the reader ends it', (tester) async {
    await start(tester);
    await press(tester, 'Full screen');
    await press(tester, 'Close the reader');
    expect(find.byType(ReaderScreen), findsNothing);
    expect(browser.isOn, isFalse);
  });

  testWidgets('the setting starts it once in a comic', (tester) async {
    server.library.put(Uri.parse('/api/v1/renditions/12/progress'), {
      'position': {'type': 'page', 'index': 38},
    });
    await start(tester, isAlways: true);
    expect(browser.isOn, isFalse);
    await tapAt(tester, 0.9);
    expect(browser.isOn, isTrue);

    // Someone pressed Escape, and the browser left.
    browser.turn(isOn: false);
    await settle(tester);
    await tapAt(tester, 0.9);
    expect(find.text('The end'), findsOne);
    expect(browser.isOn, isFalse);

    await tapAt(tester, 0.95);
    expect(addressOf(tester), '/series/1/read/13');
    expect(browser.isOn, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(browser.isOn, isTrue);
  });

  testWidgets('it stays on in the next volume', (tester) async {
    server.library.put(Uri.parse('/api/v1/renditions/12/progress'), {
      'position': {'type': 'page', 'index': 38},
    });
    await start(tester);
    await press(tester, 'Full screen');
    for (var i = 0; i < 3; i++) {
      await tapAt(tester, 0.95);
    }
    expect(addressOf(tester), '/series/1/read/13');
    expect(browser.isOn, isTrue);
  });

  testWidgets('Escape does not start it', (tester) async {
    await start(tester, isAlways: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(browser.isOn, isFalse);
  });

  testWidgets('choosing the setting starts it', (tester) async {
    await start(tester);
    await press(tester, 'Reader settings');
    final label = find.text('Always full screen');
    await tester.scrollUntilVisible(
      label,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('Yes').last);
    await tester.tap(find.text('Yes').last);
    await settle(tester);
    expect(browser.isOn, isTrue);
  });

  testWidgets('without it there is no button or setting', (tester) async {
    await start(tester, isAllowed: false, isAlways: true);
    expect(find.byTooltip('Full screen'), findsNothing);
    await tapAt(tester, 0.9);
    await tapAt(tester, 0.5);
    await press(tester, 'Reader settings');
    expect(find.text('Always full screen'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('the setting is saved', () {
    const settings = ScreenSettings(isFullScreen: true);
    expect(ScreenSettings.fromJson(settings.toJson()).isFullScreen, isTrue);
    expect(ScreenSettings.fromJson(const {}).isFullScreen, isFalse);
  });
}
