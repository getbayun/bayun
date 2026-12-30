// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/api_client.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/download_settings.dart';
import 'package:bayun/data/library.dart';
import 'package:bayun/data/new_chapters.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fakes/fake_library.dart';
import '../fakes/fake_screen_settings_store.dart';
import '../fakes/fake_server.dart';
import '../fakes/start_app.dart';

void main() {
  late FakeServer server;
  late FakeScreenSettingsStore store;
  late List<String> added;
  final start = DateTime.utc(2026, 12, 30, 12);

  setUp(() {
    server = FakeServer();
    store = FakeScreenSettingsStore();
    added = [];
  });

  Future<int> look({
    Duration later = Duration.zero,
    bool isInBackground = true,
    Connection? connection,
    int limit = DownloadSettings.all,
    Future<void> Function(String work)? add,
  }) => withClock(
    Clock.fixed(start.add(later)),
    () =>
        NewChapters(
          store,
          LibraryRepository(BayunApi(server.client, baseUrl: server.address)),
        ).look(
          connection ?? connectedToTavi,
          isInBackground: isInBackground,
          limit: limit,
          add: add ?? (work) async => added.add(work),
        ),
  );

  /// The server found more works of the series with this [id].
  void arrive(String id, List<Json> works) {
    final series = server.library.series.firstWhere((one) => one['id'] == id);
    series['work_count'] = (series['work_count']! as int) + works.length;
    server.library.works
        .putIfAbsent(id, () => [])
        // Their place in the order of reading doesn't say when they came.
        .insertAll(0, works);
  }

  test('the first look only counts', () async {
    expect(await look(), 0);
    expect(added, isEmpty);
    expect((await NewChapters.read(store))!.at, start);
  });

  test('brings what came to a series that someone reads', () async {
    await look();
    arrive('1', [
      FakeLibrary.work('41', chapter: '11'),
      FakeLibrary.work('40', chapter: '12'),
    ]);
    expect(await look(), 2);
    expect(added, ['41', '40']);
    expect(await look(), 0);
  });

  test('takes at most the limit from the beginning of a series', () async {
    await look();
    arrive('1', [
      FakeLibrary.work('41', chapter: '11', isRead: true),
      for (var i = 42; i < 47; i++) FakeLibrary.work('$i', chapter: '$i'),
    ]);
    expect(await look(limit: 3), 3);
    expect(added, ['42', '43', '44']);
    expect(await look(limit: 3), 0);
  });

  test('leaves other series, read works and new series', () async {
    await look();
    arrive('3', [FakeLibrary.work('41', volume: '3')]);
    arrive('1', [FakeLibrary.work('42', volume: '4', isRead: true)]);
    server.library.series.add({...server.library.series.first, 'id': '9'});
    expect(await look(), 0);
    expect(added, isEmpty);
  });

  test('a removed work makes no other one new', () async {
    await look();
    final senvar = server.library.series[1];
    senvar['work_count'] = (senvar['work_count']! as int) - 1;
    server.library.works['1']!.removeLast();
    expect(await look(), 0);
    arrive('1', [FakeLibrary.work('41', chapter: '11')]);
    expect(await look(), 1);
    expect(added, ['41']);
  });

  test('sees a new work also when another one went away', () async {
    await look();
    server.library.works['1']!.removeLast();
    server.library.works['1']!.add(FakeLibrary.work('41', chapter: '11'));
    expect(await look(), 1);
    expect(added, ['41']);
  });

  test(
    'brings what came since the last look when a series was started after',
    () async {
      await look();
      arrive('3', [FakeLibrary.work('41', volume: '3')]);
      server.library.series.firstWhere(
        (one) => one['id'] == '3',
      )['read_count'] = 1;
      expect(await look(), 1);
      expect(added, ['41']);
    },
  );

  test('tries again after an error', () async {
    await look();
    arrive('1', [FakeLibrary.work('41', chapter: '11')]);
    await expectLater(
      look(add: (_) => throw Exception('no answer')),
      throwsException,
    );
    expect(await look(), 1);
  });

  test('another profile starts from the beginning', () async {
    await look();
    arrive('1', [FakeLibrary.work('41', chapter: '11')]);
    final other = Connection(
      server: connectedToTavi.server,
      token: connectedToTavi.token,
      deviceId: connectedToTavi.deviceId,
      profileId: '2',
      profileName: 'Orin',
    );
    expect(await look(connection: other), 0);
  });

  test('knows when nothing runs in the background', () async {
    Future<bool> isStopped() async =>
        (await NewChapters.read(store))!.isStopped;
    await look(isInBackground: false);
    await look(isInBackground: false, later: const Duration(days: 1));
    expect(await isStopped(), isFalse);
    await look(isInBackground: false, later: const Duration(days: 4));
    expect(await isStopped(), isTrue);
    // Opening the app again is no sign that it runs without that.
    await look(isInBackground: false, later: const Duration(days: 4, hours: 1));
    expect(await isStopped(), isTrue);
    // It counts also without an answer of the server.
    server.isOnline = false;
    await expectLater(
      look(later: const Duration(days: 4, hours: 7)),
      throwsA(anything),
    );
    expect(await isStopped(), isFalse);
  });
}
