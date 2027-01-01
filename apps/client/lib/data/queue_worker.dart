// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:bayun/data/comics.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/download_queue.dart';
import 'package:bayun/data/download_settings.dart';
import 'package:bayun/data/downloads.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// How [QueueWorker.run] ended.
enum QueueEnd {
  /// Nothing waits any more.
  finished,

  /// Someone paused it, with the button or in the app.
  paused,

  /// [QueueWorker.stop] came first.
  stopped,

  /// The device isn't connected to a server.
  disconnected,
}

/// Downloads everything that waits in the queue, several files at a time
/// (ADR-0101). Every file has another place until it is whole, so it can stop
/// at any time and go on later.
class QueueWorker {
  new({
    required this.queue,
    required this.newClient,
    required this.unfinished,
    required this.connection,
    required this.settings,
    required this.freeBytes,
    required this.onRound,
    this.pauseBefore = _pauseBefore,
    this.lookEvery = const Duration(seconds: 1),
    this.timeToAnswer = const Duration(seconds: 3),
  });

  final DownloadQueue queue;

  /// Makes another one after every change of the network.
  final http.Client Function() newClient;

  /// The place of files that aren't whole, on the same storage as the others.
  final Directory unfinished;

  /// Both are read again all the time, because the app can change them.
  final Future<Connection?> Function() connection;
  final Future<DownloadSettings> Function() settings;

  final int Function() freeBytes;

  /// Hears what is being downloaded, before every file.
  final Future<void> Function(CurrentDownload download) onRound;

  /// How long to wait after the try number `tried`.
  final Duration Function(DownloadProblem problem, int tried) pauseBefore;

  /// A server that starts again needs about a minute.
  static Duration _pauseBefore(DownloadProblem problem, int tried) =>
      problem == DownloadProblem.unreachable
      ? Duration(seconds: tried == 1 ? 15 : 60)
      : Duration(seconds: 2 * tried);

  /// How often to look at what the app has changed in the queue.
  final Duration lookEvery;

  /// How long a file on its way can be silent after a change of the network.
  final Duration timeToAnswer;

  static const _tries = 3;
  static const int _spaceToLeave = 500 * 1000 * 1000;

  /// The server makes one at a time (ADR-0093), and the other waits for it.
  static const _thumbnailsAtOnce = 2;

  /// How long the server can be silent. A thumbnail of a large page can take it
  /// a minute, and asking again would start from the beginning.
  static const _patience = Duration(seconds: 60);
  static const _patienceForThumbnails = Duration(minutes: 5);

  final _running = <String, Future<void>>{};

  /// The folders of the thumbnails among them, by ID.
  final _thumbnails = <String, String>{};

  late http.Client _client = newClient();
  var _networkChange = Completer<void>();
  final _requests = <_Request>{};

  /// Ends the files of a comic, by its folder.
  final _aborts = <String, Completer<void>>{};
  var _wake = Completer<void>();
  var _isCancelled = false;
  CurrentDownload? _last;
  QueueEnd? _end;

  /// Leaves what isn't whole. [run] ends soon.
  void stop() => _finish(QueueEnd.stopped);

  /// After [run].
  void close() => _client.close();

  /// Pauses everything that waits. [run] ends soon.
  void pauseAll() => _finish(QueueEnd.paused);

  /// Takes the comic that is being downloaded out of the queue. One that can be
  /// read already stays.
  void cancelCurrent() {
    _isCancelled = true;
    _wakeUp();
  }

  /// Asks again for the files that don't come any more. Connections of the
  /// network before can be dead without an error, but they can also go on, for
  /// example through a VPN.
  void changeNetwork() {
    final change = _networkChange;
    _networkChange = Completer();
    final before = _client;
    _client = newClient();
    change.complete();
    final heard = {for (final one in _requests) one: one.heard};
    Timer(timeToAnswer, () {
      for (final MapEntry(key: one, value: heard) in heard.entries) {
        if (one.heard == heard) one.end();
      }
    });
    unawaited(
      Future.wait([for (final one in heard.keys) one.ended])
          .then((_) => before.close()),
    );
  }

