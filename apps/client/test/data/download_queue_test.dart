// SPDX-License-Identifier: MPL-2.0

import 'dart:io';

import 'package:api_client/models.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:bayun/data/comics.dart';
import 'package:bayun/data/database/database.dart';
import 'package:bayun/data/download_queue.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/downloads_device.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const server = 'https://bayun.example.org';
const tavi = '1';
const mira = '2';

FullWork work(String id) => FullWork(
  id: id,
  title: 'Volume $id',
  editions: const [],
  series: const [],
  firstPublished: null,
);

FullRendition rendition(String id, {int pages = 3}) => FullRendition.fromJson({
  'id': id,
  'kind': 'comic',
  'format': 'cbz',
  'capabilities': ['pages'],
  'cover': null,
  'page_settings': null,
  'right_to_left': false,
  'progress': {
    'fraction': 0,
    'last_finished_at': null,
    'position': null,
    'is_read': false,
    'times_read': 0,
    'updated_at': null,
  },
  'pages': [
    for (var page = 0; page < pages; page++) {'width': 800, 'height': 1200},
  ],
});

void main() {
  // Every test has its own database.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory folder;
  late DownloadQueue queue;
  late AppDatabase database;

  setUp(() async {
    final place = await Directory.systemTemp.createTemp('bayun');
    folder = await Directory('${place.path}/downloads').create();
    database = AppDatabase(NativeDatabase.memory());
    queue = DownloadQueue(database, folder);
    addTearDown(() async {
      await database.close();
      await place.delete(recursive: true);
    });
  });

  /// Puts the pages of a download in its folder. The server can't read the one
  /// with the number [empty].
  Future<void> finish(String id, {int? empty}) async {
    final parts = await queue.next(server, active: {}, count: 100);
    for (final part in parts.where((part) => part.folder.endsWith('-$id'))) {
      if (!part.name.startsWith('page-')) continue;
      final file = File('${folder.path}/${part.folder}/${part.name}');
      await file.create(recursive: true);
      if (part.name != 'page-$empty') await file.writeAsBytes([1, 2, 3]);
    }
    await queue.next(server, active: {}, count: 1);
  }

  Future<void> add(String id, {String profile = tavi}) => queue.add(
    server: server,
    profile: profile,
    work: work(id),
    rendition: rendition(id),
  );

  Future<List<DownloadPart>> next({
    int count = 3,
    Set<String> active = const {},
  }) => queue.next(server, active: active, count: count);

  /// Does what the downloader does with a finished file.
  void arrive(DownloadPart part) =>
      File('${folder.path}/${part.folder}/${part.name}')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);

  Future<void> downloadAll() async {
    while (true) {
      final parts = await next();
      if (parts.isEmpty) return;
      parts.forEach(arrive);
    }
  }

  Future<List<Download>> all([String profile = tavi]) =>
      queue.all(server, profile);

  test('hands out the pages in order, then thumbnails, each once', () async {
    await add('12');
    final first = await next();
    expect(first.map((part) => part.name), ['page-0', 'page-1', 'page-2']);
    expect('${first.first.address}', '$server/api/v1/renditions/12/pages/0');
    arrive(first.first);
    final active = {first[1].id, first[2].id};
    final second = await next(count: 1, active: active);
    expect(second, isEmpty);
    expect((await all()).single.pagesReady, 1);
    first.skip(1).forEach(arrive);
    expect((await next(count: 1)).single.name, 'small-0');
  });

  test('a finished download is ready and knows its size', () async {
    await add('12');
    await downloadAll();
    final ready = (await all()).single;
    expect(ready.state, DownloadState.ready);
    expect(ready.bytes, 6 * 3);
    expect(ready.pagesReady, 3);
    expect(ready.work.title, 'Volume 12');
    expect(await queue.hasWaiting(server), isFalse);
  });

  test('is ready with all pages, and thumbnails come after', () async {
    await add('12');
    await add('13');
    (await next()).forEach(arrive);
    // The pages of the next one come before the thumbnails of this one.
    final second = await next();
    expect(second.map((part) => part.name), ['page-0', 'page-1', 'page-2']);
    var first = (await all()).last;
    expect(first.state, DownloadState.ready);
    expect(first.thumbnails, DownloadState.waiting);
    expect(first.thumbnailsReady, 0);
    second.forEach(arrive);
    arrive((await next(count: 1)).single);
    first = (await all()).firstWhere((one) => one.work.id == '12');
    expect(first.thumbnailsReady, 1);
    expect(first.pagesReady, 3);
    expect(await queue.hasWaiting(server), isTrue);
  });

  test('thumbnails that do not come break nothing', () async {
    await add('12');
    (await next()).forEach(arrive);
    final part = (await next(count: 1)).single;
    await queue.failed(server, part.id, DownloadProblem.unreachable);
    expect(await next(), isEmpty);
    final comic = (await all()).single;
    expect(comic.state, DownloadState.ready);
    expect(comic.problem, isNull);
    expect(comic.thumbnails, DownloadState.failed);
    // As the next start of the app does.
    await queue.retryThumbnails();
    expect((await next(count: 1)).single.name, 'small-0');
    await queue.pauseAll();
    expect(await next(), isEmpty);
    await queue.resumeAll(server);
    expect(await next(), hasLength(3));
  });

  test('goes on with what is missing after a break', () async {
    await add('12');
    (await next(count: 2)).forEach(arrive);
    expect((await next(count: 1)).single.name, 'page-2');
  });

  test('keeps the order and moves to the front', () async {
    await add('12');
    await add('13');
    await add('14');
    await queue.moveToFront((await all()).last.id);
    expect((await all()).map((one) => one.work.id), ['14', '12', '13']);
    expect((await next(count: 1)).single.address.path, contains('/14/'));
  });

  test('a pause holds all profiles and what comes later', () async {
    await add('12');
    await add('12', profile: mira);
    final part = (await next(count: 1)).single;
    await queue.failed(server, part.id, DownloadProblem.unreachable);
    await queue.pauseAll();
    await add('13');
    await queue.retry((await all()).first.id);
    expect(await next(), isEmpty);
    expect(await queue.hasWaiting(server), isFalse);
    for (final one in [...await all(), ...await queue.all(server, mira)]) {
      expect(one.isMoving, isFalse);
    }
    await queue.sweep();
    expect(queue.isPaused, isTrue);
    await queue.resumeAll(server);
    expect((await next(count: 1)).single.address.path, contains('/12/'));
  });

  test('signing out ends the pause', () async {
    await add('12');
    await queue.pauseAll();
    await queue.clear(server);
    expect(queue.isPaused, isFalse);
  });

  test('takes over the pause of an earlier version', () async {
    await add('12');
    await queue.adoptOldPauses();
    expect(queue.isPaused, isFalse);
    await database
        .update(database.downloads)
        .write(DownloadsCompanion(state: Value(DownloadState.paused.name)));
    await queue.adoptOldPauses();
    expect(queue.isPaused, isTrue);
    await queue.resumeAll(server);
    expect(await next(), isNotEmpty);
  });

  test('counts the pages that still come, until a pause', () async {
    await add('12');
    final before = await queue.pagesLeft(server);
    expect(before, greaterThan(1));
    arrive((await next(count: 1)).single);
    expect(await queue.pagesLeft(server), before - 1);
    await queue.pauseAll();
    expect(await next(), isEmpty);
    expect(await queue.pagesLeft(server), 0);
  });

  test('a page that the server refuses for good stops nothing', () async {
    await add('12');
    for (final part in await next()) {
      if (part.name != 'page-0') {
        arrive(part);
        continue;
      }
      await queue.failed(
        server,
        part.id,
        DownloadProblem.unknown,
        answer: '{"type":"https://getbayun.com/problems/page-unreadable"}',
      );
    }
    await downloadAll();
    expect((await all()).single.state, DownloadState.ready);
  });

  test('a failed comic lets the next one go, and can be tried again', () async {
    await add('12');
    await add('13');
    final part = (await next(count: 1)).single;
    await queue.failed(server, part.id, DownloadProblem.unreachable);
    final failed = (await all()).first;
    expect(failed.state, DownloadState.failed);
    expect(failed.problem, DownloadProblem.unreachable);
    expect((await next(count: 1)).single.address.path, contains('/13/'));

    // Only a person who asks for this one tries it again.
    await queue.resumeAll(server);
    expect((await all()).first.state, DownloadState.failed);
    await queue.retry(failed.id);
    expect((await all()).first.state, DownloadState.waiting);
    expect((await all()).first.problem, isNull);
  });

  test('without space everything waits for a person', () async {
    await add('12');
    await add('13');
    final part = (await next(count: 1)).single;
    await queue.failed(server, part.id, DownloadProblem.noSpace);
    expect(await next(), isEmpty);
    expect((await all()).map((one) => one.state), [
      DownloadState.paused,
      DownloadState.paused,
    ]);
  });

  test('profiles share the files, and the last one deletes them', () async {
    await add('12');
    await downloadAll();
    await add('12', profile: mira);
    expect(await next(), isEmpty);
    expect((await all(mira)).single.state, DownloadState.ready);

    await queue.remove((await all()).single.id);
    expect(folder.listSync(), hasLength(1));
    await queue.remove((await all(mira)).single.id);
    expect(folder.listSync(), isEmpty);
  });

  test('a file that comes after cancelling is swept away', () async {
    await add('12');
    final late = (await next(count: 1)).single;
    await queue.remove((await all()).single.id);
    arrive(late);
    await add('12');
    expect((await all()).single.pagesReady, 0);
    await queue.sweep();
    expect(folder.listSync(), isEmpty);
  });

  test('a refused file that comes after cancelling changes nothing', () async {
    await add('12');
    final late = (await next(count: 1)).single;
    await queue.remove((await all()).single.id);
    await queue.failed(
      server,
      late.id,
      DownloadProblem.unknown,
      answer: '/problems/page-unreadable',
    );
    expect(folder.listSync(), isEmpty);
  });

  test('clears only what is from the server', () async {
    await add('12');
    await add('12', profile: mira);
    await queue.add(
      server: 'https://other.example.org',
      profile: tavi,
      work: work('12'),
      rendition: rendition('12'),
    );
    await queue.clear(server);
    expect(await all(), isEmpty);
    expect(await all(mira), isEmpty);
    expect(await queue.all('https://other.example.org', tavi), hasLength(1));
  });

  test('gives a copy to read once all pages are here', () async {
    await add('1');
    await add('2', profile: mira);
    expect(await queue.copy(server, tavi, '1'), isNull);
    await finish('1');
    final copy = (await queue.copy(server, tavi, '1'))!;
    expect(copy.work.title, 'Volume 1');
    expect(await copy.page(2), isNotEmpty);
    expect(await copy.page(3), isNull);
    expect(await copy.thumbnail(0), isNull);
    // The other profile can't read it, and it has another comic.
    expect(await queue.copy(server, mira, '1'), isNull);
    expect(await queue.copy(server, tavi, '2'), isNull);
    expect(await queue.copy('https://other.example.org', tavi, '1'), isNull);
  });

  test('a page that the server can not read is not in the copy', () async {
    await add('1');
    await finish('1', empty: 1);
    final copy = (await queue.copy(server, tavi, '1'))!;
    expect(await copy.page(0), isNotEmpty);
    expect(await copy.page(1), isNull);
  });

  test('remembers the place for the next time', () async {
    await add('1');
    await finish('1');
    final before = rendition('1');
    final place = ReadingProgress.fromJson({
      ...before.progress.toJson(),
      'position': {'type': 'page', 'index': 1},
      'updated_at': '2026-12-30T12:00:00.000Z',
    });
    await queue.remember(server, tavi, before.withPlace(place, null));
    final copy = (await queue.copy(server, tavi, '1'))!;
    expect(copy.rendition.progress.position?.index, 1);
    expect(copy.rendition.pages, hasLength(3));
  });

  test('knows why a file did not come', () {
    final task = DownloadTask(url: server);
    DownloadProblem? problem(TaskException error, {String? body}) =>
        problemOf(TaskStatusUpdate(task, TaskStatus.failed, error, body));
    expect(
      problem(TaskFileSystemException('Insufficient space to store it')),
      DownloadProblem.noSpace,
    );
    expect(
      problem(TaskFileSystemException('unexpected end of stream')),
      DownloadProblem.unreachable,
    );
    const refusal = '{"type":"https://getbayun.com/problems/unauthorized"}';
    expect(
      problem(TaskHttpException('', 401), body: refusal),
      DownloadProblem.signedOut,
    );
    expect(problem(TaskHttpException('', 401)), DownloadProblem.unknown);
    expect(problem(TaskHttpException('', 503)), DownloadProblem.unreachable);
    expect(problem(TaskConnectionException('')), DownloadProblem.unreachable);
    expect(
      problemOf(TaskStatusUpdate(task, TaskStatus.notFound)),
      DownloadProblem.notFound,
    );
    expect(problemOf(TaskStatusUpdate(task, TaskStatus.complete)), isNull);
  });

  test('Dart calls the Kotlin code that is there', () {
    final kotlin = File(
      'android/app/src/main/kotlin/com/getbayun/app/BayunApplication.kt',
    ).readAsStringSync();
    expect(kotlin, contains('package com.getbayun.app'));
    expect(backgroundPlugins, 'com/getbayun/app/BackgroundPlugins');
    expect(kotlin, contains('object BackgroundPlugins'));
    expect(kotlin, contains('fun attach(engineId: Long)'));
  });
}
