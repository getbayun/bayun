// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/app/app.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/cover_files.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/flavor.dart';
import 'package:bayun/data/progress.dart';
import 'package:bayun/data/screen_settings.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/data/updates.dart';
import 'package:bayun/data/waiting_store.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:design/design.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_screen_settings_store.dart';
import 'fake_server.dart';
import 'fake_updates.dart';

final connectedToTavi = Connection(
  server: Uri.parse('https://bayun.example.org'),
  token: 'secret',
  deviceId: '7',
  profileId: '1',
  profileName: 'Tavi',
);

/// Starts the whole app. Without [connection] it isn't connected. A screen that
/// waits for pictures doesn't settle on its own. Without [downloads] it is like
/// in a browser.
Future<void> startApp(
  WidgetTester tester, {
  Connection? connection,
  FakeServer? server,
  Uri? ownServer,
  String language = 'en',
  Palette palette = Palette.light,
  double text = 1,
  Size size = const Size(360, 640),
  String address = '/',
  FakeUpdates? updates,
  bool isDev = false,
  FakeScreenSettingsStore? screenSettings,
  bool settles = true,
  WaitingStore? waiting,
  DownloadRepository? downloads,
  List<Override> overrides = const [],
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
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        savedConnectionProvider.overrideWithValue(connection),
        connectionStoreProvider.overrideWithValue(FakeConnectionStore()),
        screenSettingsStoreProvider.overrideWithValue(
          screenSettings ?? FakeScreenSettingsStore(),
        ),
        waitingStoreProvider.overrideWithValue(waiting ?? MemoryWaitingStore()),
        downloadRepositoryProvider.overrideWithValue(downloads),
        coverFilesProvider.overrideWithValue(null),
        planSendingProvider.overrideWithValue(({required isOn}) async {}),
        httpClientProvider.overrideWithValue((server ?? FakeServer()).client),
        isDevProvider.overrideWithValue(isDev),
        ownServerProvider.overrideWithValue(ownServer),
        appInstallerProvider.overrideWithValue(updates?.installer),
        if (updates != null) ...[
          updateStoreProvider.overrideWithValue(updates.store),
          downloadProvider.overrideWithValue(updates.download),
        ],
        ...overrides,
      ],
      child: const BayunApp(),
    ),
  );
  if (settles) await tester.pumpAndSettle();
}

/// The main heading of a screen, not the same name in the navigation.
Finder heading(String text) => find.widgetWithText(ScreenHeading, text);

/// The address of the open screen.
String addressOf(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .routerDelegate
        .currentConfiguration
        .uri
        .toString();
