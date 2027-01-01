// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';
import 'dart:typed_data';

import 'package:api_client/models.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/waiting_store.dart';
import 'package:bayun/features/reader/fixed_pages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_downloads.dart';
import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeServer server;
  late FakeDownloads downloads;
  late FakeCopy copy;

  setUp(() async {
    imageCache
      ..clear()
      ..clearLiveImages();
    server = FakeServer();
    Future<Uint8List> get(String path) async =>
        (await server.client.get(Uri.parse('${server.address}/api/v1/$path')))
            .bodyBytes;
    Future<Map<String, Object?>> json(String path) async =>
        jsonDecode(utf8.decode(await get(path))) as Map<String, Object?>;
    copy = FakeCopy(
      FullWork.fromJson(await json('works/12')),
      FullRendition.fromJson(await json('renditions/12')),
      await get('renditions/12/pages/0'),
    );
    downloads = FakeDownloads()
      ..copies['12'] = copy
      ..list = [fakeDownload(2, state: DownloadState.ready)];
    server.requests.clear();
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
    String address = '/downloads/read/12',
    WaitingStore? waiting,
  }) async {
    await startApp(
      tester,
      settles: false,
      connection: connectedToTavi,
      server: server,
      downloads: downloads,
      waiting: waiting,
      address: address,
      size: const Size(400, 800),
    );
    await settle(tester);
  }

  int page(WidgetTester tester) {
    final FixedPages(:screens, :screen) = tester.widget(
      find.byType(FixedPages),
    );
    return screens[screen].first + 1;
  }

  /// The pages and thumbnails that the server was asked for.
  List<String> asked() => [
    for (final request in server.requests)
      if (request.url.path.contains('/pages/')) request.url.path,
  ];

  Future<void> forward(WidgetTester tester) async {
    await tester.tapAt(const Offset(380, 400));
    await settle(tester);
  }

  testWidgets('a downloaded comic opens without the server', (tester) async {
    server.isOnline = false;
    await start(tester);
    expect(page(tester), 12);
    await forward(tester);
    await forward(tester);
    expect(page(tester), 14);
    expect(asked(), isEmpty);
  });

  testWidgets('the next opening knows the place, also once it was sent', (
    tester,
  ) async {
    await start(tester);
    await forward(tester);
    await forward(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(addressOf(tester), '/downloads');
    server.isOnline = false;
    // Nothing waits any more.
    await start(tester, waiting: MemoryWaitingStore());
    expect(page(tester), 14);
  });

  testWidgets('settings chosen without the server stay and come to it later', (
    tester,
  ) async {
    bool isRightToLeft() =>
        tester.widget<FixedPages>(find.byType(FixedPages)).isRightToLeft;
    Future<void> choose(String mode) async {
      await tester.tap(find.byTooltip('Reader settings'));
      await settle(tester);
      await tester.ensureVisible(find.text(mode));
      await tester.tap(find.text(mode));
      await settle(tester);
    }

    final waiting = MemoryWaitingStore();
    server.isOnline = false;
    await start(tester, waiting: waiting);
    expect(isRightToLeft(), isFalse);
    await choose('Right to left');
    expect(isRightToLeft(), isTrue);
    expect(find.textContaining('server'), findsNothing);

    // Also in another opening, and once it was sent.
    await start(tester, waiting: waiting);
    expect(isRightToLeft(), isTrue);
    server.isOnline = true;
    await start(tester, waiting: waiting);
    expect(isRightToLeft(), isTrue);
    expect(server.library.settings['series/1']!['mode'], 'right_to_left');

    // What is saved later wins over what waited.
    await choose('Left to right');
    await settle(tester);
    expect(server.library.settings['series/1']!['mode'], 'left_to_right');
    expect(await waiting.hasAny('${server.address}'), isFalse);
  });

  testWidgets('with a network the place comes from the server', (tester) async {
    server.library.put(Uri.parse('/api/v1/renditions/12/progress'), {
      'position': {'type': 'page', 'index': 9},
    });
    await start(tester, address: '/series/1/read/12');
    expect(page(tester), 10);
    // The pages are still those from the device.
    expect(asked(), isEmpty);
  });

  testWidgets('a page that is gone comes from the server', (tester) async {
    copy.missing.add(11);
    await start(tester);
    expect(asked(), ['/api/v1/renditions/12/pages/11']);
  });

  testWidgets('the grid needs no server and shrinks what is missing', (
    tester,
  ) async {
    copy.thumbnails[11] = null;
    copy.thumbnails[12] = Uint8List(0);
    server.isOnline = false;
    await start(tester);
    await tester.tap(find.byTooltip('Thumbnails'));
    await settle(tester);
    await settle(tester);
    expect(asked(), isEmpty);
    // The server can't make this one.
    expect(find.text('No thumbnail'), findsOneWidget);
  });

  testWidgets('the library shows the way to the downloads', (tester) async {
    server.isOnline = false;
    await start(tester, address: '/');
    await tester.tap(find.text('Open downloads').first);
    await settle(tester);
    expect(addressOf(tester), '/downloads');
  });

  testWidgets('without downloads there is only a new attempt', (tester) async {
    server.isOnline = false;
    downloads.list = [];
    await start(tester, address: '/');
    expect(find.text('Try again'), findsWidgets);
    expect(find.text('Open downloads'), findsNothing);
  });
}
