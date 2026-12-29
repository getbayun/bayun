// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/features/reader/edge_colors.dart';
import 'package:bayun/features/reader/fixed_pages.dart';
import 'package:bayun/features/reader/page_strip.dart';
import 'package:bayun/features/reader/reader_screen.dart';
import 'package:bayun/shared/own_mode_buttons.dart';
import 'package:design/design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_screen_settings_store.dart';
import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  const upright = Size(400, 800);
  const wide = Size(1000, 700);
  late FakeServer server;
  late FakeScreenSettingsStore store;
  setUp(() {
    server = FakeServer();
    store = FakeScreenSettingsStore();
    imageCache
      ..clear()
      ..clearLiveImages();
  });

  /// Waits also for pictures, which don't come in the time of a test.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    for (var i = 0; i < 100 && tester.binding.hasScheduledFrame; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> start(
    WidgetTester tester, {
    String address = '/series/1/read/12',
    Size size = upright,
    double text = 1,
  }) async {
    await startApp(
      tester,
      settles: false,
      connection: connectedToTavi,
      server: server,
      screenSettings: store,
      address: address,
      size: size,
      text: text,
    );
    await settle(tester);
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Reader settings'));
    await settle(tester);
  }

  Future<void> choose(WidgetTester tester, String setting, String value) async {
    final button = find.descendant(
      of: find.byWidgetPredicate(
        (widget) => widget is ConnectedButtons && widget.label == setting,
      ),
      matching: find.text(value),
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle(tester);
  }

  Future<void> press(WidgetTester tester, String button) async {
    await tester.ensureVisible(find.text(button));
    await tester.tap(find.text(button));
    await settle(tester);
  }

  /// The pages on the screen, counted from 1.
  List<int> pages(WidgetTester tester) {
    final FixedPages(:screens, :screen) = tester.widget(
      find.byType(FixedPages),
    );
    return [for (final page in screens[screen]) page + 1];
  }

  testWidgets('the mode changes at once and keeps the page', (tester) async {
    await start(tester);
    expect(pages(tester), [12]);
    await open(tester);
    expect(find.textContaining('Nobody has set this yet'), findsOne);

    await choose(tester, 'How to read', 'Right to left');
    expect(pages(tester), [12]);
    expect(
      tester.widget<FixedPages>(find.byType(FixedPages)).isRightToLeft,
      isTrue,
    );
    expect(find.textContaining('This series has its own'), findsOne);

    await choose(tester, 'How to read', 'Long strip');
    expect(tester.widget<PageStrip>(find.byType(PageStrip)).page, 11);
    expect(server.library.settings, {
      'series/1': {'mode': 'vertical_strip', 'first_page_alone': null},
    });
    // Nobody left the comic, so there is no session yet.
    expect(server.library.sessions, isEmpty);
  });

  testWidgets('one setting does not remove the other', (tester) async {
    server.library.settings['libraries/1'] = {
      'mode': 'right_to_left',
      'first_page_alone': null,
    };
    await start(tester);
    await open(tester);
    expect(
      find.text('The setting of the library Shelf applies now.'),
      findsOne,
    );
    await choose(tester, 'First page alone', 'No');
    // What the library says isn't copied to the series.
    expect(server.library.settings['series/1'], {
      'mode': null,
      'first_page_alone': false,
    });
    await choose(tester, 'How to read', 'Left to right');
    expect(server.library.settings['series/1'], {
      'mode': 'left_to_right',
      'first_page_alone': false,
    });
  });

  testWidgets('a series gives its settings to the library', (tester) async {
    server.library.settings
      ..['series/1'] = {'mode': 'right_to_left', 'first_page_alone': null}
      ..['libraries/1'] = {'mode': 'left_to_right', 'first_page_alone': false};
    await start(tester);
    await open(tester);
    await press(tester, 'Set for the whole library');
    expect(server.library.settings, {
      'series/1': {'mode': null, 'first_page_alone': null},
      'libraries/1': {'mode': 'right_to_left', 'first_page_alone': false},
    });
    expect(find.textContaining('the library Shelf applies'), findsOne);
    expect(find.text('Set for the whole library'), findsNothing);
  });

  testWidgets('a series goes back to its library', (tester) async {
    server.library.settings
      ..['series/1'] = {'mode': 'vertical_strip', 'first_page_alone': null}
      ..['libraries/1'] = {'mode': 'right_to_left', 'first_page_alone': null};
    await start(tester);
    await open(tester);
    await press(tester, 'Use the settings of the library');
    expect(pages(tester), [12]);
    expect(
      tester.widget<FixedPages>(find.byType(FixedPages)).isRightToLeft,
      isTrue,
    );
  });

  testWidgets('a comic without a series has its own settings', (tester) async {
    await start(tester, address: '/read/31');
    await open(tester);
    expect(find.text('This comic'), findsOne);
    await choose(tester, 'How to read', 'Right to left');
    expect(server.library.settings.keys, ['works/31']);
  });

  testWidgets('what could not be saved goes back', (tester) async {
    await start(tester);
    await open(tester);
    server.library.broken.add('/series/1/page-settings');
    await choose(tester, 'How to read', 'Right to left');
    expect(
      tester.widget<FixedPages>(find.byType(FixedPages)).isRightToLeft,
      isFalse,
    );
    expect(find.textContaining('The server has a problem'), findsOne);

    server.library.broken.clear();
    await choose(tester, 'How to read', 'Right to left');
    expect(
      tester.widget<FixedPages>(find.byType(FixedPages)).isRightToLeft,
      isTrue,
    );
  });

  testWidgets('the page of the series follows the reader', (tester) async {
    await start(tester, address: '/series/1');
    int chosen() => tester
        .widget<ConnectedButtons<int>>(
          find.descendant(
            of: find.byType(OwnModeButtons, skipOffstage: false),
            matching: find.byType(ConnectedButtons<int>, skipOffstage: false),
            skipOffstage: false,
          ),
        )
        .selected!;
    await tester.scrollUntilVisible(find.byType(OwnModeButtons), 200);
    await settle(tester);
    expect(chosen(), 0);
    await tester.ensureVisible(find.textContaining('10.5').first);
    await settle(tester);
    await tester.tap(find.textContaining('10.5').first);
    await settle(tester);
    expect(find.byType(ReaderScreen), findsOne);
    await open(tester);
    await choose(tester, 'How to read', 'Right to left');
    await tester.tap(find.byType(CloseButton));
    await settle(tester);
    await tester.tap(find.byTooltip('Close the reader'));
    await settle(tester);
    expect(chosen(), 2);

    await press(tester, 'As in the library');
    expect(server.library.settings['series/1']!['mode'], isNull);
  });

  testWidgets('the device decides about two pages', (tester) async {
    await start(tester, size: wide);
    expect(pages(tester), [12, 13]);
    await open(tester);
    await choose(tester, 'Two pages side by side on a wide screen', 'Never');
    expect(pages(tester), [12]);

    // It stays for the next time, but only for this profile.
    expect(store.values.keys.single, contains('bayun.example.org 1'));
    await start(tester, size: wide);
    expect(pages(tester), [12]);
  });

  testWidgets('broken settings of the device do not stop a comic', (
    tester,
  ) async {
    await start(tester);
    await open(tester);
    await choose(tester, 'Background around the page', 'Light');
    final key = store.values.keys.single;
    for (final broken in ['[]', '{', '{"has_pairs": 3}']) {
      store.values[key] = broken;
      await start(tester, size: wide);
      expect(pages(tester), [12, 13], reason: broken);
    }
  });

  testWidgets('a light background has dark words', (tester) async {
    server.library.broken.add('/renditions/12/pages/11');
    await start(tester);
    await open(tester);
    await choose(tester, 'Background around the page', 'Light');
    final context = tester.element(find.text('Try again'));
    expect(Theme.of(context).brightness, Brightness.light);
    expect(
      DefaultTextStyle.of(tester.element(find.text("This page can't be shown")))
          .style
          .color,
      Palette.light.text,
    );
  });

  testWidgets('the edges of a page can fill the space around it', (
    tester,
  ) async {
    Finder edges() => find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is EdgePainter,
    );
    for (final isStrip in [false, true]) {
      server.library.isStrip = isStrip;
      await start(tester, size: wide);
      await open(tester);
      await choose(tester, 'Background around the page', 'Dark');
      expect(edges(), findsNothing);
      await choose(tester, 'Background around the page', 'Page edges');
      expect(edges(), findsWidgets);
    }
  });

  testWidgets('pages turn without an animation', (tester) async {
    await start(tester);
    await open(tester);
    await choose(tester, 'Animate page turns', 'No');
    await tester.tap(find.byType(CloseButton));
    await settle(tester);
    await tester.tapAt(const Offset(380, 400));
    await tester.pump();
    final view = tester.widget<PageView>(find.byType(PageView));
    expect(view.controller!.page, 12);
  });

  testWidgets('a page can stay as large as the screen', (tester) async {
    double scale() => tester
        .widgetList<Transform>(
          find.descendant(
            of: find.byType(FixedPages),
            matching: find.byType(Transform),
          ),
        )
        .map((one) => one.transform.storage[0])
        .reduce((a, b) => a < b ? a : b);
    Future<void> pinch() async {
      final one = await tester.startGesture(const Offset(100, 400));
      final two = await tester.startGesture(const Offset(300, 400));
      for (var i = 0; i < 10; i++) {
        await one.moveBy(const Offset(6, 0));
        await two.moveBy(const Offset(-6, 0));
        await tester.pump();
      }
      await one.up();
      await two.up();
      await settle(tester);
    }

    await start(tester);
    await pinch();
    expect(scale(), lessThan(0.9));
    await open(tester);
    await choose(tester, 'Zoom out below the screen size', 'No');
    expect(scale(), 1);
    await tester.tap(find.byType(CloseButton));
    await settle(tester);
    await pinch();
    expect(scale(), 1);
  });

  testWidgets('the slider of a strip changes its side', (tester) async {
    server.library.isStrip = true;
    await start(tester);
    expect(tester.getCenter(find.byType(Slider)).dx, greaterThan(300));
    await open(tester);
    await choose(tester, 'Side of the page slider', 'Left');
    expect(tester.getCenter(find.byType(Slider)).dx, lessThan(100));
    expect(find.text('First page alone'), findsNothing);
  });

  testWidgets('Escape closes only the settings', (tester) async {
    for (final size in [upright, wide]) {
      await start(tester, size: size);
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.text('This device'), findsNothing);
      expect(find.byTooltip('Reader settings'), findsOne);
    }
  });

  for (final (name, size, text) in [
    ('upright', upright, 1.0),
    ('wide', wide, 1.0),
    ('low', const Size(800, 360), 1.0),
    ('upright with large text', const Size(360, 640), 2.0),
    ('wide with large text', const Size(800, 360), 2.0),
  ]) {
    testWidgets('is accessible on a screen that is $name', (tester) async {
      server.library.settings['series/1'] = {
        'mode': 'right_to_left',
        'first_page_alone': null,
      };
      await start(tester, size: size, text: text);
      await open(tester);
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    });
  }
}
