// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/features/reader/fixed_pages.dart';
import 'package:bayun/features/reader/page_strip.dart';
import 'package:bayun/features/reader/page_thumbnail.dart';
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

  Future<void> settle(WidgetTester tester, {int first = 400}) async {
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
    int page = 20,
    Size size = const Size(400, 800),
    double text = 1,
  }) async {
    server.library.put(Uri.parse('/api/v1/renditions/12/progress'), {
      'position': {'type': 'page', 'index': page - 1},
    });
    await startApp(
      tester,
      settles: false,
      connection: connectedToTavi,
      server: server,
      address: '/series/1/read/12',
      size: size,
      text: text,
    );
    await settle(tester);
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Thumbnails'));
    await settle(tester);
  }

  /// The pages whose thumbnails the server was asked for, counted from 1.
  List<int> asked() => [
    for (final request in server.requests)
      if (request.url.pathSegments case [..., final page, 'thumbnail'])
        int.parse(page) + 1,
  ];

  int page(WidgetTester tester) {
    final FixedPages(:screens, :screen) = tester.widget(
      find.byType(FixedPages),
    );
    return screens[screen].first + 1;
  }

  Finder tile(int page) => find.bySemanticsLabel('Page $page of 40');

  testWidgets('lead to a page and back', (tester) async {
    final semantics = tester.ensureSemantics();
    await start(tester);
    expect(asked(), isEmpty);
    await open(tester);
    expect(
      tester.getSemantics(tile(20).last),
      isSemantics(isButton: true, isSelected: true),
    );
    // Only what is on the screen or right next to it.
    expect(asked(), contains(20));
    expect(asked(), isNot(contains(1)));
    expect(asked().length, lessThan(30));

    await tester.tap(tile(22));
    await settle(tester);
    expect(find.byType(PageThumbnail), findsNothing);
    expect(page(tester), 22);
    await tester.tap(find.text('Back to page 20'));
    await settle(tester);
    expect(page(tester), 20);

    // They are still here.
    final before = asked().length;
    await open(tester);
    expect(asked().length, before);
    semantics.dispose();
  });

  testWidgets('the keyboard starts at the current page', (tester) async {
    await start(tester);
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(page(tester), 21);
  });

  testWidgets('a page without one is not asked for again', (tester) async {
    server.library.withoutThumbnail = {19};
    await start(tester);
    for (var i = 0; i < 2; i++) {
      await open(tester);
      expect(find.text('20'), findsOne);
      final place = find.descendant(
        of: tile(20).last,
        matching: find.byType(ColoredBox),
      );
      final panel = tester.widget<Material>(
        find.ancestor(of: place, matching: find.byType(Material)).first,
      );
      expect(tester.widget<ColoredBox>(place).color, isNot(panel.color));
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
    }
    expect(asked().where((page) => page == 20), hasLength(1));
  });

  testWidgets('someone who scrolls past asks for nothing', (tester) async {
    await start(tester, page: 1);
    await open(tester);
    final grid = tester.state<ScrollableState>(find.byType(Scrollable).last);
    for (final share in [0.25, 0.5, 0.75]) {
      grid.position.jumpTo(grid.position.maxScrollExtent * share);
      await tester.pump(const Duration(milliseconds: 50));
    }
    grid.position.jumpTo(grid.position.maxScrollExtent);
    await tester.pump();
    await settle(tester);
    expect(asked(), containsAll([1, 40]));
    expect(asked(), isNot(contains(22)));
  });

  testWidgets('from right to left the first page is on the right', (
    tester,
  ) async {
    server.library.isRightToLeft = true;
    await start(tester, page: 1);
    await open(tester);
    expect(
      tester.getCenter(find.text('1')).dx,
      greaterThan(tester.getCenter(find.text('2')).dx),
    );
  });

  for (final size in const [Size(360, 640), Size(844, 390)]) {
    testWidgets('fit with large text, $size', (tester) async {
      await start(tester, size: size, text: 2);
      await open(tester);
      expect(find.text('20'), findsOne);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      expect(tester.takeException(), isNull);
    });

    testWidgets('one is over the slider while it moves, $size', (tester) async {
      await start(tester, page: 1, size: size);
      final slider = find.byType(Slider);
      final held = await tester.startGesture(tester.getCenter(slider));
      for (var i = 0; i < 5; i++) {
        await held.moveBy(const Offset(20, 0));
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(asked(), isEmpty);
      final shown = tester.widget<PageThumbnail>(find.byType(PageThumbnail));
      expect(find.text('${shown.page + 1}'), findsOne);
      await settle(tester);
      expect(asked(), [shown.page + 1]);
      expect(
        tester.getBottomLeft(find.byType(PageThumbnail)).dy,
        lessThan(tester.getTopLeft(slider).dy),
      );
      await held.up();
      await settle(tester);
      expect(find.byType(PageThumbnail), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a strip has it next to the slider', (tester) async {
    server.library.settings['series/1'] = {
      'mode': 'vertical_strip',
      'first_page_alone': null,
    };
    await start(tester);
    expect(find.byType(PageStrip), findsOne);
    final slider = find.byType(Slider);
    final held = await tester.startGesture(tester.getCenter(slider));
    await held.moveBy(const Offset(0, 60));
    await settle(tester);
    expect(
      tester.getTopRight(find.byType(PageThumbnail)).dx,
      lessThan(tester.getTopLeft(slider).dx),
    );
    await held.up();
    await settle(tester);
    expect(tester.takeException(), isNull);
  });
}
