// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:math';

import 'package:api_client/api_client.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/page_settings.dart';
import 'package:bayun/data/sending_plan_device.dart'
    if (dart.library.js_interop) 'package:bayun/data/sending_plan_web.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/data/server_clock.dart';
import 'package:bayun/data/waiting_store.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

/// A work that someone has just stopped reading.
@immutable
class ClosedWork {
  const new(this.work, {required this.isFinished});

  final FullWork work;

  /// Whether they came to its last page this time.
  final bool isFinished;

  String get id => work.id;

  /// The IDs of its series.
  Set<String> get series => {for (final place in work.series) place.seriesId};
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
  final connection = ref.watch(connectionProvider)!;
  final repository = ProgressRepository(
    ref.watch(apiProvider),
    store: ref.watch(waitingStoreProvider),
    clock: ref.watch(serverClockProvider),
    owner: (
      server: connection.server.toString(),
      // Nobody reads before someone chooses a profile.
      profile: connection.profileId ?? '',
    ),
    onClosed: (work) {
      if (ref.mounted) ref.read(closedWorkProvider.notifier).report(work);
    },
    onStuck: () {
      if (ref.mounted) unawaited(ref.read(planSendingProvider)(isOn: true));
    },
  );
  ref.onDispose(repository.dispose);
  return repository;
});

/// What the server should know already, but doesn't.
@immutable
class Unsent {
  const new({
    this.works = const {},
    this.series = const {},
    this.settings = const {},
    this.hasProgress = false,
  });

  /// The works with progress that waits, by their ID. The value is the page,
  /// counted from 0, or `null` when the server knows it and only misses a
  /// session.
  final Map<String, int?> works;

  /// The IDs of the series of [works].
  final Set<String> series;
  final Set<SettingsOwner> settings;

  /// Also when it isn't known of which work.
  final bool hasProgress;

  @override
  bool operator ==(Object other) =>
      other is Unsent &&
      mapEquals(other.works, works) &&
      setEquals(other.series, series) &&
      setEquals(other.settings, settings) &&
      other.hasProgress == hasProgress;

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(works.keys),
    Object.hashAllUnordered(settings),
    hasProgress,
  );
}

/// What has waited for the server so long that a person should know.
final NotifierProvider<UnsentNotifier, Unsent> unsentProvider =
    NotifierProvider.autoDispose(UnsentNotifier.new);

class UnsentNotifier extends Notifier<Unsent> {
  @override
  Unsent build() {
    if (ref.watch(connectionProvider)?.profileId == null) return const Unsent();
    final progress = ref.watch(progressRepositoryProvider);
    Future<void> look() async {
      final now = await progress.unsent();
      if (ref.mounted) state = now;
    }

    final timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(look()),
    );
    ref.onDispose(timer.cancel);
    unawaited(look());
    return const Unsent();
  }
}

/// Plans sending for when the app is closed, or takes the plan back. Tests put
/// a fake one here.
final planSendingProvider =
    Provider<Future<void> Function({required bool isOn})>((ref) => planSending);

/// Sends what waits when the app starts, when someone comes back to it and when
/// the profile changes. What can't be sent waits for the system.
final sendingProvider = Provider<void>((ref) {
  if (ref.watch(connectionProvider)?.profileId == null) return;
  final progress = ref.watch(progressRepositoryProvider);
  final listener = AppLifecycleListener(
    onResume: () => unawaited(progress.send()),
    onHide: () async {
      final plan = ref.read(planSendingProvider);
      // The reader saves its session at this moment too.
      await null;
      // Mostly this sends everything, and there is nothing to plan. The system
      // can end the app soon, so a slow server isn't worth waiting for.
      await progress.send().timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
      await plan(isOn: await progress.hasWaiting());
    },
  );
  ref.onDispose(listener.dispose);
  unawaited(progress.send());
});

/// Sends what waits for the profile of [connection], without the app. When the
/// network has just returned, a VPN to the server can still be connecting. So
/// it tries again after every [pause], and starts no new try after [patience].
Future<void> sendWaiting(
  Connection? connection, {
  List<Override> overrides = const [],
  Duration pause = const Duration(seconds: 5),
  // The system gives a minute. The last try can take 15 seconds of it.
  Duration patience = const Duration(seconds: 35),
}) async {
  if (connection?.profileId == null) return;
  final container = ProviderContainer(
    overrides: [
      savedConnectionProvider.overrideWithValue(connection),
      // The next tries are planned already, and this is one of them.
      planSendingProvider.overrideWithValue(({required isOn}) async {}),
      ...overrides,
    ],
  );
  try {
    final progress = container.read(progressRepositoryProvider);
    final time = Stopwatch()..start();
    while (await progress.hasWaiting()) {
      await progress.send();
      if (progress.problem == null || time.elapsed + pause > patience) break;
      await Future<void>.delayed(pause);
    }
  } finally {
    container.dispose();
  }
}