  void _finish(QueueEnd end) {
    _end ??= end;
    for (final abort in _aborts.values) {
      if (!abort.isCompleted) abort.complete();
    }
    _wakeUp();
  }

  void _wakeUp() {
    if (!_wake.isCompleted) _wake.complete();
  }

  Future<QueueEnd> run() async {
    String? server;
    while (_end == null) {
      _wake = Completer();
      final now = await connection();
      if (now?.token == null) {
        _finish(QueueEnd.disconnected);
        break;
      }
      server = now!.server.toString();
      if (_isCancelled) await _cancel(server);
      await _leaveOthers(await queue.waitingFolders(server));
      final wasIdle = _running.isEmpty;
      final parts = await _next(server, (await settings()).atOnce);
      if (_end != null) break;
      if (parts.isEmpty && _running.isEmpty) {
        if (wasIdle) break;
        // The last ones ended meanwhile, and now there can be more to do.
        continue;
      }
      if (await queue.current(server) case final current?) await _tell(current);
      for (final part in parts) {
        _start(part, server, now.token!);
      }
      await Future.any([
        ..._running.values,
        _wake.future,
        Future<void>.delayed(lookEvery),
      ]);
    }
    await Future.wait(_running.values.toList());
    final end = _end ?? QueueEnd.finished;
    if (end != QueueEnd.finished && end != QueueEnd.paused) return end;
    if (end == QueueEnd.paused) await queue.pauseServer(server!);
    if (server != null) await queue.completePaused(server);
    final last = _last;
    final paused = last == null ? null : await queue.paused(last.id);
    if (paused == null) return QueueEnd.finished;
    await _tell(paused);
    return QueueEnd.paused;
  }

  /// Pages don't wait for thumbnails.
  Future<List<DownloadPart>> _next(String server, int atOnce) async {
    final free = atOnce - (_running.length - _thumbnails.length);
    final parts = await queue.next(
      server,
      active: _running.keys.toSet(),
      count: free,
    );
    final pages = [
      for (final part in parts)
        if (!part.isThumbnail) part,
    ];
    if (pages.isNotEmpty) {
      for (final folder in _thumbnails.values.toSet()) {
        await _leave(folder);
      }
      return pages;
    }
    final few = min(_thumbnailsAtOnce, free) - _thumbnails.length;
    return parts.take(max(0, few)).toList();
  }

  Future<void> _tell(CurrentDownload now) async {
    final last = _last;
    if (last != null &&
        (last.id, last.isReady, last.done) == (now.id, now.isReady, now.done)) {
      return;
    }
    _last = now;
    await onRound(now);
  }

  /// Ends the files of comics that the app has paused or deleted meanwhile.
  Future<void> _leaveOthers(Set<String> waiting) async {
    for (final folder in _aborts.keys.toList()) {
      if (waiting.contains(folder)) continue;
      await _leave(folder);
    }
  }

  /// Completes when nothing of it is being downloaded.
  Future<void> _leave(String folder) async {
    final abort = _aborts.remove(folder);
    if (abort != null && !abort.isCompleted) abort.complete();
    await Future.wait([
      for (final MapEntry(:key, :value) in _running.entries.toList())
        if (key.startsWith('$folder.')) value,
    ]);
  }

  Future<void> _cancel(String server) async {
    _isCancelled = false;
    final current = await queue.current(server);
    if (current == null || current.isReady) return;
    // A file that comes later would bring the folder back.
    await _leave(current.folder);
    await queue.remove(current.id);
  }

  void _start(DownloadPart part, String server, String token) {
    final abort = _aborts[part.folder] ??= Completer();
    if (_end != null && !abort.isCompleted) abort.complete();
    if (part.isThumbnail) _thumbnails[part.id] = part.folder;
    _running[part.id] = _download(part, server, token, abort).whenComplete(() {
      // Without the future that it returns. That one would wait for itself.
      unawaited(_running.remove(part.id));
      _thumbnails.remove(part.id);
    });
  }

