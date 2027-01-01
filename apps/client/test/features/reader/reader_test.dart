// SPDX-License-Identifier: MPL-2.0

import 'dart:math';

import 'package:bayun/features/reader/fixed_pages.dart';
import 'package:bayun/features/reader/page_image.dart';
import 'package:bayun/features/reader/page_strip.dart';
import 'package:bayun/features/reader/reader_screen.dart';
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
    final size = tester.getSize(find.byType(ReaderScreen));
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
    final pages = server.requests.where(
      (request) => request.url.path.contains('/pages/'),
    );
    expect(pages.map((request) => request.headers['X-Bayun-Formats']).toSet(), {
      'jpeg, png, webp, gif',
    });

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

  group('after the last page', () {
    void saved(String work, int page) =>
        server.library.put(Uri.parse('/api/v1/renditions/$work/progress'), {
          'position': {'type': 'page', 'index': page},
        });

    testWidgets('one more turn opens the next volume', (tester) async {
      saved('12', 38);
      await start(tester, address: '/series/1/read/12?q=sen');
      await tapAt(tester, 0.9);
      expect(page(tester), 40);
      expect(find.text('The end'), findsNothing);
      await tapAt(tester, 0.9);
      expect(find.text('The end'), findsOneWidget);
      expect(find.text('Next: Volume 3'), findsOneWidget);
      // And back.
      await tapAt(tester, 0.05);
      expect(page(tester), 40);
      await press(tester, LogicalKeyboardKey.pageDown);
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(addressOf(tester), '/series/1/read/13?q=sen');
      expect(find.text('Volume 3'), findsOneWidget);
      expect(page(tester), 1);
      expect(server.library.places.last['position'], {
        'type': 'page',
        'index': 39,
      });
    });

    testWidgets('swipes lead there, back and on', (tester) async {
      server.library.isRightToLeft = true;
      saved('12', 38);
      await start(tester, address: '/series/1/read/12');
      Future<void> swipe(double distance) async {
        await tester.fling(find.byType(FixedPages), Offset(distance, 0), 1000);
        await settle(tester);
      }

      await swipe(200);
      await swipe(200);
      expect(find.text('Next: Volume 3'), findsOneWidget);
      await swipe(-200);
      expect(page(tester), 40);
      await swipe(200);
      await swipe(200);
      expect(addressOf(tester), '/series/1/read/13');
    });

    testWidgets('the slider leads back', (tester) async {
      saved('12', 38);
      await start(tester, address: '/series/1/read/12');
      await tapAt(tester, 0.9);
      await tapAt(tester, 0.9);
      await press(tester, LogicalKeyboardKey.enter);
      // On the page and instead of its number.
      expect(find.text('The end'), findsNWidgets(2));
      await tester.tapAt(tester.getCenter(find.byType(Slider)));
      await settle(tester);
      expect(page(tester), closeTo(20, 1));
    });

    testWidgets('its buttons work before the page stops', (tester) async {
      saved('12', 38);
      await start(tester, address: '/series/1/read/12');
      await press(tester, LogicalKeyboardKey.pageDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final button = find.text('Read');
      final place = tester.getCenter(button);
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getCenter(button), isNot(place));
      await tester.tap(button);
      await settle(tester, first: 400);
      expect(addressOf(tester), '/series/1/read/13');
    });

    testWidgets('the last volume leads to its series', (tester) async {
      saved('13', 38);
      await start(tester, address: '/read/13');
      await tapAt(tester, 0.9);
      await tapAt(tester, 0.9);
      expect(find.text('Read'), findsNothing);
      await tester.tap(find.text('Back to the series'));
      await settle(tester);
      expect(addressOf(tester), '/series/1');
    });

    testWidgets('a comic without a series leads to the library', (
      tester,
    ) async {
      saved('31', 38);
      await start(tester, address: '/read/31');
      await tapAt(tester, 0.9);
      await tapAt(tester, 0.9);
      await tester.tap(find.text('Back to the library'));
      await settle(tester);
      expect(addressOf(tester), '/');
    });

    testWidgets('a strip ends with it too', (tester) async {
      server.library.isStrip = true;
      saved('12', 38);
      await start(tester, address: '/series/1/read/12');
      await tester.drag(find.byType(PageStrip), const Offset(0, -1500));
      await settle(tester);
      expect(find.text('Next: Volume 3'), findsOneWidget);
      await tapAt(tester, 0.05);
      expect(find.bySemanticsLabel('Page 40 of 40'), findsOneWidget);
      await tapAt(tester, 0.9);
      await tester.tap(find.text('Back to the series'));
      await settle(tester);
      expect(addressOf(tester), '/series/1');
      await tester.tap(find.text('Volume 2'));
      await settle(tester);
      await press(tester, LogicalKeyboardKey.end);
      await tapAt(tester, 0.9);
      await tapAt(tester, 0.9);
      expect(addressOf(tester), '/series/1/read/13');
    });

    for (final size in const [Size(360, 640), Size(800, 360)]) {
      testWidgets('it fits with large text, $size', (tester) async {
        saved('12', 38);
        await start(
          tester,
          address: '/series/1/read/12',
          text: 2,
          language: 'pl',
          size: size,
        );
        await press(tester, LogicalKeyboardKey.end);
        await press(tester, LogicalKeyboardKey.pageDown);
        expect(find.text('Dalej: Tom 3'), findsOneWidget);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        expect(tester.takeException(), isNull);
      });
    }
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

  testWidgets('every key counts, also before the next frame', (tester) async {
    await start(tester, size: const Size(800, 900));
    final first = page(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester);
    expect(page(tester), first + 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await settle(tester);
    expect(page(tester), first + 2);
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
      // The way back, the thumbnails, the settings, the page, then the slider.
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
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

  testWidgets('there is a way back after a jump', (tester) async {
    await start(tester);
    await tapAt(tester, 0.9);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.textContaining('Back to'), findsNothing);
    final slider = tester.getRect(find.byType(Slider));
    Future<void> slideTo(double share) async {
      await tester.tapAt(slider.centerLeft + Offset(slider.width * share, 0));
      await settle(tester);
    }

    await slideTo(0.5);
    await slideTo(0.8);
    expect(page(tester), greaterThan(25));
    await tester.tap(find.text('Back to page 2'));
    await settle(tester);
    expect(page(tester), 2);
    expect(find.textContaining('Back to'), findsNothing);

    // Someone who reads on there wanted the jump.
    await press(tester, LogicalKeyboardKey.end);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.text('Back to page 2'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.pageUp);
    }
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.textContaining('Back to'), findsNothing);
  });

  testWidgets('a number leads to its page', (tester) async {
    await start(tester);
    await tester.tap(find.text('Page 1 of 40'));
    await settle(tester);
    await tester.enterText(find.byType(TextFormField), '41');
    await tester.tap(find.text('Go'));
    await settle(tester);
    expect(find.text('Enter a number from 1 to 40'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '30');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.byType(TextFormField), findsNothing);
    expect(page(tester), 30);
    expect(find.text('Back to page 1'), findsOneWidget);
  });

  testWidgets('the slider has dots only when they fit', (tester) async {
    SliderTickMarkShape? dots() => tester
        .widget<SliderTheme>(
          find
              .ancestor(
                of: find.byType(Slider),
                matching: find.byType(SliderTheme),
              )
              .first,
        )
        .data
        .tickMarkShape;

    // The comic has 40 pages.
    await start(tester);
    expect(dots(), SliderTickMarkShape.noTickMark);
    tester.view.physicalSize = const Size(900, 600);
    await settle(tester);
    expect(dots(), isNot(SliderTickMarkShape.noTickMark));
  });

  group('a strip', () {
    setUp(() => server.library.isStrip = true);

    void saved(int page) =>
        server.library.put(Uri.parse('/api/v1/renditions/13/progress'), {
          'position': {'type': 'page', 'index': page},
        });

    int middle(WidgetTester tester) =>
        tester.widget<PageStrip>(find.byType(PageStrip)).page + 1;

    ScrollPosition position(WidgetTester tester) =>
        tester.state<ScrollableState>(find.byType(Scrollable)).position;

    double topOf(WidgetTester tester, int page) => tester
        .getTopLeft(
          find.byWidgetPredicate(
            (widget) => widget is PageImage && widget.key == ValueKey(page - 1),
            skipOffstage: false,
          ),
        )
        .dy;

    testWidgets('scrolls without gaps and saves the page in the middle', (
      tester,
    ) async {
      // The pages are as wide as the screen, so each is 900 high.
      await start(tester, size: const Size(600, 900));
      expect(middle(tester), 1);
      expect(topOf(tester, 2), 900);
      await tester.drag(find.byType(PageStrip), const Offset(0, -500));
      await settle(tester);
      expect(middle(tester), 2);
      await tester.pump(const Duration(seconds: 2));
      expect(sentPages(), [1]);
    });

    testWidgets('a tap moves by a little less than a screen', (tester) async {
      server.library.isRightToLeft = true;
      await start(tester, size: const Size(600, 900));
      await tapAt(tester, 0.8);
      expect(position(tester).pixels, 0.85 * 900);
      await tapAt(tester, 0.1);
      expect(position(tester).pixels, 0);
      await tapAt(tester, 0.1);
      expect(position(tester).pixels, 0);
      expect(middle(tester), 1);
    });

    testWidgets('jumps to both ends and grows in both directions', (
      tester,
    ) async {
      await start(tester, size: const Size(600, 900));
      await press(tester, LogicalKeyboardKey.end);
      expect(middle(tester), 40);
      expect(topOf(tester, 40), 0);
      await tapAt(tester, 0.1);
      expect(topOf(tester, 40), 0.85 * 900);
      expect(middle(tester), 39);
      await press(tester, LogicalKeyboardKey.home);
      expect(middle(tester), 1);
      expect(topOf(tester, 1), 0);
    });

    testWidgets('opens at the last place', (tester) async {
      saved(9);
      await start(tester, size: const Size(600, 900));
      expect(middle(tester), 10);
      expect(topOf(tester, 10), 0);
    });

    testWidgets('a page before the place that gets its height moves nothing', (
      tester,
    ) async {
      server.library.widePages.addAll({7, 8, 12});
      saved(9);
      await start(tester, size: const Size(600, 900));
      expect(topOf(tester, 10), 0);
      await tapAt(tester, 0.1);
      // Page 9 is 400 high, and the start of the comic is far above.
      expect(topOf(tester, 9), 0.85 * 900 - 400);
      expect(middle(tester), 9);
    });

    testWidgets('stays at its place when the screen turns', (tester) async {
      saved(9);
      await start(tester, size: const Size(600, 900));
      await tester.drag(find.byType(PageStrip), const Offset(0, -200));
      await settle(tester);
      final before = middle(tester);
      tester.view.physicalSize = const Size(900, 600);
      await settle(tester);
      expect(middle(tester), before);
      // The strip isn't wider than comfortable on a wide screen.
      // The rest of a page is its background.
      final page = tester.getSize(find.byType(PageImage).first);
      expect(page.width, 900);
      expect(page.height * 2 / 3, moreOrLessEquals(800));
    });

    testWidgets('two fingers zoom in at their place', (tester) async {
      await start(tester, size: const Size(600, 900));
      await tapAt(tester, 0.8);
      final pixels = position(tester).pixels;
      const place = Offset(300, 300);
      final one = await tester.startGesture(place - const Offset(50, 0));
      final two = await tester.startGesture(place + const Offset(50, 0));
      for (var i = 0; i < 10; i++) {
        await one.moveBy(const Offset(-10, 0));
        await two.moveBy(const Offset(10, 0));
        await tester.pump();
      }
      await one.up();
      await two.up();
      await settle(tester);
      final strip = find.byType(CustomScrollView);
      final zoom = tester.getRect(strip).width / 600;
      expect(zoom, greaterThan(2));
      // What was under the fingers is still there.
      final now =
          position(tester).pixels +
          (place.dy - tester.getRect(strip).top) / zoom;
      expect(now, moreOrLessEquals(pixels + place.dy, epsilon: 1));
    });

    testWidgets('a zoomed strip can be moved to its start', (tester) async {
      await start(tester, size: const Size(600, 900));
      Future<void> tapTwice() async {
        for (var i = 0; i < 2; i++) {
          await tester.tapAt(const Offset(300, 450));
          await tester.pump(const Duration(milliseconds: 60));
        }
        await settle(tester);
      }

      await tapTwice();
      expect(topOf(tester, 1), lessThan(-100));
      await tester.drag(find.byType(PageStrip), const Offset(0, 2000));
      await settle(tester);
      expect(topOf(tester, 1), moreOrLessEquals(0));
      await tapTwice();
      expect(topOf(tester, 1), 0);
      expect(tester.getRect(find.byType(CustomScrollView)).width, 600);
    });

    testWidgets('the slider stands at the side and down leads forward', (
      tester,
    ) async {
      await start(tester, size: const Size(600, 900));
      final slider = tester.getRect(find.byType(Slider));
      expect(slider.height, greaterThan(slider.width));
      expect(slider.center.dx, greaterThan(500));
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(middle(tester), 3);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(middle(tester), 2);
    });
  });

  testWidgets('a page goes on as fast as the finger went', (tester) async {
    await start(tester);
    final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
    await tester.fling(find.byType(FixedPages), const Offset(-150, 0), 1500);
    final released = pages.position.pixels;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    // At 1500 a second the finger would have moved it by 24.
    expect(pages.position.pixels - released, closeTo(24, 8));
    await settle(tester);
    expect(pages.page, 1);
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
