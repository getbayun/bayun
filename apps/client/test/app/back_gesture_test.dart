// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/features/downloads/downloads_screen.dart';
import 'package:bayun/features/library/library_screen.dart';
import 'package:bayun/features/library/series_screen.dart';
import 'package:bayun/features/reader/reader_screen.dart';
import 'package:bayun/features/settings/download_settings_screen.dart';
import 'package:bayun/routes.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../fakes/fake_downloads.dart';
import '../fakes/fake_server.dart';
import '../fakes/start_app.dart';

void main() {
  Future<GoRouter> start(WidgetTester tester) async {
    await startApp(
      tester,
      connection: connectedToTavi,
      server: FakeServer(),
      downloads: FakeDownloads(),
      size: const Size(400, 1000),
    );
    return GoRouter.of(tester.element(find.byType(LibraryScreen)));
  }

  Future<void> send(WidgetTester tester, String method, [Object? event]) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/backgesture',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, event)),
      (_) {},
    );
    await tester.pump();
  }

  /// The reader moves while a page is loading, so it never settles.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Slides a finger from the edge, as Android tells about it, and holds it.
  Future<void> holdBack(WidgetTester tester) async {
    Map<String, Object> at(double progress) => {
      'touchOffset': [progress * 100, 300.0],
      'progress': progress,
      'swipeEdge': 0,
    };
    await send(tester, 'startBackGesture', at(0));
    await send(tester, 'updateBackGestureProgress', at(0.5));
  }

  Future<void> swipeBack(WidgetTester tester, {bool stays = false}) async {
    await holdBack(tester);
    await send(tester, stays ? 'cancelBackGesture' : 'commitBackGesture');
    await settle(tester);
  }

  Finder shown(Type screen) => find.byType(screen).hitTestable();

  testWidgets('goes from the reader to the series, then to the library', (
    tester,
  ) async {
    final router = await start(tester);
    router.go(Routes.series('1'));
    await settle(tester);
    router.go('${Routes.series('1')}/read/12');
    await settle(tester);
    expect(shown(ReaderScreen), findsOne);

    await swipeBack(tester, stays: true);
    expect(shown(ReaderScreen), findsOne);
    await swipeBack(tester);
    expect(shown(SeriesScreen), findsOne);
    expect(router.state.uri.path, Routes.series('1'));
    await swipeBack(tester);
    expect(shown(LibraryScreen), findsOne);
    expect(router.state.uri.path, Routes.library);
  });

  testWidgets('covers the screen below while the finger is held', (
    tester,
  ) async {
    final router = await start(tester);
    router.go(Routes.series('1'));
    await settle(tester);
    await holdBack(tester);
    final moving = find.ancestor(
      of: find.byType(SeriesScreen),
      matching: find.byType(ClipRRect),
    );
    final surface = Theme.of(tester.element(find.byType(SeriesScreen)))
        .colorScheme
        .surface;
    expect(
      find.descendant(
        of: moving.first,
        matching: find.byWidgetPredicate(
          (widget) => widget is ColoredBox && widget.color == surface,
        ),
      ),
      findsOne,
    );
    await send(tester, 'cancelBackGesture');
    await settle(tester);
  });

  testWidgets('leaves the places that are not shown alone', (tester) async {
    final router = await start(tester);
    router.go(Routes.downloadSettings);
    await settle(tester);
    router.go(Routes.series('1'));
    await settle(tester);
    await swipeBack(tester);
    expect(shown(LibraryScreen), findsOne);

    await tester.tap(find.text('Downloads'));
    await settle(tester);
    expect(shown(DownloadsScreen), findsOne);
    await tester.tap(find.byTooltip('Download settings'));
    await settle(tester);
    expect(shown(DownloadSettingsScreen), findsOne);
  });
}
