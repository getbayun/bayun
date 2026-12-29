// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/connection.dart';
import 'package:bayun/routes.dart';
import 'package:design/design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_library.dart';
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

  Future<void> start(
    WidgetTester tester, {
    String address = '/',
    String language = 'en',
    Palette palette = Palette.light,
    double text = 1,
    Size size = const Size(800, 1600),
  }) => startApp(
    tester,
    connection: connectedToTavi,
    server: server,
    address: address,
    language: language,
    palette: palette,
    text: text,
    size: size,
  );

  CoverTile tile(WidgetTester tester, String title, {bool isLast = true}) {
    final found = find.widgetWithText(CoverTile, title);
    return tester.widget(isLast ? found.last : found.first);
  }

  testWidgets('shows what someone read on another device in between', (
    tester,
  ) async {
    await start(tester);
    expect(tile(tester, 'Senvar', isLast: false).progress, 12 / 40);
    void put(int page) =>
        server.library.put(Uri.parse('/api/v1/renditions/12/progress'), {
          'position': {'type': 'page', 'index': page},
        });
    put(19);
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
    expect(tile(tester, 'Senvar', isLast: false).progress, 20 / 40);
  });

  testWidgets('shows what to read next, series and single comics', (
    tester,
  ) async {
    await start(tester);
    expect(find.text('Continue reading'), findsOneWidget);
    final started = tile(tester, 'Senvar', isLast: false);
    expect(started.detail, 'Volume 2\nPage 12 of 40');
    expect(started.progress, 12 / 40);
    final following = tile(tester, 'Moon Lantern', isLast: false);
    expect(following.detail, 'Chapter 9\nNext to read');
    expect(following.progress, 0);

    expect(tile(tester, 'Moon Lantern').detail, '8 of 12 read');
    expect(tile(tester, 'Moon Lantern').progress, 8 / 12);
    expect(tile(tester, 'Tide Letters').detail, '2 volumes');
    expect(tile(tester, 'The Quiet Kiln').detail, '40 pages');
  });

  testWidgets('shows progress in Polish', (tester) async {
    await start(tester, language: 'pl');
    expect(tile(tester, 'Moon Lantern').detail, 'Przeczytane: 8 z 12');
    expect(tile(tester, 'Tide Letters').detail, '2 tomy');
    expect(tile(tester, 'The Quiet Kiln').detail, '40 stron');
  });

  testWidgets('sends the token with the request for a cover', (tester) async {
    await start(tester);
    final covers = server.requests.where((r) => r.url.path.contains('covers'));
    expect(covers, isNotEmpty);
    expect(covers.first.headers['authorization'], 'Bearer secret');
  });

  testWidgets('searches and keeps the text in the address', (tester) async {
    await start(tester);
    await tester.enterText(find.byType(TextField), 'tide');
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(addressOf(tester), '/?q=tide');
    expect(find.text('Tide Letters'), findsOneWidget);
    expect(find.text('Senvar'), findsNothing);
    expect(find.text('Continue reading'), findsNothing);

    await tester.tap(find.text('Tide Letters'));
    await tester.pumpAndSettle();
    expect(addressOf(tester), '/series/3?q=tide');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(addressOf(tester), '/?q=tide');

    await tester.tap(find.byTooltip('Clear the search'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(addressOf(tester), '/');
    expect(find.text('Senvar'), findsWidgets);
  });

  for (final (place, address) in [
    ('Tide Letters', '/series/3'),
    ('Settings', Routes.settings),
  ]) {
    testWidgets('a late search does not close $address', (tester) async {
      await start(tester);
      await tester.enterText(find.byType(TextField), 'tide');
      await tester.tap(find.text(place).last);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(addressOf(tester), address);
    });
  }

  for (final isBroken in [false, true]) {
    testWidgets('never shows what another profile reads '
        '(${isBroken ? 'broken' : 'slow'} answer)', (tester) async {
      await start(tester);
      expect(find.text('Senvar'), findsWidgets);
      final other = FakeLibrary()
        ..next = []
        ..series = []
        ..works = {};
      if (isBroken) other.broken.addAll(['/series', '/continue-reading']);
      server.libraries['2'] = other;
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TextField)),
      );
      await container
          .read(connectionProvider.notifier)
          .chooseProfile(id: '2', name: 'Mira');
      await tester.pump();
      expect(find.text('Senvar'), findsNothing);
      expect(find.text('Continue reading'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Senvar'), findsNothing);
      expect(find.text('The Quiet Kiln'), findsNothing);
      expect(find.text('Continue reading'), findsNothing);
    });
  }

  testWidgets('starts a search from the address', (tester) async {
    await start(tester, address: '/?q=kiln');
    expect(find.text('The Quiet Kiln'), findsOneWidget);
    expect(find.text('Senvar'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'kiln',
    );
  });

  testWidgets('tells a screen reader that nothing was found', (tester) async {
    await start(tester, address: '/?q=zzz');
    final node = tester.getSemantics(
      find.textContaining('has “zzz” in its title'),
    );
    expect(node.flagsCollection.isLiveRegion, isTrue);
  });

  testWidgets('says how to fill an empty library', (tester) async {
    server.library
      ..next = []
      ..series = []
      ..works = {};
    await start(tester);
    expect(find.textContaining('nothing to read here yet'), findsOneWidget);
    expect(find.text('Continue reading'), findsNothing);
  });

  testWidgets('tries again after a problem', (tester) async {
    await start(tester);
    server.isOnline = false;
    await tester.enterText(find.byType(TextField), 'tide');
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.text('Try again'), findsOneWidget);
    server.isOnline = true;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Tide Letters'), findsOneWidget);
  });

  testWidgets('shows a series with its volumes and chapters', (tester) async {
    await start(tester);
    await tester.tap(find.text('Senvar').last);
    await tester.pumpAndSettle();
    expect(heading('Senvar'), findsOneWidget);
    expect(find.text('Senvar no Monogatari'), findsOneWidget);
    expect(find.text('1 of 4 read · 2019–2024'), findsOneWidget);
    expect(find.text('Volumes'), findsOneWidget);
    expect(find.text('Chapters'), findsOneWidget);
    expect(tile(tester, 'Volume 1').detail, 'Read');
    expect(tile(tester, 'Volume 1').progress, 1);
    expect(tile(tester, 'Volume 2').detail, 'Page 12 of 40');
    expect(tile(tester, 'Chapter 10.5').detail, '40 pages');
  });

  testWidgets('says that a series is gone', (tester) async {
    await start(tester, address: '/series/99');
    expect(
      find.textContaining('The server doesn’t have this any more'),
      findsOneWidget,
    );
    expect(find.text('Try again'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(addressOf(tester), Routes.library);
  });

  testWidgets('opens a series with the keyboard', (tester) async {
    await start(tester, address: '/?q=tide');
    for (var i = 0; i < 12 && !addressOf(tester).contains('series'); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      if (FocusManager.instance.primaryFocus!.context!
              .findAncestorWidgetOfExactType<CoverTile>() !=
          null) {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
      }
    }
    expect(addressOf(tester), '/series/3?q=tide');
  });

  for (final palette in Palette.values) {
    for (final address in ['/', '/series/1']) {
      testWidgets('$address is accessible in the ${palette.name} theme', (
        tester,
      ) async {
        await start(tester, address: address, palette: palette);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      });
    }
  }

  for (final size in const [Size(360, 640), Size(640, 360), Size(1280, 800)]) {
    for (final address in ['/', '/series/1']) {
      testWidgets('$address fits with large text on $size', (tester) async {
        server.library.next.add({
          'series': null,
          'work': FakeLibrary.work('31', title: 'A very long title ' * 5),
        });
        await start(
          tester,
          address: address,
          language: 'pl',
          text: 2,
          size: size,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
}
