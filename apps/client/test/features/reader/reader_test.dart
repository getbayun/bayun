// SPDX-License-Identifier: MPL-2.0

import 'dart:math';

import 'package:bayun/features/reader/fixed_pages.dart';
import 'package:design/design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeServer server;
  setUp(() {
    server = FakeServer();
    imageCache
      ..clear()
      ..clearLiveImages();
  });

  /// Waits also for pictures, which don't come in the time of a test.
  Future<void> settle(WidgetTester tester, {int first = 0}) async {
    await tester.pump(Duration(milliseconds: first));
    for (var i = 0; i < 100 && tester.binding.hasScheduledFrame; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> start(
    WidgetTester tester, {
    String address = '/series/1/read/13',
    String language = 'en',
    double text = 1,
    Size size = const Size(360, 640),
  }) async {
    await startApp(
      tester,
      settles: false,
      connection: connectedToTavi,
      server: server,
      address: address,
      language: language,
      text: text,
      size: size,
    );
    await settle(tester);
  }

  /// The pages on the screen, counted from 1.
  List<int> pages(WidgetTester tester) {
    final FixedPages(:screens, :screen) = tester.widget(
      find.byType(FixedPages),
    );
    return [for (final page in screens[screen]) page + 1];
  }

  /// The page that is open, counted from 1.
  int page(WidgetTester tester) => pages(tester).single;

  Future<void> tapAt(WidgetTester tester, double share) async {
    final size = tester.getSize(find.byType(FixedPages));
    await tester.tapAt(Offset(size.width * share, size.height / 2));
    await settle(tester, first: 400);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester);
  }

  List<int> sentPages() => [
    for (final place in server.library.places)
      (place['position']! as Map<String, Object?>)['index']! as int,
  ];

  Future<void> close(WidgetTester tester) async {
    if (find.byType(Slider).evaluate().isEmpty) {
      await press(tester, LogicalKeyboardKey.enter);
    }
    await tester.tap(find.byTooltip('Close the reader'));
    await settle(tester);
  }

  testWidgets('opens from a series at the last place', (tester) async {
    await start(tester, address: '/series/1?q=sen', size: const Size(800, 900));
    await tester.tap(find.text('Volume 2'));
    await settle(tester);
    expect(addressOf(tester), '/series/1/read/12?q=sen');
    expect(find.text('Senvar'), findsOneWidget);
    expect(find.text('Volume 2'), findsOneWidget);
    expect(find.text('Page 12 of 40'), findsOneWidget);
    expect(find.byType(MainNavigation), findsNothing);

    await close(tester);
    expect(addressOf(tester), '/series/1?q=sen');
  });

  for (final address in ['/', '/series/1', '/read/12']) {
    testWidgets('gives the title of the window back, $address', (tester) async {
      final titles = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemChrome.setApplicationSwitcherDescription') {
            final description = call.arguments as Map<Object?, Object?>;
            titles.add(description['label']);
          }
          return null;
        },
      );
      await start(tester, address: address, size: const Size(800, 900));
      if (!address.contains('read')) {
        final volume = address == '/' ? find.text('Senvar') : null;
        await tester.tap((volume ?? find.text('Volume 2')).first);
        await settle(tester);
      }
      expect(titles.last, 'Senvar, Volume 2 · Bayun');
      await close(tester);
      expect(titles.last, 'Library · Bayun');
    });
  }

  testWidgets('starts a finished comic from its first page', (tester) async {
    await start(tester, address: '/read/11');
    expect(page(tester), 1);
  });

  testWidgets('taps on the sides turn pages and hide the menu', (tester) async {
    await start(tester);
    await tapAt(tester, 0.9);
    expect(page(tester), 2);
    expect(find.byType(Slider), findsNothing);
    await tapAt(tester, 0.1);
    expect(page(tester), 1);
    await tapAt(tester, 0.1);
    expect(page(tester), 1);
    await tapAt(tester, 0.5);
    expect(find.byType(Slider), findsOneWidget);
    await tapAt(tester, 0.5);
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('from right to left everything is reversed', (tester) async {
    server.library.isRightToLeft = true;
    await start(tester);
    await tapAt(tester, 0.1);
    expect(page(tester), 2);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(page(tester), 3);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(page(tester), 2);
    await tester.drag(find.byType(FixedPages), const Offset(200, 0));
    await settle(tester);
    expect(page(tester), 3);
    await tapAt(tester, 0.5);
    final slider = tester.getRect(find.byType(Slider));
    await tester.tapAt(slider.centerLeft + const Offset(30, 0));
    await settle(tester);
    expect(page(tester), greaterThan(35));
  });

  testWidgets('swipes turn pages and a short one comes back', (tester) async {
    await start(tester);
    await tester.drag(find.byType(FixedPages), const Offset(-200, 0));
    await settle(tester);
    expect(page(tester), 2);
    await tester.timedDrag(
      find.byType(FixedPages),
      const Offset(-60, 0),
      const Duration(seconds: 1),
    );
    await settle(tester);
    expect(page(tester), 2);
    await tester.drag(find.byType(FixedPages), const Offset(200, 0));
    await settle(tester);
    expect(page(tester), 1);
    // A quick one can be short.
    await tester.fling(find.byType(FixedPages), const Offset(-60, 0), 1000);
    await settle(tester);
    expect(page(tester), 2);
    // A slow finger holds the page where it is.
    await tester.timedDrag(
      find.byType(FixedPages),
      const Offset(-200, 0),
      const Duration(seconds: 3),
    );
    await settle(tester);
    expect(page(tester), 3);
  });

  testWidgets('two fingers and a double tap zoom without a turn', (
    tester,
  ) async {
    await start(tester);
    double zoom() => [
      for (final widget in tester.widgetList<Transform>(
        find.descendant(
          of: find.byType(FixedPages),
          matching: find.byType(Transform),
        ),
      ))
        widget.transform.getMaxScaleOnAxis(),
    ].reduce(max);
    final center = tester.getCenter(find.byType(FixedPages));
    final one = await tester.startGesture(center - const Offset(20, 0));
    final two = await tester.startGesture(center + const Offset(20, 0));
    await one.moveBy(const Offset(-60, 0));
    await two.moveBy(const Offset(60, 0));
    await tester.pump();
    await one.up();
    await two.up();
    await settle(tester);
    expect(zoom(), greaterThan(1.5));
    expect(page(tester), 1);

    // A closer page moves under one finger.
    await tester.drag(find.byType(FixedPages), const Offset(-100, 0));
    await settle(tester);
    expect(page(tester), 1);

    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await settle(tester, first: 400);
    expect(zoom(), 1);
    expect(find.byType(Slider), findsOneWidget);
  });

  testWidgets('keys lead everywhere', (tester) async {
    await start(tester, address: '/series/1', size: const Size(800, 900));
    await tester.tap(find.text('Volume 3'));
    await settle(tester);
    await press(tester, LogicalKeyboardKey.space);
    expect(page(tester), 2);
    await press(tester, LogicalKeyboardKey.pageDown);
    expect(page(tester), 3);
    await press(tester, LogicalKeyboardKey.pageUp);
    expect(page(tester), 2);
    await press(tester, LogicalKeyboardKey.end);
    expect(page(tester), 40);
    await press(tester, LogicalKeyboardKey.home);
    expect(page(tester), 1);

    await press(tester, LogicalKeyboardKey.enter);
    expect(find.byType(Slider), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byType(Slider), findsNothing);
    await press(tester, LogicalKeyboardKey.escape);
    expect(addressOf(tester), '/series/1');
  });

  testWidgets('Space presses the button of the menu that has the focus', (
    tester,
  ) async {
    await start(tester);
    await press(tester, LogicalKeyboardKey.tab);
    await press(tester, LogicalKeyboardKey.space);
    expect(find.byType(FixedPages), findsNothing);
    expect(addressOf(tester), '/series/1');
  });

  testWidgets('sends the place after a pause and a session at the end', (
    tester,
  ) async {
    await start(tester);
    await tapAt(tester, 0.9);
    await tapAt(tester, 0.9);
    expect(sentPages(), isEmpty);
    await tester.pump(const Duration(seconds: 2));
    expect(sentPages(), [2]);
    await tapAt(tester, 0.9);
    await close(tester);
    expect(sentPages(), [2, 3]);
    final session = server.library.sessions.single;
    expect(session['start_position'], {'type': 'page', 'index': 0});
    expect(session['end_position'], {'type': 'page', 'index': 3});
  });

  testWidgets('sends the place when the app goes to the background', (
    tester,
  ) async {
    await start(tester);
    await tapAt(tester, 0.9);
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pump();
    expect(sentPages(), [1]);
    expect(server.library.sessions, hasLength(1));
    [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
  });

  testWidgets('lists show the new place without loading everything', (
    tester,
  ) async {
    await start(tester, address: '/series/1', size: const Size(800, 900));
    await tester.tap(find.text('Volume 3'));
    await settle(tester);
    await tapAt(tester, 0.9);
    await close(tester);
    final tile = tester.widget<CoverTile>(
      find.widgetWithText(CoverTile, 'Volume 3'),
    );
    expect(tile.detail, 'Page 2 of 40');
  });

  testWidgets('keeps the place without a connection and tries again', (
    tester,
  ) async {
    await start(tester, address: '/series/1', size: const Size(800, 900));
    await tester.tap(find.text('Volume 3'));
    await settle(tester);
    server.isOnline = false;
    await tapAt(tester, 0.9);
    await close(tester);
    expect(sentPages(), isEmpty);

    // Opened again before the place got to the server.
    server.isOnline = true;
    await tester.tap(find.text('Volume 3'));
    await settle(tester);
    expect(page(tester), 2);
    await tester.pump(const Duration(seconds: 2));
    expect(sentPages(), isNotEmpty);
    expect(sentPages().toSet(), {1});
  });

  testWidgets('a finished comic stays read when it opens again', (
    tester,
  ) async {
    await start(tester, address: '/series/1', size: const Size(800, 900));
    await tester.tap(find.text('Volume 3'));
    await settle(tester);
    server.isOnline = false;
    await press(tester, LogicalKeyboardKey.end);
    await close(tester);
    server.isOnline = true;
    await tester.tap(find.text('Volume 3'));
    await settle(tester);
    expect(page(tester), 1);
    await tester.pump(const Duration(seconds: 2));
    expect(sentPages(), [39, 0]);
  });

  testWidgets('a quick look back does not hide that it was finished', (
    tester,
  ) async {
    await start(tester);
    await press(tester, LogicalKeyboardKey.end);
    await press(tester, LogicalKeyboardKey.pageUp);
    await tester.pump(const Duration(seconds: 2));
    expect(sentPages(), [39, 38]);
  });

  testWidgets('lists change also when nothing waits at the end', (
    tester,
  ) async {
    await start(tester, address: '/series/1', size: const Size(800, 900));
    await tester.tap(find.text('Volume 3'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 2));
    await close(tester);
    final tile = tester.widget<CoverTile>(
      find.widgetWithText(CoverTile, 'Volume 3'),
    );
    expect(tile.detail, 'Page 1 of 40');
  });

  testWidgets('a page smaller than the screen still turns', (tester) async {
    await start(tester);
    final center = tester.getCenter(find.byType(FixedPages));
    final one = await tester.startGesture(center - const Offset(100, 0));
    final two = await tester.startGesture(center + const Offset(100, 0));
    await one.moveBy(const Offset(30, 0));
    await two.moveBy(const Offset(-30, 0));
    await one.up();
    await two.up();
    await settle(tester);
    await tester.drag(find.byType(FixedPages), const Offset(-200, 0));
    await settle(tester);
    expect(page(tester), 2);
  });

  group('on a wide screen', () {
    const wide = Size(900, 600);

    testWidgets('pages stand in pairs', (tester) async {
      await start(tester, size: wide);
      expect(pages(tester), [1]);
      await tapAt(tester, 0.9);
      expect(pages(tester), [2, 3]);
      final images = tester
          .widgetList<RawImage>(find.byType(RawImage))
          .map((image) => image.alignment);
      expect(images, [Alignment.centerRight, Alignment.centerLeft]);
      await tester.drag(find.byType(FixedPages), const Offset(-500, 0));
      await settle(tester);
      expect(pages(tester), [4, 5]);
      await press(tester, LogicalKeyboardKey.enter);
      expect(find.text('Pages 4–5 of 40'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      // The later one is the place.
      expect(sentPages(), [4]);
      await press(tester, LogicalKeyboardKey.end);
      expect(pages(tester), [40]);
      await press(tester, LogicalKeyboardKey.pageUp);
      expect(pages(tester), [38, 39]);
    });

    testWidgets('from right to left the earlier page is on the right', (
      tester,
    ) async {
      server.library.isRightToLeft = true;
      await start(tester, size: wide);
      await tapAt(tester, 0.1);
      expect(pages(tester), [2, 3]);
      Finder at(int page) =>
          find.byWidgetPredicate((widget) => widget.key == ValueKey(page - 1));
      expect(
        tester.getCenter(at(2)).dx,
        greaterThan(tester.getCenter(at(3)).dx),
      );
    });

    testWidgets('a wide page stands alone', (tester) async {
      server.library
        ..widePages.add(2)
        ..measuredPages = 4;
      await start(tester, size: wide);
      await tapAt(tester, 0.9);
      expect(pages(tester), [2]);
      await tapAt(tester, 0.9);
      expect(pages(tester), [3]);
      await tapAt(tester, 0.9);
      expect(pages(tester), [4, 5]);
    });

    testWidgets('an image can say that a page is wide', (tester) async {
      server.library.widePages.addAll([2, 7]);
      await start(tester, size: wide);
      await tapAt(tester, 0.9);
      expect(pages(tester), [2]);
      await press(tester, LogicalKeyboardKey.end);
      await press(tester, LogicalKeyboardKey.home);
      expect(pages(tester), [1]);
    });

    testWidgets('a turn of the screen keeps the place', (tester) async {
      await start(tester, size: wide);
      await tapAt(tester, 0.9);
      await tapAt(tester, 0.9);
      expect(pages(tester), [4, 5]);
      tester.view.physicalSize = const Size(600, 900);
      await settle(tester);
      expect(pages(tester), [4]);
      final controller = tester
          .widget<PageView>(find.byType(PageView))
          .controller!;
      expect(controller.page, 3);
      tester.view.physicalSize = wide;
      await settle(tester);
      expect(pages(tester), [4, 5]);
      expect(controller.page, 2);
    });

    testWidgets('the slider goes page by page with keys', (tester) async {
      await start(tester, size: wide);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
      for (final expected in [
        [2, 3],
        [2, 3],
        [4, 5],
      ]) {
        await press(tester, LogicalKeyboardKey.arrowRight);
        expect(pages(tester), expected);
      }
    });
  });

  testWidgets('a broken page has a way to try again and to go on', (
    tester,
  ) async {
    server.library.broken.add('/renditions/13/pages/1');
    await start(tester);
    await tapAt(tester, 0.9);
    expect(find.text("This page can't be shown"), findsOneWidget);
    server.library.broken.clear();
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text("This page can't be shown"), findsNothing);
    expect(page(tester), 2);
    await tapAt(tester, 0.9);
    expect(page(tester), 3);
  });

  testWidgets('says that it has no reader for a format', (tester) async {
    server.library.hasFixedPages = false;
    await start(tester);
    expect(find.text("The app can't open this format yet"), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    expect(addressOf(tester), '/series/1');
    expect(server.library.places, isEmpty);
  });

  testWidgets('turns at once without animations', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await start(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pump();
    await tester.pump();
    final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
    expect(pages.page, 1);
  });

  for (final language in ['en', 'pl']) {
    testWidgets('fits large text and a screen reader, $language', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await start(tester, language: language, text: 2);
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      final next = find.semantics.byLabel(
        language == 'en' ? 'Next page' : 'Następna strona',
      );
      tester.semantics.tap(next);
      await settle(tester);
      expect(page(tester), 2);
      semantics.dispose();
    });
  }
}