/// Sends places, sessions and settings of comics, and tries again when the
/// server can't be reached.
/// Everything goes to [WaitingStore] first (ADR-0098).
class ProgressRepository {
  new(
    this._api, {
    required this._store,
    required this._clock,
    required this._owner,
    required this.onClosed,
    required this.onStuck,
  });

  final BayunApi _api;
  final WaitingStore _store;
  final ServerClock _clock;
  final WaitingOwner _owner;
  final void Function(ClosedWork work) onClosed;

  /// The server doesn't take what waits. Called once until it does. Someone can
  /// close the app so fast that nothing runs any more, so hiding is too late.
  final void Function() onStuck;
  bool _isStuck = false;

  void _stuck() {
    if (_isStuck || _isDisposed) return;
    _isStuck = true;
    onStuck();
  }

  final _closed = <ClosedWork>[];

  /// Ends when everything so far is in the store.
  Future<void> _written = Future.value();

  /// The sending that goes on now.
  Future<void>? _sending;
  Timer? _timer;
  bool _isDisposed = false;
  int _failures = 0;

  /// Why the last sending stopped. `null` when it sent everything.
  Object? get problem => _problem;
  Object? _problem;

  /// Since when nothing could be sent.
  DateTime? _failingSince;

  /// Shorter waits are normal while someone reads.
  static const _normalWait = Duration(minutes: 1);

  static const _sinceKey = '${WaitingReport.ownPrefix}since';
  static const _workKey = '${WaitingReport.ownPrefix}work';
  static const _seriesKey = '${WaitingReport.ownPrefix}series';

  /// How long someone stays on a page before the place is worth sending.
  static const pause = Duration(milliseconds: 1500);

  /// A request that got lost, for example when the network changed, must not
  /// hold the others.
  static const _patience = Duration(seconds: 15);

  /// The place in a rendition that waits for the server.
  Future<Report?> waiting(String rendition) async {
    final place = await _latest(rendition);
    return place == null ? null : _report(place.forServer);
  }

  /// What someone chose for [owner] and the server doesn't know yet.
  Future<PageSettings?> waitingSettings(SettingsOwner owner) async {
    final settings = await _latest(_keyOf(owner));
    return settings == null ? null : PageSettings.fromJson(settings.forServer);
  }

  void keepSettings(SettingsOwner owner, PageSettings settings) =>
      _add(WaitingKind.settings, _keyOf(owner), settings.toJson());

  Future<void> forgetSettings(SettingsOwner owner) async {
    if (await _latest(_keyOf(owner)) case final settings?) {
      await _store.remove(settings.id);
    }
  }

  static String _keyOf(SettingsOwner owner) =>
      '${owner.place.name}/${owner.id}';

  static SettingsOwner _ownerOf(String key) {
    final [place, id] = key.split('/');
    return (place: SettingsPlace.values.byName(place), id: id);
  }

  Future<WaitingReport?> _latest(String key) async {
    await _written;
    try {
      return await _store.place(_owner, key);
      // Without the database a comic still opens, as the server knows it.
      // ignore: avoid_catches_without_on_clauses
    } catch (error, stack) {
      _reportError(error, stack);
      return null;
    }
  }

  /// Whether the server doesn't know everything yet.
  Future<bool> hasWaiting() async {
    await _written;
    try {
      return await _store.next(_owner) != null;
      // Without the database there is nothing to send.
      // ignore: avoid_catches_without_on_clauses
    } catch (error, stack) {
      _reportError(error, stack);
      return false;
    }
  }

  /// What the server still doesn't have after more than a minute.
  Future<Unsent> unsent() async {
    if (_problem == null) return const Unsent();
    await _written;
    final List<WaitingReport> all;
    try {
      all = await _store.all(_owner);
      // Without the database there is nothing to show.
      // ignore: avoid_catches_without_on_clauses
    } catch (error, stack) {
      _reportError(error, stack);
      return const Unsent();
    }
    final limit = clock.now().subtract(_normalWait);
    bool isLong(WaitingReport one) => switch (one.body[_sinceKey]) {
      final String since => DateTime.parse(since).isBefore(limit),
      // From an earlier version of the app.
      _ => true,
    };
    final isFailingLong = _failingSince?.isBefore(limit) ?? false;
    if (!isFailingLong && !all.any(isLong)) return const Unsent();
    final works = <String, int?>{};
    final series = <String>{};
    final settings = <SettingsOwner>{};
    var hasProgress = false;
    for (final one in all) {
      final WaitingReport(:kind, :rendition, :body) = one;
      if (kind == WaitingKind.settings) {
        settings.add(_ownerOf(rendition));
        continue;
      }
      hasProgress = true;
      if (body[_workKey] case final String work) {
        works[work] = kind == WaitingKind.session
            ? works[work]
            : Report.fromJson(one.forServer).position.index;
      }
      if (body[_seriesKey] case final List<Object?> ids) {
        series.addAll(ids.cast());
      }
    }
    return Unsent(
      works: works,
      series: series,
      settings: settings,
      hasProgress: hasProgress,
    );
  }

