// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:api_client/models.dart';
import 'package:bayun/data/comics.dart';
import 'package:bayun/data/progress.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

/// An open comic and the place in it.
@immutable
class Reading {
  const new({required this.work, required this.rendition, required this.page});

  final FullWork work;
  final FullRendition rendition;

  /// Counted from 0.
  final int page;

  int get pageCount => rendition.pages.length;

  /// The width divided by the height. `null` when the server doesn't know yet.
  double? ratioOf(int page) => switch (rendition.pages[page]) {
    PageSize(:final width?, :final height?) => width / height,
    _ => null,
  };

  /// Whether the app has a way to show it.
  bool get isSupported => rendition.pageSettings != null && pageCount > 0;

  bool get isStrip => rendition.pageSettings?.mode == ReadingMode.verticalStrip;

  bool get isRightToLeft =>
      rendition.pageSettings?.mode == ReadingMode.rightToLeft;
}

/// The person decides when to try again.
Duration? _never(int count, Object error) => null;

/// The reading of a work, by its ID.
final AsyncNotifierProviderFamily<ReaderController, Reading, String>
readerProvider = AsyncNotifierProvider.autoDispose.family(
  ReaderController.new,
  retry: _never,
);

class ReaderController extends AsyncNotifier<Reading> {
  new(this._work);

  final String _work;

  late ProgressRepository _progress;
  Sitting? _sitting;

  @override
  Future<Reading> build() async {
    final comics = ref.watch(comicRepositoryProvider);
    final progress = _progress = ref.watch(progressRepositoryProvider);
    Reading? opened;
    ref.onDispose(() {
      if (opened case final reading?) _close(progress, reading);
    });
    final (:work, :rendition) = await comics.open(_work);
    final waiting = progress.waiting(rendition.id);
    final reading = Reading(
      work: work,
      rendition: rendition,
      page: _firstPage(rendition, waiting),
    );
    if (!ref.mounted || !reading.isSupported) return reading;
    opened = reading;
    _sitting = Sitting(reading.page);
    progress.savePlace(
      rendition.id,
      reading.page,
      isLast: reading.pageCount == 1,
    );
    // The server has just answered, so it can take what waited.
    if (waiting != null) unawaited(progress.send());
    return reading;
  }

  /// The last place, or the start of a comic that was read to the end.
  static int _firstPage(FullRendition rendition, Report? waiting) {
    final FullRendition(:progress, :pages) = rendition;
    final saved = progress.updatedAt;
    final isNewer =
        waiting != null && (saved == null || waiting.readAt.isAfter(saved));
    final page = (isNewer ? waiting.position : progress.position)?.index ?? 0;
    return page >= pages.length - 1 ? 0 : page;
  }

  /// Turns to [page]. With two pages on the screen, [last] is the later one,
  /// and it counts as the place (ADR-0077).
  void goTo(int page, {required int last}) {
    final before = state.value;
    if (before == null || !before.isSupported || page == before.page) return;
    final id = before.rendition.id;
    if (_sitting!.moveTo(last) case final ended?) _save(_progress, id, ended);
    _progress.savePlace(id, last, isLast: last == before.pageCount - 1);
    state = AsyncData(
      Reading(work: before.work, rendition: before.rendition, page: page),
    );
  }

  /// Sends everything, because the system can end an app that nobody sees.
  void leave() {
    final reading = state.value;
    if (reading == null || !reading.isSupported) return;
    if (_sitting!.end() case final ended?) {
      _save(_progress, reading.rendition.id, ended);
    }
    unawaited(_progress.send());
  }

  void _close(ProgressRepository progress, Reading reading) {
    final Reading(:work, :rendition) = reading;
    if (_sitting?.end() case final ended?) _save(progress, rendition.id, ended);
    progress.close(
      ClosedWork(
        id: work.id,
        series: {for (final place in work.series) place.seriesId},
      ),
    );
  }

  static void _save(ProgressRepository to, String rendition, Sat sat) =>
      to.saveSession(
        rendition,
        startedAt: sat.startedAt,
        endedAt: sat.endedAt,
        firstPage: sat.firstPage,
        lastPage: sat.lastPage,
      );
}

/// A time of reading without a long break.
typedef Sat = ({
  DateTime startedAt,
  DateTime endedAt,
  int firstPage,
  int lastPage,
});

/// Measures how long someone reads (ADR-0077).
class Sitting {
  new(this._page) : _firstPage = _page;

  /// A longer one ends a session.
  static const longestBreak = Duration(minutes: 5);

  int _page;
  int _firstPage;
  DateTime? _startedAt = clock.now();
  DateTime _lastAt = clock.now();

  /// Turns to [page]. After a long break it gives the session that ended.
  Sat? moveTo(int page) {
    final isBreak = clock.now().difference(_lastAt) > longestBreak;
    final ended = isBreak ? end() : null;
    if (_startedAt == null) {
      _startedAt = clock.now();
      _firstPage = _page;
    }
    _lastAt = clock.now();
    _page = page;
    return ended;
  }

  /// Ends the session, unless nobody turned a page in it. The next turn of a
  /// page begins another one.
  Sat? end() {
    final startedAt = _startedAt;
    _startedAt = null;
    if (startedAt == null || !_lastAt.isAfter(startedAt)) return null;
    final now = clock.now();
    final isHere = now.difference(_lastAt) <= longestBreak;
    return (
      startedAt: startedAt,
      endedAt: isHere ? now : _lastAt,
      firstPage: _firstPage,
      lastPage: _page,
    );
  }
}
