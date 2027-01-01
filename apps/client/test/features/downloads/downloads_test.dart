// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/download_wait.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/server.dart';
import 'package:design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_downloads.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeDownloads downloads;
  setUp(() => downloads = FakeDownloads());

  Future<void> start(
    WidgetTester tester, {
    String address = '/downloads',
    double text = 1,
    Size size = const Size(360, 900),
    Palette palette = Palette.light,
    String language = 'en',
  }) => startApp(
    tester,
    connection: connectedToTavi,
    downloads: downloads,
    address: address,
    text: text,
    size: size,
    palette: palette,
    language: language,
  );

  List<Download> mixed() => [
    fakeDownload(1, pagesReady: 12),
    fakeDownload(2),
    fakeDownload(
      3,
      state: DownloadState.failed,
      problem: DownloadProblem.unreachable,
      pagesReady: 7,
    ),
    fakeDownload(
      4,
      state: DownloadState.ready,
      pagesReady: 40,
      thumbnailsReady: 9,
      bytes: 400000000,
    ),
    fakeDownload(
      5,
      state: DownloadState.ready,
      thumbnails: DownloadState.ready,
      pagesReady: 40,
      thumbnailsReady: 40,
      bytes: 700000000,
    ),
  ];

  testWidgets('a browser has no downloads', (tester) async {
    await startApp(tester, connection: connectedToTavi, address: '/downloads');
    expect(addressOf(tester), '/');
    expect(find.text('Downloads'), findsNothing);
  });

  testWidgets('says how to download the first one', (tester) async {
    await start(tester);
    expect(heading('Downloads'), findsOneWidget);
    expect(find.textContaining('choose the arrow'), findsOneWidget);
  });

  testWidgets('shows the queue with its progress and what is ready', (
    tester,
  ) async {
    downloads.list = mixed();
    await start(tester);
    expect(find.text('1.1 GB on this device, 61.0 GB free'), findsOneWidget);
    expect(find.text('12 of 40 pages'), findsOneWidget);
    expect(find.text('Waits'), findsOneWidget);
    expect(find.textContaining("didn't answer"), findsOneWidget);
    final bar = find.byType(LinearProgressIndicator);
    expect(tester.widget<LinearProgressIndicator>(bar).value, 12 / 40);
    // What still comes is known without opening the series.
    expect(
      find.text('2 comics · 1.1 GB\nThumbnails: 49 of 80'),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(find.byType(ExpansionTile), 200);
    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    expect(find.text('400 MB\nThumbnails: 9 of 40'), findsOneWidget);
    expect(find.text('700 MB'), findsOneWidget);
  });

  testWidgets('says that it waits for Wi-Fi, and stops when that is back', (
    tester,
  ) async {
    final wifi = find.textContaining('No Wi-Fi.');
    downloads
      ..list = mixed()
      ..connected = DeviceNetwork.other;
    await start(tester);
    expect(wifi, findsOneWidget);
    expect(tester.getSemantics(wifi), isSemantics(isLiveRegion: true));
    downloads.connected = DeviceNetwork.none;
    await tester.pump(const Duration(seconds: 2));
    expect(wifi, findsOneWidget);
    // Other settings don't help without any network.
    expect(find.text('Change the settings'), findsNothing);
    downloads.connected = DeviceNetwork.wifi;
    await tester.pump(const Duration(seconds: 2));
    expect(wifi, findsNothing);
  });

  testWidgets('leads to the settings when only Wi-Fi is missing', (
    tester,
  ) async {
    downloads
      ..list = mixed()
      ..connected = DeviceNetwork.other;
    await start(tester);
    await tester.tap(find.text('Change the settings'));
    await tester.pumpAndSettle();
    expect(addressOf(tester), '/settings/downloads');
  });

  testWidgets('says nothing about Wi-Fi when nothing would move', (
    tester,
  ) async {
    downloads
      ..list = [fakeDownload(1, state: DownloadState.paused)]
      ..connected = DeviceNetwork.none;
    await start(tester);
    expect(find.textContaining('No Wi-Fi.'), findsNothing);
  });

  testWidgets('follows the download while it goes on', (tester) async {
    downloads.list = [fakeDownload(1, pagesReady: 12)];
    await start(tester);
    // The work in the background says nothing.
    downloads.list = [fakeDownload(1, pagesReady: 13)];
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('13 of 40 pages'), findsOneWidget);
  });

  testWidgets('every button does its work', (tester) async {
    downloads.list = mixed();
    await start(tester, size: const Size(800, 1200));
    for (final name in [
      'Move to the front: Senvar, Volume 2',
      'Cancel: Senvar, Volume 2',
      'Try again: Senvar, Volume 3',
    ]) {
      await tester.tap(find.byTooltip(name));
      await tester.pump();
    }
    await tester.tap(find.text('Pause'));
    expect(downloads.asked, ['front 2', 'remove 2', 'retry 3', 'pause all']);
    expect(find.byTooltip('Move to the front: Senvar, Volume 1'), findsNothing);
    expect(find.byTooltip(RegExp('Pause')), findsNothing);
  });

  testWidgets('resumes what is paused', (tester) async {
    downloads.list = [fakeDownload(1, state: DownloadState.paused)];
    await start(tester);
    expect(find.text('Paused'), findsOneWidget);
    await tester.tap(find.text('Resume'));
    expect(downloads.asked, ['resume all']);
  });

  testWidgets('tries thumbnails again that did not come', (tester) async {
    downloads.list = [
      fakeDownload(
        1,
        state: DownloadState.ready,
        thumbnails: DownloadState.failed,
        thumbnailsReady: 9,
        bytes: 1000000,
      ),
    ];
    await start(tester);
    expect(
      find.textContaining("9 of 40, the rest hasn't come yet"),
      findsOneWidget,
    );
    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byTooltip('Get the thumbnails again: Senvar, Volume 1'),
    );
    expect(downloads.asked, ['retry 1']);
  });

  testWidgets('deletes a copy only after a question', (tester) async {
    downloads.list = [mixed().last];
    await start(tester);
    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    final delete = find.byTooltip('Delete from this device: Senvar, Volume 5');
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.textContaining('stays on the server'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(downloads.asked, isEmpty);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(downloads.asked, ['remove 5']);
  });

  testWidgets('a cover downloads its volume, then says how far it is', (
    tester,
  ) async {
    await start(tester, address: '/series/1');
    await tester.tap(find.byTooltip('Download: Volume 1'));
    await tester.pump();
    await tester.pump();
    expect(downloads.asked, ['add 11']);
    expect(
      find.byTooltip('Volume 1 is being downloaded. Open downloads.'),
      findsOneWidget,
    );
    downloads.change([
      fakeDownload(
        1,
        state: DownloadState.ready,
        thumbnails: DownloadState.ready,
      ),
    ]);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byTooltip('Volume 1 is on this device. Open downloads.'),
    );
    await tester.pumpAndSettle();
    expect(addressOf(tester), '/downloads');
  });

  testWidgets('says that the queue is paused, and resumes it', (tester) async {
    downloads.hasPause = true;
    await start(tester, address: '/series/1');
    await tester.tap(find.byTooltip('Download: Volume 1'));
    await tester.pumpAndSettle();
    expect(find.text('Downloads are paused.'), findsOneWidget);
    await tester.tap(find.text('Resume'));
    expect(downloads.asked, ['add 11', 'resume all']);
  });

  testWidgets('says why a download could not start', (tester) async {
    downloads.problem = const ServerException(ServerProblem.unreachable);
    await start(tester, address: '/series/1');
    await tester.tap(find.byTooltip('Download: Volume 1'));
    await tester.pump();
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('signing out asks before it deletes the copies', (tester) async {
    downloads.list = [mixed().last];
    await start(tester, address: '/settings');
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nothing changes on the server'), findsOne);
    expect(downloads.list, isNotEmpty);
    await tester.tap(find.text('Sign out anyway'));
    await tester.pumpAndSettle();
    expect(downloads.list, isEmpty);
    expect(addressOf(tester), startsWith('/connect'));
  });

  for (final palette in [Palette.light, Palette.dark]) {
    for (final language in ['en', 'pl']) {
      testWidgets('is easy to use, ${palette.brightness} $language', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        downloads.list = mixed();
        for (final address in ['/downloads', '/series/1']) {
          await start(
            tester,
            address: address,
            text: 2,
            palette: palette,
            language: language,
          );
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          expect(tester.takeException(), isNull);
        }
        semantics.dispose();
      });
    }
  }
}
