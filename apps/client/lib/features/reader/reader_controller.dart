// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:api_client/models.dart';
import 'package:bayun/data/comics.dart';
import 'package:bayun/data/download_settings.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/page_settings.dart';
import 'package:bayun/data/page_thumbnails.dart';
import 'package:bayun/data/progress.dart';
import 'package:bayun/data/read_downloads.dart';
import 'package:bayun/data/server.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

/// An open comic and the place in it.
@immutable
class Reading {
  const new({
    required this.work,
    required this.rendition,
    required this.settings,
    required this.page,
    this.copy,
    this.settingsProblem,
  });

  final FullWork work;
  final FullRendition rendition;

  /// Has the pages on this device. `null` when they come from the server.
  final DownloadedCopy? copy;

  /// What applies now. The ones in [rendition] are from the time of opening.
  /// `null` for a format without fixed pages.
  final AppliedSettings? settings;

  /// Why the last change of the settings isn't saved.
  final ServerProblem? settingsProblem;

  /// Counted from 0.
  final int page;

  /// What the thumbnails need to know.
  OpenedPages get opened => (rendition: rendition.id, copy: copy);

  int get pageCount => rendition.pages.length;

  /// The width divided by the height. `null` when the server doesn't know yet.
  double? ratioOf(int page) => switch (rendition.pages[page]) {
    PageSize(:final width?, :final height?) => width / height,
    _ => null,
  };

  /// Whether the app has a way to show it.
  bool get isSupported => settings != null && pageCount > 0;

  bool get isStrip => settings?.mode == ReadingMode.verticalStrip;

  bool get isRightToLeft => settings?.mode == ReadingMode.rightToLeft;

  /// The series with its own settings, or the work when it has no series.
  SettingsOwner get settingsOwner => switch (settings!.seriesId) {
    final id? => (place: SettingsPlace.series, id: id),
    null => (place: SettingsPlace.work, id: settings!.workId ?? work.id),
  };

  /// What the series or the work sets itself, without what it inherits.
  PageSettings get ownSettings {
    final AppliedSettings(
      :mode,
      :modeSource,
      :firstPageAlone,
      :firstPageAloneSource,
    ) = settings!;
    return PageSettings(
      mode: _isOwn(modeSource) ? mode : null,
      firstPageAlone: _isOwn(firstPageAloneSource) ? firstPageAlone : null,
    );
  }

  /// What applies when the series or the work sets [own] itself.
  AppliedSettings _appliedWith(PageSettings own) {
    final now = settings!;
    final PageSettings(:mode, :firstPageAlone) = own;
    final source = settingsOwner.place == SettingsPlace.series
        ? SettingSource.series
        : SettingSource.work;
    return AppliedSettings(
      mode: mode ?? now.mode,
      modeSource: mode == null ? now.modeSource : source,
      firstPageAlone: firstPageAlone ?? now.firstPageAlone,
      firstPageAloneSource: firstPageAlone == null
          ? now.firstPageAloneSource
          : source,
      seriesId: now.seriesId,
      workId: now.workId,
      libraryId: now.libraryId,
    );
  }

  static bool _isOwn(SettingSource source) =>
      source == SettingSource.series || source == SettingSource.work;

  Reading _withPage(int page) => Reading(
    work: work,
    rendition: rendition,
    copy: copy,
    settings: settings,
    settingsProblem: settingsProblem,
    page: page,
  );

  Reading _withSettings(AppliedSettings? settings, {ServerProblem? problem}) =>
      Reading(
        work: work,
        rendition: rendition,
        copy: copy,
        settings: settings,
        settingsProblem: problem,
        page: page,
      );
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
  DownloadRepository? _downloads;
  Sitting? _sitting;

  /// Whether someone came to the last page.
  bool _isFinished = false;

  /// What the server said last, or what waits for it.
  AppliedSettings? _savedSettings;
  final _settingsQueue = SaveQueue();

  @override
  Future<Reading> build() async {
    final comics = ref.watch(comicRepositoryProvider);
    final progress = _progress = ref.watch(progressRepositoryProvider);
    final downloads = _downloads = ref.watch(downloadRepositoryProvider);
    final open = ref.watch(openWorksProvider)..add(_work);
    Reading? opened;
    ref.onDispose(() {
      open.remove(_work);
      if (opened case final reading?) _close(progress, downloads, reading);
    });
    final copy = await _copy(downloads);
    final (:work, :rendition) = copy == null
        ? await comics.open(_work)
        : await comics.openCopy(copy);
    final waiting = await progress.waiting(rendition.id);
    var reading = Reading(
      work: work,
      rendition: rendition,
      copy: copy,
      settings: _savedSettings = rendition.pageSettings,
      page: _firstPage(rendition, waiting),
    );
    if (!reading.isSupported) return reading;
    final chosen = await progress.waitingSettings(reading.settingsOwner);
    if (chosen != null) {
      _savedSettings = reading._appliedWith(chosen);
      reading = reading._withSettings(_savedSettings);
    }
    if (!ref.mounted) return reading;
    opened = reading;
    _sitting = Sitting(reading.page);
    _isFinished = reading.pageCount == 1;
    if (downloads != null) _addNext(downloads, work).ignore();
    progress.savePlace(
      rendition.id,
      reading.page,
      isLast: reading.pageCount == 1,
      work: work,
    );
    // The server has just answered, so it can take what waited.
    if (waiting != null || chosen != null) unawaited(progress.send());
    return reading;
  }

