// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:math';

import 'package:api_client/api_client.dart';
import 'package:bayun/data/server.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A work that someone has just stopped reading, with its series.
@immutable
class ClosedWork {
  const new({required this.id, required this.series});

  final String id;
  final Set<String> series;
}

/// The last closed work, once the server knows the place in it. Lists that show
/// progress load again when it changes.
final closedWorkProvider = NotifierProvider<ClosedWorkNotifier, ClosedWork?>(
  ClosedWorkNotifier.new,
);

class ClosedWorkNotifier extends Notifier<ClosedWork?> {
  @override
  ClosedWork? build() => null;

  // A method says better than a setter that something happened.
  // ignore: use_setters_to_change_properties
  void report(ClosedWork work) => state = work;
}

/// Lives longer than the reader, so that the last place reaches the server also
/// after the reader closes. It keeps the profile that it began with.
final progressRepositoryProvider = Provider<ProgressRepository>((ref) {
  final repository = ProgressRepository(
    ref.watch(apiProvider),
    onClosed: (work) {
      if (ref.mounted) ref.read(closedWorkProvider.notifier).report(work);
    },
  );
  ref.onDispose(repository.dispose);
  return repository;
});

/// Sends places and sessions, and tries again when the server can't be reached.
// shortcut: what waits is lost when the app ends without a connection. Offline
// reading brings a database for it.
class ProgressRepository {
  new(this._api, {required this.onClosed});

  final BayunApi _api;
  final void Function(ClosedWork work) onClosed;

  /// The latest place in each rendition that the server doesn't know yet.
  final _places = <String, Report>{};

  /// Reports of the last page, which finish a reading. A later place must not
  /// replace them.
  final _finished = <({String rendition, Report report})>[];
  final _sessions = <({String rendition, Session session})>[];
  final _closed = <ClosedWork>[];

  Timer? _timer;
  bool _isSending = false;
  bool _isDisposed = false;
  int _failures = 0;

  /// How long someone stays on a page before the place is worth sending.
  static const pause = Duration(milliseconds: 1500);

  /// A request that got lost, for example when the network changed, must not
  /// hold the others.
  static const _patience = Duration(seconds: 15);

  /// The place in a rendition that waits for the server.
  Report? waiting(String rendition) => _places[rendition];

  /// Remembers that someone is on [page], counted from 0.
  void savePlace(String rendition, int page, {required bool isLast}) {
    final report = _places[rendition] = Report(
      position: _position(page),
      readAt: clock.now().toUtc(),
    );
    if (isLast) _finished.add((rendition: rendition, report: report));
    // After a failure the next attempt already has its time.
    if (_failures == 0) _sendAfter(pause);
  }

  void saveSession(
    String rendition, {
    required DateTime startedAt,
    required DateTime endedAt,
    required int firstPage,
    required int lastPage,
  }) => _sessions.add((
    rendition: rendition,
    session: Session(
      clientId: _newId(),
      startedAt: startedAt.toUtc(),
      endedAt: endedAt.toUtc(),
      startPosition: _position(firstPage),
      endPosition: _position(lastPage),
    ),
  ));

  /// Sends what waits, then says that [work] was closed.
  void close(ClosedWork work) {
    _closed.add(work);
    // Not at once, because the reader is just being disposed.
    unawaited(Future.microtask(send));
  }

  /// Sends everything that waits.
  Future<void> send() async {
    _timer?.cancel();
    if (_isSending) return;
    _isSending = true;
    try {
      while (await _sendNext()) {}
      _failures = 0;
      _closed
        ..forEach(onClosed)
        ..clear();
      // Any problem that isn't an answer to this one report.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      _failures++;
      if (!_isDisposed) {
        _sendAfter(Duration(seconds: min(5 << min(_failures, 4), 60)));
      }
    } finally {
      _isSending = false;
    }
  }

  /// Says whether there was something to send.
  Future<bool> _sendNext() async {
    if (_finished.firstOrNull case (:final rendition, :final report)?) {
      await _sendPlace(rendition, report);
      _finished.removeAt(0);
    } else if (_places.entries.firstOrNull case final place?) {
      await _sendPlace(place.key, place.value);
    } else if (_sessions.firstOrNull case (:final rendition, :final session)?) {
      await _unlessRefused(
        () => _api.reading.saveSession(id: rendition, body: session),
      );
      _sessions.removeAt(0);
    } else {
      return false;
    }
    return true;
  }

  Future<void> _sendPlace(String rendition, Report report) async {
    await _unlessRefused(
      () => _api.reading.saveProgress(id: rendition, body: report),
    );
    // Someone can have turned the page meanwhile.
    if (identical(_places[rendition], report)) _places.remove(rendition);
  }

  /// The same report would be refused again, for example when the comic isn't
  /// on the server any more.
  static Future<void> _unlessRefused(Future<void> Function() send) async {
    try {
      await send().timeout(_patience);
    } on ApiException catch (error) {
      if (!const {400, 404, 409, 422}.contains(error.status)) rethrow;
    }
  }

  void _sendAfter(Duration time) {
    _timer?.cancel();
    _timer = Timer(time, () => unawaited(send()));
  }

  /// Tries for the last time, because the profile or the server changes.
  void dispose() {
    _isDisposed = true;
    unawaited(send());
  }

  static Position _position(int page) =>
      Position(index: page, type: PositionKind.page);

  static String _newId() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }
}