  /// Remembers that someone is on [page] of [work], counted from 0.
  void savePlace(
    String rendition,
    int page, {
    required bool isLast,
    FullWork? work,
  }) {
    final report = Report(
      position: _position(page),
      readAt: clock.now().toUtc(),
    );
    _add(
      isLast ? WaitingKind.finished : WaitingKind.place,
      rendition,
      report.toJson(),
      work,
    );
    // After a failure the next attempt already has its time.
    if (_failures == 0) _sendAfter(pause);
  }

  void saveSession(
    String rendition, {
    required DateTime startedAt,
    required DateTime endedAt,
    required int firstPage,
    required int lastPage,
    FullWork? work,
  }) => _add(
    WaitingKind.session,
    rendition,
    Session(
      clientId: _newId(),
      startedAt: startedAt.toUtc(),
      endedAt: endedAt.toUtc(),
      startPosition: _position(firstPage),
      endPosition: _position(lastPage),
    ).toJson(),
    work,
  );

  /// One after another, so that the store keeps their order.
  void _add(
    WaitingKind kind,
    String rendition,
    Map<String, Object?> body, [
    FullWork? work,
  ]) {
    final entry = {
      ...body,
      _sinceKey: clock.now().toUtc().toIso8601String(),
      if (work != null) ...{
        _workKey: work.id,
        _seriesKey: [for (final place in work.series) place.seriesId],
      },
    };
    final before = _written;
    _written = () async {
      await before;
      try {
        await _store.add(_owner, kind, rendition, entry);
        // A full disk must not stop the reading.
        // ignore: avoid_catches_without_on_clauses
      } catch (error, stack) {
        _reportError(error, stack);
      }
    }();
  }

  /// Sends what waits, then says that [work] was closed.
  void close(ClosedWork work) {
    _closed.add(work);
    // Not at once, because the reader is just being disposed.
    unawaited(Future.microtask(send));
  }

  /// Sends everything that waits.
  Future<void> send() {
    _timer?.cancel();
    return _sending ??= _sendAll().whenComplete(() => _sending = null);
  }

  Future<void> _sendAll() async {
    // Without a network a VPN can hold a request for long.
    final slow = Timer(const Duration(seconds: 2), _stuck);
    try {
      while (await _sendNext()) {}
      _failures = 0;
      _isStuck = false;
      _problem = null;
      _failingSince = null;
      _closed
        ..forEach(onClosed)
        ..clear();
      // Any problem that isn't an answer to this one report.
      // ignore: avoid_catches_without_on_clauses
    } catch (error) {
      _failures++;
      _problem = error;
      _stuck();
      _failingSince ??= clock.now();
      if (!_isDisposed) {
        _sendAfter(Duration(seconds: min(5 << min(_failures, 4), 60)));
      }
    } finally {
      slow.cancel();
    }
  }

  /// Says whether there was something to send.
  Future<bool> _sendNext() async {
    await _written;
    final next = await _store.next(_owner);
    if (next == null) return false;
    if (!_clock.isKnown) await _api.server.health().timeout(_patience);
    await _unlessRefused(
      () => switch (next.kind) {
        WaitingKind.session => _api.reading.saveSession(
          id: next.rendition,
          body: _session(next.forServer),
        ),
        WaitingKind.place || WaitingKind.finished => _api.reading.saveProgress(
          id: next.rendition,
          body: _report(next.forServer),
        ),
        WaitingKind.settings => savePageSettings(
          _api,
          _ownerOf(next.rendition),
          PageSettings.fromJson(next.forServer),
        ),
      },
    );
    await _store.remove(next.id);
    return true;
  }

  /// The same report would be refused again, for example when the comic isn't
  /// on the server any more. Only Bayun can say that, not a proxy.
  Future<void> _unlessRefused(Future<void> Function() send) async {
    final correction = _clock.correction;
    try {
      await send().timeout(_patience);
    } on ApiException catch (error) {
      final isRefused =
          error.problem != null &&
          const {400, 404, 409, 422}.contains(error.status);
      if (!isRefused) rethrow;
      // The clock of the device changed since the last answer, so the time
      // could be the reason.
      final change = _clock.correction - correction;
      if (change.abs() > const Duration(minutes: 1)) await _unlessRefused(send);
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

  /// With the time of the server.
  Report _report(Map<String, Object?> body) {
    final Report(:position, :readAt) = Report.fromJson(body);
    return Report(position: position, readAt: readAt.add(_clock.correction));
  }

  Session _session(Map<String, Object?> body) {
    final session = Session.fromJson(body);
    return Session(
      clientId: session.clientId,
      startedAt: session.startedAt.add(_clock.correction),
      endedAt: session.endedAt.add(_clock.correction),
      startPosition: session.startPosition,
      endPosition: session.endPosition,
    );
  }

  static void _reportError(Object error, StackTrace stack) =>
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );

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