  /// Without the database a comic still opens from the server.
  Future<DownloadedCopy?> _copy(DownloadRepository? downloads) async {
    try {
      return await downloads?.copy(_work);
      // Any problem with the database or its content.
      // ignore: avoid_catches_without_on_clauses
    } catch (error, stack) {
      _reportError(error, stack);
      return null;
    }
  }

  /// Without the server they come the next time.
  Future<void> _addNext(DownloadRepository downloads, FullWork work) async {
    final settings = await ref.read(downloadSettingsProvider.future);
    if (settings.whileReading == 0) return;
    await downloads.addNext(work, settings.whileReading);
  }

  /// Keeps the last place in the copy. What waits for the server is gone once
  /// it is sent, and the next opening can be without a network again.
  void _remember(DownloadRepository? downloads, Reading reading) {
    if (reading.copy == null) return;
    final Reading(:rendition) = reading;
    final place = ReadingProgress.fromJson({
      ...rendition.progress.toJson(),
      'position': Position(
        index: _sitting!.page,
        type: PositionKind.page,
      ).toJson(),
      if (_isFinished) 'is_read': true,
      'updated_at': clock.now().toUtc().toIso8601String(),
    });
    downloads
        ?.remember(rendition.withPlace(place, _savedSettings))
        .onError(_reportError)
        .ignore();
  }

  static void _reportError(Object? error, StackTrace stack) =>
      FlutterError.reportError(
        FlutterErrorDetails(exception: error!, stack: stack),
      );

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
    if (_sitting!.moveTo(last) case final ended?) {
      _save(_progress, before, ended);
    }
    final isLast = last == before.pageCount - 1;
    _isFinished |= isLast;
    _progress.savePlace(id, last, isLast: isLast, work: before.work);
    state = AsyncData(before._withPage(page));
  }

  /// Changes the settings of the series, or of the work when it has no series.
  Future<void> chooseSettings({ReadingMode? mode, bool? firstPageAlone}) {
    final reading = state.requireValue;
    final owner = reading.settingsOwner;
    final own = reading.ownSettings;
    final next = PageSettings(
      mode: mode ?? own.mode,
      firstPageAlone: firstPageAlone ?? own.firstPageAlone,
    );
    final applied = reading._appliedWith(next);
    // The pages follow at once, before the server answers.
    state = AsyncData(reading._withSettings(applied));
    return _changeSettings((repository) async {
      final isSaved = await repository.saveOrKeep(owner, next);
      if (!isSaved) _savedSettings = applied;
      return isSaved;
    });
  }

  /// Gives the own settings of the series to its whole library.
  Future<void> setForLibrary() {
    final reading = state.requireValue;
    final own = reading.ownSettings;
    final owner = reading.settingsOwner;
    final library = (
      place: SettingsPlace.library,
      id: reading.settings!.libraryId,
    );
    return _changeSettings((repository) async {
      final before = await repository.read(library);
      await repository.save(
        library,
        PageSettings(
          mode: own.mode ?? before.mode,
          firstPageAlone: own.firstPageAlone ?? before.firstPageAlone,
        ),
      );
      // The library comes first, so that nothing gets lost when this fails.
      await repository.save(owner, noPageSettings);
      return true;
    });
  }

  /// Removes the own settings of the series.
  Future<void> useLibrarySettings() {
    final owner = state.requireValue.settingsOwner;
    return _changeSettings((repository) async {
      await repository.save(owner, noPageSettings);
      return true;
    });
  }

  /// [save] says whether the server has it now.
  Future<void> _changeSettings(
    Future<bool> Function(PageSettingsRepository repository) save,
  ) async {
    // Closing the reader doesn't stop it.
    final link = ref.keepAlive();
    final repository = ref.read(pageSettingsRepositoryProvider);
    final Reading(:rendition, :settings, :settingsOwner) = state.requireValue;
    final (:isLast, :problem) = await _settingsQueue.add(() async {
      if (!await save(repository)) return;
      _savedSettings = await repository.applied(rendition.id);
    });
    if (ref.mounted) {
      // The page can be another one by now.
      if (state.value case final now? when isLast) {
        state = AsyncData(now._withSettings(_savedSettings, problem: problem));
      }
      ref
        ..invalidate(ownSettingsProvider(settingsOwner))
        ..invalidate(
          ownSettingsProvider((
            place: SettingsPlace.library,
            id: settings!.libraryId,
          )),
        );
    }
    link.close();
  }

  /// Sends everything, because the system can end an app that nobody sees.
  void leave() {
    final reading = state.value;
    if (reading == null || !reading.isSupported) return;
    if (_sitting!.end() case final ended?) {
      _save(_progress, reading, ended);
    }
    _remember(_downloads, reading);
    unawaited(_progress.send());
  }

  void _close(
    ProgressRepository progress,
    DownloadRepository? downloads,
    Reading reading,
  ) {
    _remember(downloads, reading);
    if (_sitting?.end() case final ended?) _save(progress, reading, ended);
    progress.close(ClosedWork(reading.work, isFinished: _isFinished));
  }

  static void _save(ProgressRepository to, Reading reading, Sat sat) =>
      to.saveSession(
        reading.rendition.id,
        startedAt: sat.startedAt,
        endedAt: sat.endedAt,
        firstPage: sat.firstPage,
        lastPage: sat.lastPage,
        work: reading.work,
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

  /// The last page on the screen.
  int get page => _page;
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
