// SPDX-License-Identifier: MPL-2.0

import 'dart:io';

import 'package:api_client/models.dart';
import 'package:bayun/data/account.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/cover_files.dart';
import 'package:bayun/data/database/database.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/page_settings.dart';
import 'package:bayun/data/progress.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/data/waiting_store.dart';
import 'package:bayun/data/waiting_store_device.dart';
import 'package:clock/clock.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fakes/fake_server.dart';
import '../fakes/start_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Every test has its own database.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late FakeServer server;
  setUp(() => server = FakeServer());

  /// Starts the app as far as its data.
  final plans = <bool>[];
  setUp(plans.clear);

  ProviderContainer app(WaitingStore store, {Connection? connection}) =>
      ProviderContainer.test(
        overrides: [
          httpClientProvider.overrideWithValue(server.client),
          connectionStoreProvider.overrideWithValue(FakeConnectionStore()),
          savedConnectionProvider.overrideWithValue(
            connection ?? connectedToTavi,
          ),
          downloadRepositoryProvider.overrideWithValue(null),
          coverFilesProvider.overrideWithValue(null),
          waitingStoreProvider.overrideWithValue(store),
          planSendingProvider.overrideWithValue(
            ({required isOn}) async => plans.add(isOn),
          ),
        ],
      );

  List<Object?> sentPages() => [
    for (final place in server.library.places)
      (place['position']! as Map<String, Object?>)['index'],
  ];

  void saveSession(ProgressRepository progress, String rendition) {
    final end = clock.now();
    progress.saveSession(
      rendition,
      startedAt: end.subtract(const Duration(minutes: 9)),
      endedAt: end,
      firstPage: 0,
      lastPage: 4,
    );
  }

  test('what waits outlives the app', () async {
    final folder = await Directory.systemTemp.createTemp('bayun');
    addTearDown(() => folder.delete(recursive: true));
    DatabaseWaitingStore open() => DatabaseWaitingStore(
      AppDatabase(NativeDatabase(File('${folder.path}/test.sqlite'))),
    );

    server.isOnline = false;
    var store = open();
    var container = app(store);
    final readAt = DateTime.utc(2026, 12, 20, 9, 41, 7, 123);
    withClock(Clock.fixed(readAt), () {
      final progress = container.read(progressRepositoryProvider)
        ..savePlace('12', 4, isLast: false);
      saveSession(progress, '12');
    });
    await container.read(progressRepositoryProvider).send();
    container.dispose();
    // It tries once more.
    await pumpEventQueue();
    await store.close();

    server.isOnline = true;
    store = open();
    container = app(store);
    final progress = container.read(progressRepositoryProvider);
    expect((await progress.waiting('12'))!.readAt, readAt);
    await progress.send();
    expect(sentPages(), [4]);
    expect(server.library.places.single['read_at'], readAt.toIso8601String());
    expect(server.library.sessions, hasLength(1));
    expect(await progress.waiting('12'), isNull);
    container.dispose();
    await store.close();
  });

  for (final (name, open) in [
    ('memory', MemoryWaitingStore.new),
    (
      'the database',
      () => DatabaseWaitingStore(AppDatabase(NativeDatabase.memory())),
    ),
  ]) {
    group('in $name', () {
      late WaitingStore store;
      late ProviderContainer container;
      late ProgressRepository progress;
      setUp(() {
        store = open();
        container = app(store);
        progress = container.read(progressRepositoryProvider);
        addTearDown(() async {
          container.dispose();
          await store.close();
        });
      });

      test('only the latest place waits, but every last page', () async {
        server.isOnline = false;
        progress
          ..savePlace('12', 3, isLast: false)
          ..savePlace('13', 7, isLast: false)
          ..savePlace('12', 39, isLast: true)
          ..savePlace('12', 0, isLast: false)
          ..savePlace('12', 1, isLast: false);
        saveSession(progress, '12');
        saveSession(progress, '13');
        expect((await progress.waiting('12'))!.position.index, 1);
        await progress.send();
        expect(progress.problem, isNotNull);
        expect(sentPages(), isEmpty);

        server.isOnline = true;
        await progress.send();
        expect(progress.problem, isNull);
        expect(sentPages(), [7, 39, 1]);
        expect(server.library.sessions, hasLength(2));
        expect(await store.hasAny('${server.address}'), isFalse);
      });

      test('a page turned while sending is not lost', () async {
        progress.savePlace('12', 3, isLast: false);
        final sending = progress.send();
        progress.savePlace('12', 4, isLast: false);
        await sending;
        await progress.send();
        expect(sentPages().last, 4);
      });

      test('a report that the server refuses holds nothing', () async {
        server.gone.add('12');
        progress
          ..savePlace('12', 3, isLast: false)
          ..savePlace('13', 7, isLast: false);
        await progress.send();
        expect(sentPages(), [7]);
        expect(await progress.waiting('12'), isNull);
      });

      test('of the settings of a series only the last choice waits', () async {
        const series = (place: SettingsPlace.series, id: '1');
        const last = PageSettings(
          mode: ReadingMode.rightToLeft,
          firstPageAlone: null,
        );
        server.isOnline = false;
        progress
          ..keepSettings(
            series,
            const PageSettings(
              mode: ReadingMode.verticalStrip,
              firstPageAlone: true,
            ),
          )
          ..keepSettings(series, last)
          ..savePlace('12', 4, isLast: false);
        await progress.send();
        expect(
          (await progress.waitingSettings(series))!.toJson(),
          last.toJson(),
        );

        server.isOnline = true;
        await progress.send();
        expect(server.library.settings, {'series/1': last.toJson()});
        expect(sentPages(), [4]);
        expect(await progress.hasWaiting(), isFalse);
      });

      test('a proxy can not make the app forget', () async {
        server.proxyError = 404;
        progress.savePlace('12', 3, isLast: false);
        await progress.send();
        expect(progress.problem, isNotNull);
        server.proxyError = null;
        await progress.send();
        expect(sentPages(), [3]);
      });

      test('waits for signing in again', () async {
        server.knowsToken = false;
        progress.savePlace('12', 3, isLast: false);
        await progress.send();
        expect(container.read(connectionProvider), isNull);

        server.knowsToken = true;
        final again = app(store);
        await again.read(progressRepositoryProvider).send();
        expect(sentPages(), [3]);
        again.dispose();
      });

      test('another profile and another server do not send it', () async {
        server.isOnline = false;
        progress.savePlace('12', 3, isLast: false);
        await progress.waiting('12');
        server.isOnline = true;
        final other = app(
          store,
          connection: connectedToTavi.withProfile(id: '2', name: 'Oren'),
        );
        await other.read(progressRepositoryProvider).send();
        expect(sentPages(), isEmpty);
        await store.clear('https://other.example.org');
        expect(await store.hasAny('${server.address}'), isTrue);
        other.dispose();
      });

      for (final difference in [
        const Duration(days: -2),
        const Duration(hours: 3),
      ]) {
        test('corrects a clock that is wrong by $difference', () async {
          server.clockDifference = difference;
          final before = clock.now().add(difference);
          progress.savePlace('12', 3, isLast: false);
          saveSession(progress, '12');
          await progress.send();
          final sent = DateTime.parse(
            server.library.places.single['read_at']! as String,
          );
          expect(sent.difference(before).inSeconds.abs(), lessThan(5));
          expect(server.library.sessions, hasLength(1));

          // The device sets its clock while the app runs.
          server.clockDifference = Duration.zero;
          progress.savePlace('12', 5, isLast: false);
          await progress.send();
          await progress.send();
          expect(sentPages(), [3, 5]);
        });
      }

      test('signing out first sends, then asks, then forgets', () async {
        final account = container.read(accountRepositoryProvider);
        server.isOnline = false;
        progress.savePlace('12', 3, isLast: false);
        await expectLater(
          account.signOut(),
          throwsA(
            isA<UnsentReading>().having((it) => it.problem, 'why', isNotNull),
          ),
        );
        expect(container.read(connectionProvider), isNotNull);
        expect(await store.hasAny('${server.address}'), isTrue);

        await account.forget(connectedToTavi);
        expect(container.read(connectionProvider), isNull);
        expect(await store.hasAny('${server.address}'), isFalse);
      });

      test('signing out sends the last place', () async {
        progress.savePlace('12', 3, isLast: false);
        await container.read(accountRepositoryProvider).signOut();
        expect(sentPages(), [3]);
        expect(container.read(connectionProvider), isNull);
      });
    });
  }

  test('plans sending only when something waits as the app hides', () async {
    final container = app(MemoryWaitingStore())..read(sendingProvider);
    Future<void> hide() async {
      [
        AppLifecycleState.resumed,
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ].forEach(
        TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged,
      );
      await pumpEventQueue();
    }

    final progress = container.read(progressRepositoryProvider);
    await progress.send();
    progress.savePlace('12', 4, isLast: false);
    await hide();
    expect(plans, [false]);
    expect(sentPages(), [4]);

    server.isOnline = false;
    progress.savePlace('12', 5, isLast: false);
    await hide();
    expect(plans, [false, true, true]);
  });

  test('plans sending before the app hides when the server is away', () async {
    server.isOnline = false;
    final container = app(MemoryWaitingStore())..read(sendingProvider);
    final progress = container.read(progressRepositoryProvider);
    await progress.send();
    expect(plans, isEmpty);

    progress.savePlace('12', 4, isLast: false);
    await progress.send();
    expect(plans, [true]);
    await progress.send();
    expect(plans, [true]);

    server.isOnline = true;
    await progress.send();
    server.isOnline = false;
    progress.savePlace('12', 5, isLast: false);
    await progress.send();
    expect(plans, [true, true]);
  });

  test('sends without the app', () async {
    final store = MemoryWaitingStore();
    server.isOnline = false;
    final container = app(store);
    final progress = container.read(progressRepositoryProvider)
      ..savePlace('12', 4, isLast: false);
    saveSession(progress, '12');
    await progress.send();

    Future<void> run(
      Connection? connection, {
      Duration patience = Duration.zero,
    }) => sendWaiting(
      connection,
      pause: const Duration(milliseconds: 50),
      patience: patience,
      overrides: [
        httpClientProvider.overrideWithValue(server.client),
        connectionStoreProvider.overrideWithValue(FakeConnectionStore()),
        waitingStoreProvider.overrideWithValue(store),
      ],
    );
    await run(connectedToTavi);
    // It tries once more.
    await pumpEventQueue();
    expect(await progress.hasWaiting(), isTrue);

    server.isOnline = true;
    await run(null);
    expect(await progress.hasWaiting(), isTrue);
    await run(connectedToTavi);
    expect(await progress.hasWaiting(), isFalse);
    expect(sentPages(), [4]);
    expect(server.library.sessions, hasLength(1));

    // The network is here, but the VPN to the server needs a moment.
    server.isOnline = false;
    saveSession(progress, '12');
    await progress.send();
    final sending = run(connectedToTavi, patience: const Duration(seconds: 10));
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(await progress.hasWaiting(), isTrue);
    server.isOnline = true;
    await sending;
    expect(await progress.hasWaiting(), isFalse);
  });

  test('a broken database stops neither reading nor signing out', () async {
    final errors = <FlutterErrorDetails>[];
    final before = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = before);

    final container = app(_BrokenStore());
    final progress = container.read(progressRepositoryProvider)
      ..savePlace('12', 3, isLast: false);
    expect(await progress.waiting('12'), isNull);
    expect(errors, hasLength(2));
    await expectLater(
      container.read(accountRepositoryProvider).forget(connectedToTavi),
      throwsStateError,
    );
    expect(container.read(connectionProvider), isNull);
  });

  test('keeps the text of a report', () {
    final report = Report(
      position: const Position(type: PositionKind.page, index: 4),
      readAt: DateTime.utc(2026, 12, 20, 9, 41, 7, 123),
    );
    expect(report.toJson()['read_at'], '2026-12-20T09:41:07.123Z');
  });
}

/// A database that can't be opened, for example because the disk is full.
class _BrokenStore implements WaitingStore {
  @override
  Future<Never> noSuchMethod(Invocation invocation) async =>
      throw StateError('no database');
}
