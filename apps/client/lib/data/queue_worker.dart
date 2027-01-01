// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:io';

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

  /// Someone pressed Pause.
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
    required this.client,
    required this.unfinished,
    required this.connection,
    required this.settings,
    required this.freeBytes,
    required this.onRound,
    this.pauseBefore = _pauseBefore,
  });

  final DownloadQueue queue;
  final http.Client client;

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

  static const _tries = 3;
  static const int _spaceToLeave = 500 * 1000 * 1000;

  /// How long the server can be silent. It can need a while for a thumbnail.
  static const _patience = Duration(seconds: 60);

  final _running = <String, Future<void>>{};

  /// Ends the files of a comic, by its folder.
  final _aborts = <String, Completer<void>>{};
  var _wake = Completer<void>();
  var _isCancelled = false;
  QueueEnd? _end;

  /// Leaves what isn't whole. [run] ends soon.
  void stop() => _finish(QueueEnd.stopped);

  /// Pauses everything that waits. [run] ends soon.
  void pauseAll() => _finish(QueueEnd.paused);

  /// Takes the comic that is being downloaded out of the queue. One that can be
  /// read already stays.
  void cancelCurrent() {
    _isCancelled = true;
    _wakeUp();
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
      final parts = await queue.next(
        server,
        active: _running.keys.toSet(),
        count: (await settings()).atOnce - _running.length,
      );
      if (_end != null) break;
      if (parts.isEmpty && _running.isEmpty) return QueueEnd.finished;
      if (await queue.current(server) case final current?) {
        await onRound(current);
      }
      for (final part in parts) {
        _start(part, server, now.token!);
      }
      await Future.any([..._running.values, _wake.future]);
    }
    await Future.wait(_running.values.toList());
    if (_end == QueueEnd.paused && server != null) {
      // Files that came just now can be the last ones of a comic.
      await queue.next(server, active: {}, count: 1);
      final current = await queue.current(server);
      if (current == null) return QueueEnd.finished;
      await onRound(current);
      await queue.pauseServer(server);
    }
    return _end!;
  }

  Future<void> _cancel(String server) async {
    _isCancelled = false;
    final current = await queue.current(server);
    if (current == null || current.isReady) return;
    _aborts.remove(current.folder)?.complete();
    // A file that comes later would bring the folder back.
    await Future.wait([
      for (final MapEntry(:key, :value) in _running.entries.toList())
        if (key.startsWith('${current.folder}.')) value,
    ]);
    await queue.remove(current.id);
  }

  void _start(DownloadPart part, String server, String token) {
    final abort = _aborts[part.folder] ??= Completer();
    if (_end != null && !abort.isCompleted) abort.complete();
    _running[part.id] = _download(part, server, token, abort).whenComplete(() {
      // Without the future that it returns. That one would wait for itself.
      unawaited(_running.remove(part.id));
    });
  }

  Future<void> _download(
    DownloadPart part,
    String server,
    String token,
    Completer<void> abort,
  ) async {
    for (var tried = 1; !abort.isCompleted; tried++) {
      final failure = freeBytes() < _spaceToLeave
          ? const _Failure(DownloadProblem.noSpace, isFinal: true)
          : await _try(part, token, abort.future);
      if (failure == null || abort.isCompleted) return;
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
      ]);
    }
  }

  /// `null` when the file is here.
  Future<_Failure?> _try(
    DownloadPart part,
    String token,
    Future<void> abort,
  ) async {
    final over = Completer<void>();
    final file = File('${unfinished.path}/${part.id}');
    try {
      final request =
          http.AbortableRequest(
              'GET',
              part.address,
              abortTrigger: Future.any([abort, over.future]),
            )
            ..headers.addAll({
              'Authorization': 'Bearer $token',
              'X-Profile-Id': part.profile,
              ...ComicRepository.formats,
            });
      final response = await client.send(request).timeout(_patience);
      final bytes = response.stream.timeout(_patience);
      if (response.statusCode != HttpStatus.ok) {
        final answer = await http.ByteStream(bytes).bytesToString();
        return _failureOf(response.statusCode, answer);
      }
      await file.create(recursive: true);
      final writing = await file.open(mode: FileMode.writeOnly);
      try {
        await for (final some in bytes) {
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
      over.complete();
    }
  }

  /// `ENOSPC` of Linux.
  static const _diskFull = 28;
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
