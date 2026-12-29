// SPDX-License-Identifier: MPL-2.0

import 'dart:ui' show Tristate;

import 'package:design/design.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_library.dart';
import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeServer server;
  setUp(() {
    server = FakeServer();
    final some = server.library.series.last;
    server.library.series = [
      for (final letter in ['A', 'B', 'M', 'Z'])
        for (var i = 1; i <= 100; i++)
          {...some, 'id': '$letter$i', 'title': '$letter $i'},
    ];
    server.library.works['A1'] = [
      for (var i = 1; i <= 112; i++) FakeLibrary.work('v$i', volume: '$i'),
      for (var i = 1; i <= 250; i++) FakeLibrary.work('c$i', chapter: '$i'),
      FakeLibrary.work('x', title: 'Extra'),
    ];
  });

  Future<void> start(
    WidgetTester tester, {
    String address = '/',
    String language = 'en',
    double text = 1,
    Palette palette = Palette.light,
    Size size = const Size(400, 800),
  }) => startApp(
    tester,
    connection: connectedToTavi,
    server: server,
    address: address,
    language: language,
    text: text,
    palette: palette,
    size: size,
  );

  /// The requests for parts of a list, without the one for the beginning.
  List<BaseRequest> parts(String path) => [
    for (final request in server.requests)
      if (request.url.path.endsWith(path) &&
          request.url.queryParameters.containsKey('cursor'))
        request,
  ];

  final strip = find.byType(IndexStrip);

  /// The middle of the place with this index.
  Offset placeAt(WidgetTester tester, int index) {
    final rect = tester.getRect(strip);
    final places = tester.widget<IndexStrip>(strip).places;
    // The clock before the letters leads to what stands before the list.
    final row = index + (places.first.icon == null ? 0.5 : 1.5);
    return rect.topCenter + Offset(0, row * rect.height / places.length);
  }

  String current(WidgetTester tester) {
    final IndexStrip(:places, current: index) = tester.widget(strip);
    return places[index].name;
  }

  /// Lets what has stopped load.
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  testWidgets('a touch goes to a letter and loads only that part', (
    tester,
  ) async {
    await start(tester);
    expect(current(tester), 'Continue reading');
    expect(find.text('M 1'), findsNothing);
    await tester.tapAt(placeAt(tester, 2));
    await tester.pump(const Duration(milliseconds: 50));
    expect(current(tester), 'M');
    expect(find.byType(CoverPlaceholder), findsWidgets);
    await settle(tester);
    expect(find.text('M 1').hitTestable(), findsOneWidget);
    final asked = parts('/series').map((r) => r.url.queryParameters['cursor']);
    expect(asked.first, '200', reason: 'what is on the screen comes first');
    expect(asked, isNot(contains('50')), reason: 'nobody saw the end of A');
  });

  testWidgets('dragging loads only where it ends', (tester) async {
    await start(tester);
    final before = parts('/series').length;
    final gesture = await tester.startGesture(placeAt(tester, 0));
    for (final place in [1, 2, 3, 2, 1]) {
      await gesture.moveTo(placeAt(tester, place));
      await tester.pump(const Duration(milliseconds: 20));
      expect(current(tester), ['A', 'B', 'M', 'Z'][place]);
    }
    expect(parts('/series'), hasLength(before));
    await gesture.up();
    await settle(tester);
    expect(find.text('B 1').hitTestable(), findsOneWidget);
    for (final request in parts('/series')) {
      final start = int.parse(request.url.queryParameters['cursor']!);
      expect(start, lessThan(200));
    }
  });

  testWidgets('the strip follows the list', (tester) async {
    await start(tester);
    await tester.tapAt(placeAt(tester, 1));
    await settle(tester);
    // Three rows back, among the last series with A.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 900));
    await settle(tester);
    expect(current(tester), 'A');
    expect(find.byType(CoverPlaceholder), findsNothing);
  });

  testWidgets('a clock leads to what to read next', (tester) async {
    await start(tester);
    final heading = find.text('Continue reading').hitTestable();
    await tester.tapAt(placeAt(tester, 0));
    await settle(tester);
    expect(current(tester), 'A');
    expect(heading, findsNothing);
    expect(find.text('A 1').hitTestable(), findsOneWidget);
    await tester.tapAt(placeAt(tester, -1));
    await settle(tester);
    expect(current(tester), 'Continue reading');
    expect(heading, findsOneWidget);
  });

  testWidgets('without anything to read next there is no clock', (
    tester,
  ) async {
    server.library.next = [];
    await start(tester);
    expect(current(tester), 'A');
    expect(tester.widget<IndexStrip>(strip).places, hasLength(4));
  });

  testWidgets('works with the keyboard', (tester) async {
    await start(tester);
    for (var i = 0; i < 10; i++) {
      final focus = FocusManager.instance.primaryFocus?.context;
      if (focus?.findAncestorWidgetOfExactType<IndexStrip>() != null) break;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(current(tester), 'Z');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    expect(current(tester), 'M');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(addressOf(tester), '/series/M1');
  });

  testWidgets('a screen reader hears one slider before the list', (
    tester,
  ) async {
    await start(tester);
    final node = find.semantics.byLabel('Go to a letter').evaluate().single;
    expect(node.value, 'Continue reading, 2 comics');
    expect(node.increasedValue, 'A, 100 series');
    expect(node.flagsCollection.isSlider, isTrue);
    // A browser gives a disabled slider no focus.
    expect(node.flagsCollection.isEnabled, Tristate.isTrue);
    expect(node.flagsCollection.isFocused, isNot(Tristate.none));
    node.owner!.performAction(node.id, SemanticsAction.increase);
    await settle(tester);
    expect(current(tester), 'A');
  });

  testWidgets('a series has ranges of numbers', (tester) async {
    await start(tester, address: '/series/A1', language: 'pl');
    final places = tester.widget<IndexStrip>(strip).places;
    expect(places[4].name, 'Tomy 41–50');
    expect(places[4].detail, '10 tomów');
    expect(places.last.name, 'Bez numeru');
    expect(places.where((place) => place.startsGroup), hasLength(2));
    final chapters = places.indexWhere((place) => place.startsGroup);
    await tester.tapAt(placeAt(tester, chapters + 2));
    await settle(tester);
    expect(find.text('Rozdział 21').hitTestable(), findsOneWidget);
    expect(current(tester), 'Rozdziały 21–30');
  });

  testWidgets('turning a tablet keeps the place', (tester) async {
    await start(tester, size: const Size(800, 1200));
    await tester.tapAt(placeAt(tester, 2));
    await settle(tester);
    tester.view.physicalSize = const Size(1200, 800);
    await settle(tester);
    expect(find.text('M 1').hitTestable(), findsOneWidget);
    expect(current(tester), 'M');
  });

  testWidgets('a short list has no strip', (tester) async {
    server.library = FakeLibrary();
    await start(tester);
    expect(strip, findsNothing);
  });

  testWidgets('tries again after a part did not come', (tester) async {
    await start(tester);
    server.isOnline = false;
    await tester.tapAt(placeAt(tester, 3));
    await settle(tester);
    expect(find.text('Try again'), findsOneWidget);
    server.isOnline = true;
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Z 1').hitTestable(), findsOneWidget);
  });

  testWidgets('starts again when the library got smaller', (tester) async {
    await start(tester);
    server.library.series.removeRange(150, 400);
    await tester.tapAt(placeAt(tester, 1));
    await settle(tester);
    await tester.tapAt(placeAt(tester, 1));
    await settle(tester);
    expect(tester.widget<IndexStrip>(strip).places, hasLength(3));
    expect(find.text('Try again'), findsNothing);
    expect(find.text('B 1').hitTestable(), findsOneWidget);
  });

  for (final palette in Palette.values) {
    testWidgets('is accessible in the ${palette.name} theme', (tester) async {
      await start(tester, palette: palette);
      await tester.tapAt(placeAt(tester, 1));
      await tester.pump(const Duration(milliseconds: 300));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await settle(tester);
    });
  }

  for (final size in const [Size(360, 640), Size(640, 360), Size(1280, 800)]) {
    for (final address in ['/', '/series/A1']) {
      testWidgets('$address fits with large text on $size', (tester) async {
        await start(
          tester,
          address: address,
          language: 'pl',
          text: 2,
          size: size,
        );
        await tester.tapAt(placeAt(tester, 2));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        final bubble = tester.getRect(
          find.descendant(of: strip, matching: find.byType(Wrap)),
        );
        expect(bubble.top, greaterThanOrEqualTo(0));
        expect(bubble.left, greaterThanOrEqualTo(0));
        await settle(tester);
      });
    }
  }
}
