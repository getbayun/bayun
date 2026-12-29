// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/features/reader/fixed_pages.dart';
import 'package:bayun/features/reader/page_strip.dart';
import 'package:bayun/features/reader/page_thumbnail.dart';
import 'package:design/design.dart';
import 'package:flutter/gestures.dart';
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

  Finder thumbnail(int page) => find.byWidgetPredicate(
    (widget) => widget is PageThumbnail && widget.page == page - 1,
  );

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

  testWidgets('a page without one has the logo and is not asked for again', (
    tester,
  ) async {
    server.library.withoutThumbnail = {19};
    await start(tester);
    for (var i = 0; i < 2; i++) {
      await open(tester);
      expect(
        find.descendant(of: thumbnail(20), matching: find.byType(CatMark)),
        findsOne,
      );
      expect(find.text('No thumbnail'), findsOne);
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
    }
    expect(asked().where((page) => page == 20), hasLength(1));
  });

  testWidgets('one on its way has an empty place without the logo', (
    tester,
  ) async {
    await start(tester);
    await tester.tap(find.byTooltip('Thumbnails'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CatMark), findsNothing);
    final place = find.descendant(
      of: thumbnail(20),
      matching: find.byType(ColoredBox),
    );
    final panel = tester.widget<Material>(
      find.ancestor(of: place, matching: find.byType(Material)).first,
    );
    expect(tester.widget<ColoredBox>(place).color, isNot(panel.color));
    await settle(tester);
  });

  testWidgets('buttons lead to a range of pages', (tester) async {
    final semantics = tester.ensureSemantics();
    server.library.pageCount = 185;
    await start(tester, page: 85);
    await open(tester);
    ChoiceChip chosen() => tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .singleWhere((chip) => chip.selected);
    String range() => (chosen().label as Text).data!;

    expect(range(), '81–100');
    expect(find.bySemanticsLabel('Pages 101–120'), findsOne);
    await tester.tap(find.text('101–120'));
    await settle(tester);
    expect(range(), '101–120');
    expect(find.bySemanticsLabel('Page 101 of 185').hitTestable(), findsOne);

    // The last one stays chosen, although the one before is there too.
    await tester.ensureVisible(find.text('181–185'));
    await tester.tap(find.text('181–185'));
    await settle(tester);
    expect(range(), '181–185');
    expect(find.bySemanticsLabel('Page 185 of 185').hitTestable(), findsOne);

    bool hasFocus(String range) =>
        Focus.of(tester.element(find.text(range))).hasFocus;
    Focus.of(tester.element(find.text('181–185'))).requestFocus();
    await tester.pump();
    // A screen reader moves the list without a pointer.
    tester.widget<GridView>(find.byType(GridView)).controller!.jumpTo(0);
    await settle(tester);
    expect(range(), '1–20');
    expect(hasFocus('181–185'), isTrue);

    await tester.ensureVisible(find.text('181–185'));
    await tester.tap(find.text('181–185'));
    await settle(tester);
    expect(range(), '181–185');
    await tester.drag(find.byType(GridView), const Offset(0, 20000));
    await settle(tester);
    expect(range(), '1–20');
    expect(hasFocus('1–20'), isTrue);
    expect(hasFocus('181–185'), isFalse);
    expect(find.text('1–20').hitTestable(), findsOne);
    semantics.dispose();
  });

  for (final isRightToLeft in [false, true]) {
    testWidgets('a mouse scrolls the buttons, manga: $isRightToLeft', (
      tester,
    ) async {
      server.library
        ..pageCount = 400
        ..isRightToLeft = isRightToLeft;
      await start(tester, page: 1);
      await open(tester);
      final row = find.ancestor(
        of: find.text('1–20'),
        matching: find.byType(SingleChildScrollView),
      );
      final middle = tester.getCenter(row);
      expect(find.text('381–400').hitTestable(), findsNothing);

      final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(middle);
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, 5000)));
      await settle(tester);
      expect(find.text('381–400').hitTestable(), findsOne);

      await tester.dragFrom(
        middle,
        Offset(isRightToLeft ? -5000 : 5000, 0),
        kind: PointerDeviceKind.mouse,
      );
      await settle(tester);
      expect(find.text('1–20').hitTestable(), findsOne);
      expect(find.text('381–400').hitTestable(), findsNothing);
    });
  }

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

  for (final isRightToLeft in [false, true]) {
    testWidgets('its tip points at the handle, manga: $isRightToLeft', (
      tester,
    ) async {
      server.library.isRightToLeft = isRightToLeft;
      await start(tester, page: 1);
      final slider = tester.getRect(find.byType(Slider));
      for (final share in [0.0, 0.1, 0.5, 0.8, 1.0]) {
        // The ends of the slider are 32 pixels from its sides.
        final x = slider.left + 32 + (slider.width - 64) * share;
        final held = await tester.startGesture(Offset(x, slider.center.dy));
        await settle(tester);
        final box = find.ancestor(
          of: find.byType(PageThumbnail),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox && widget.decoration is ShapeDecoration,
          ),
        );
        final bubble = tester.getRect(box.first);
        final decoration =
            tester.widget<DecoratedBox>(box.first).decoration
                as ShapeDecoration;
        final shape = decoration.shape as DropShape;
        // The handle stands at a whole page.
        final step = (slider.width - 64) / 39;
        expect(slider.left + 8 + shape.place, closeTo(x, step / 2 + 0.1));
        expect(bubble.left, greaterThanOrEqualTo(slider.left + 8));
        expect(bubble.right, lessThanOrEqualTo(slider.right - 8));
        if (share == 0.5) {
          expect(bubble.center.dx, closeTo(x, step / 2 + 0.1));
        }
        await held.up();
        await settle(tester);
      }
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
