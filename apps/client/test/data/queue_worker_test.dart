// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:io';

import 'package:bayun/data/connection.dart';
import 'package:bayun/data/database/database.dart';
import 'package:bayun/data/download_queue.dart';
import 'package:bayun/data/download_settings.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/queue_worker.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'download_queue_test.dart' show rendition, server, tavi, work;

/// Takes longer to say what is next than a file needs to come.
class _SlowQueue extends DownloadQueue {
  const new(super._database, super._folder);

  @override
  Future<List<DownloadPart>> next(
    String server, {
    required Set<String> active,
    required int count,
  }) async {
    final parts = await super.next(server, active: active, count: count);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return parts;
  }
}

void main() {
  // Every test has its own database.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory folder;
  late AppDatabase database;
  late DownloadQueue queue;
  late List<http.Request> requests;
  late List<CurrentDownload> rounds;
  late Future<http.Response> Function(http.Request request) answer;
  late Connection? connection;
  late int free;
  late QueueWorker worker;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('bayun');
    database = AppDatabase(NativeDatabase.memory());
    queue = DownloadQueue(database, Directory('${folder.path}/downloads'));
    addTearDown(() async {
      await database.close();
      await folder.delete(recursive: true);
    });
    requests = [];
    rounds = [];
    answer = (_) async => http.Response('image', 200);
    connection = Connection(
      server: Uri.parse(server),
      token: 'secret',
      deviceId: '1',
    );
    free = 1000 * 1000 * 1000;
    worker = QueueWorker(
      queue: queue,
      newClient: () => MockClient.streaming((sent, _) async {
        final request = http.Request(sent.method, sent.url)
          ..headers.addAll(sent.headers);
        requests.add(request);
        final response = await Future.any([
          answer(request),
          (sent as http.Abortable).abortTrigger!.then(
            (_) => throw http.RequestAbortedException(sent.url),
          ),
        ]);
        return http.StreamedResponse(
          Stream.value(response.bodyBytes),
          response.statusCode,
        );
      }),
      unfinished: Directory('${folder.path}/unfinished'),
      connection: () async => connection,
      settings: () async => const DownloadSettings(atOnce: 2),
      freeBytes: () => free,
      onRound: (now) async => rounds.add(now),
      pauseBefore: (_, _) => Duration.zero,
      lookEvery: const Duration(milliseconds: 5),
      timeToAnswer: const Duration(milliseconds: 5),
    );
  });

  Future<void> add(String id) => queue.add(
    server: server,
    profile: tavi,
    work: work(id),
    rendition: rendition(id),
  );

  Future<List<Download>> all() => queue.all(server, tavi);

  /// Waits for something that the worker does meanwhile.
  Future<void> until(Future<bool> Function() isSo) async {
    while (!await isSo()) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Iterable<String> paths() => requests.map((request) => request.url.path);

  test('downloads the pages of everything, and then the thumbnails', () async {
    await add('1');
    await add('2');
    expect(await worker.run(), QueueEnd.finished);
    expect(requests, hasLength(12));
    expect(
      paths().take(6).where((path) => path.endsWith('/thumbnail')),
      isEmpty,
    );
    expect(requests.first.headers, containsPair('X-Profile-Id', tavi));
    expect(
      requests.first.headers,
      containsPair('Authorization', 'Bearer secret'),
    );
    for (final one in await all()) {
      expect(one.state, DownloadState.ready);
      expect(one.thumbnails, DownloadState.ready);
    }
    final copy = await queue.copy(server, tavi, '1');
    expect(await copy!.page(2), 'image'.codeUnits);
    expect(rounds.first.done, 0);
    expect(rounds.first.count, 3);
    expect(rounds.last.isReady, true);
  });

  test('has no more files at the same time than the settings say', () async {
    var now = 0;
    var most = 0;
    answer = (_) async {
      most = ++now > most ? now : most;
      await Future<void>.delayed(const Duration(milliseconds: 1));
      now--;
      return http.Response('image', 200);
    };
    await add('1');
    await worker.run();
    expect(most, 2);
  });

  test('tries three times before it gives up', () async {
    answer = (request) async => request.url.path.endsWith('/pages/1')
        ? http.Response('', 503)
        : http.Response('image', 200);
    await add('1');
    await add('2');
    expect(await worker.run(), QueueEnd.finished);
    expect(
      paths().where((path) => path == '/api/v1/renditions/1/pages/1'),
      hasLength(3),
    );
    final [one, two] = await all();
    expect(one.state, DownloadState.failed);
    expect(one.problem, DownloadProblem.unreachable);
    expect(two.state, DownloadState.failed);
  });

  test('says what went wrong before another try', () async {
    final waits = <(DownloadProblem, int)>[];
    answer = (_) async => throw http.ClientException('refused');
    await add('1');
    await QueueWorker(
      queue: queue,
      newClient: worker.newClient,
      unfinished: worker.unfinished,
      connection: worker.connection,
      settings: () async => const DownloadSettings(atOnce: 1),
      freeBytes: worker.freeBytes,
      onRound: worker.onRound,
      pauseBefore: (problem, tried) {
        waits.add((problem, tried));
        return Duration.zero;
      },
    ).run();
    expect(waits, [
      (DownloadProblem.unreachable, 1),
      (DownloadProblem.unreachable, 2),
    ]);
  });

  test('asks again at once after a change of the network', () async {
    var asked = 0;
    answer = (_) {
      // The first two hang, as on a network that is gone.
      if (++asked == 2) scheduleMicrotask(worker.changeNetwork);
      return asked > 2
          ? Future.syncValue(http.Response('image', 200))
          : Completer<http.Response>().future;
    };
    await add('1');
    expect(await worker.run(), QueueEnd.finished);
    expect(requests, hasLength(8));
    expect((await all()).single.state, DownloadState.ready);
  });

  test(
    'a file that still comes goes on after a change of the network',
    () async {
      final files = <String>[];
      final patient = QueueWorker(
        queue: queue,
        newClient: () => MockClient.streaming((sent, _) async {
          files.add(sent.url.path);
          return http.StreamedResponse(
            Stream.periodic(
              const Duration(milliseconds: 10),
              (_) => [1],
            ).take(40),
            200,
          );
        }),
        unfinished: worker.unfinished,
        connection: worker.connection,
        settings: worker.settings,
        freeBytes: worker.freeBytes,
        onRound: worker.onRound,
        lookEvery: worker.lookEvery,
        timeToAnswer: const Duration(milliseconds: 200),
      );
      await add('1');
      final end = patient.run();
      await until(() async => files.length == 2);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      patient.changeNetwork();
      expect(await end, QueueEnd.finished);
      expect(files.toSet(), hasLength(files.length));
    },
  );

  test('goes on without a page that the server can not read', () async {
    answer = (request) async => request.url.path.endsWith('/pages/1')
        ? http.Response(
            '{"type":"https://getbayun.com/problems/page-unreadable"}',
            500,
          )
        : http.Response('image', 200);
    await add('1');
    await worker.run();
    expect((await all()).single.state, DownloadState.ready);
    expect(paths().where((path) => path.endsWith('/pages/1')), hasLength(1));
  });

  test('keeps nothing of a file that broke', () async {
    answer = (_) async => throw http.ClientException('broken');
    await add('1');
    await worker.run();
    expect((await all()).single.pagesReady, 0);
  });

  test(
    'stops for a full device and for a server that asks to sign in',
    () async {
      await add('1');
      free = 1000;
      await worker.run();
      expect(requests, isEmpty);
      expect((await all()).single.problem, DownloadProblem.noSpace);

      free = 1000 * 1000 * 1000;
      answer = (_) async => http.Response(
        '{"type":"https://getbayun.com/problems/unauthorized"}',
        401,
      );
      await queue.resumeAll(server);
      await worker.run();
      expect((await all()).single.problem, DownloadProblem.signedOut);
    },
  );

  test('pauses everything and breaks the requests', () async {
    answer = (_) => Completer<http.Response>().future;
    await add('1');
    await add('2');
    final end = worker.run();
    await pumpEventQueue();
    worker.pauseAll();
    expect(await end, QueueEnd.paused);
    expect(queue.isPaused, true);
    for (final one in await all()) {
      expect(one.state, DownloadState.paused);
    }
  });

  test('a pause after the last file leaves nothing to resume', () async {
    await add('1');
    answer = (request) async {
      if (requests.length == 6) scheduleMicrotask(worker.pauseAll);
      return http.Response('image', 200);
    };
    expect(await worker.run(), QueueEnd.finished);
    expect((await all()).single.thumbnails, DownloadState.ready);
    // Only a person ends it, also for what comes later.
    expect(queue.isPaused, true);
  });

  test('hears of a pause in the app', () async {
    answer = (request) => request.url.path.endsWith('/pages/0')
        ? Future.syncValue(http.Response('image', 200))
        : Completer<http.Response>().future;
    await add('1');
    final end = worker.run();
    await until(() async => (await all()).single.pagesReady == 1);
    await queue.pauseAll();
    expect(await end, QueueEnd.paused);
    expect(rounds.last.done, 1);
    expect((await all()).single.state, DownloadState.paused);
  });

  test('leaves a comic that the app deletes, and goes on', () async {
    answer = (request) => request.url.path.contains('/renditions/1/')
        ? Completer<http.Response>().future
        : Future.syncValue(http.Response('image', 200));
    await add('1');
    await add('2');
    final end = worker.run();
    await until(() async => requests.isNotEmpty);
    await queue.remove((await all()).first.id);
    expect(await end, QueueEnd.finished);
    expect((await all()).single.state, DownloadState.ready);
  });

  test('pages do not wait for thumbnails', () async {
    var isSlow = true;
    answer = (request) => isSlow && request.url.path.endsWith('/thumbnail')
        ? Completer<http.Response>().future
        : Future.syncValue(http.Response('image', 200));
    await add('1');
    final end = worker.run();
    await until(() async => (await all()).single.state == DownloadState.ready);
    await add('2');
    await until(() async => (await all()).last.state == DownloadState.ready);
    isSlow = false;
    worker.stop();
    expect(await end, QueueEnd.stopped);
  });

  test('goes on when files come while it looks for the next ones', () async {
    final slow = QueueWorker(
      queue: _SlowQueue(database, Directory('${folder.path}/downloads')),
      newClient: worker.newClient,
      unfinished: worker.unfinished,
      connection: worker.connection,
      settings: worker.settings,
      freeBytes: worker.freeBytes,
      onRound: worker.onRound,
      lookEvery: worker.lookEvery,
    );
    answer = (_) => Future.delayed(
      const Duration(milliseconds: 20),
      () => http.Response('image', 200),
    );
    await add('1');
    expect(await slow.run(), QueueEnd.finished);
    expect((await all()).single.thumbnails, DownloadState.ready);
  });

  test('stops without a change in the queue', () async {
    answer = (_) => Completer<http.Response>().future;
    await add('1');
    final end = worker.run();
    await pumpEventQueue();
    worker.stop();
    expect(await end, QueueEnd.stopped);
    expect((await all()).single.state, DownloadState.waiting);
    expect(queue.isPaused, false);
  });

  test('cancels one comic and goes on with the next', () async {
    answer = (request) => request.url.path.contains('/renditions/1/')
        ? Completer<http.Response>().future
        : Future.syncValue(http.Response('image', 200));
    await add('1');
    await add('2');
    final end = worker.run();
    await pumpEventQueue();
    worker.cancelCurrent();
    expect(await end, QueueEnd.finished);
    final left = (await all()).single;
    expect(left.work.id, '2');
    expect(left.state, DownloadState.ready);
  });

  test('sends nothing without a connection', () async {
    await add('1');
    connection = null;
    expect(await worker.run(), QueueEnd.disconnected);
    expect(requests, isEmpty);
  });
}