  Future<void> _download(
    DownloadPart part,
    String server,
    String token,
    Completer<void> abort,
  ) async {
    for (var tried = 1; !abort.isCompleted; tried++) {
      final change = _networkChange;
      final failure = freeBytes() < _spaceToLeave
          ? const _Failure(DownloadProblem.noSpace, isFinal: true)
          : await _try(part, token, abort.future);
      if (failure == null || abort.isCompleted) return;
      if (change.isCompleted && !failure.isFinal) {
        // It isn't the server's fault, so all the tries are there again.
        tried = 0;
        continue;
      }
      if (failure.isFinal || tried == _tries) {
        return await queue.failed(
          server,
          part.id,
          failure.problem,
          answer: failure.answer,
        );
      }
      await Future.any([
        Future<void>.delayed(pauseBefore(failure.problem, tried)),
        abort.future,
        change.future,
      ]);
    }
  }

  /// `null` when the file is here.
  Future<_Failure?> _try(
    DownloadPart part,
    String token,
    Future<void> abort,
  ) async {
    final sent = _Request();
    _requests.add(sent);
    final patience = part.isThumbnail ? _patienceForThumbnails : _patience;
    final file = File('${unfinished.path}/${part.id}');
    try {
      final request =
          http.AbortableRequest(
              'GET',
              part.address,
              abortTrigger: Future.any([abort, sent.ended]),
            )
            ..headers.addAll({
              'Authorization': 'Bearer $token',
              'X-Profile-Id': part.profile,
              ...ComicRepository.formats,
            });
      final response = await _client.send(request).timeout(patience);
      final bytes = response.stream.timeout(patience);
      if (response.statusCode != HttpStatus.ok) {
        final answer = await http.ByteStream(bytes).bytesToString();
        return _failureOf(response.statusCode, answer);
      }
      await file.create(recursive: true);
      final writing = await file.open(mode: FileMode.writeOnly);
      try {
        await for (final some in bytes) {
          sent.heard++;
          await writing.writeFrom(some);
        }
      } finally {
        await writing.close();
      }
      final folder = await queue.folderOf(part.folder).create(recursive: true);
      await file.rename('${folder.path}/${part.name}');
      return null;
    } on FileSystemException catch (error) {
      return _Failure(
        error.osError?.errorCode == _diskFull
            ? DownloadProblem.noSpace
            : DownloadProblem.unknown,
        isFinal: error.osError?.errorCode == _diskFull,
      );
    } on Exception {
      // No connection, a broken one, or no answer for too long.
      return const _Failure(DownloadProblem.unreachable);
    } finally {
      _requests.remove(sent);
      sent.end();
    }
  }

  /// `ENOSPC` of Linux.
  static const _diskFull = 28;
}

/// A file on its way.
class _Request {
  /// How many pieces have come.
  int heard = 0;

  final _ended = Completer<void>();

  Future<void> get ended => _ended.future;

  void end() {
    if (!_ended.isCompleted) _ended.complete();
  }
}

/// Why a file didn't come.
@immutable
class _Failure {
  const new(this.problem, {this.answer, this.isFinal = false});

  final DownloadProblem problem;

  /// What the server said.
  final String? answer;

  /// Whether another try can't help.
  final bool isFinal;
}

/// What an answer without a file means.
_Failure _failureOf(int status, String answer) {
  final isFromBayun = answer.contains('/problems/');
  return switch (status) {
    HttpStatus.notFound => _Failure(
      DownloadProblem.notFound,
      answer: answer,
      isFinal: true,
    ),
    // Without a problem from Bayun, a proxy can be asking for a password.
    HttpStatus.unauthorized when isFromBayun => const _Failure(
      DownloadProblem.signedOut,
      isFinal: true,
    ),
    HttpStatus.badGateway ||
    HttpStatus.serviceUnavailable ||
    HttpStatus.gatewayTimeout => const _Failure(DownloadProblem.unreachable),
    _ => _Failure(
      DownloadProblem.unknown,
      answer: answer,
      isFinal: answer.contains('/problems/page-unreadable'),
    ),
  };
}
