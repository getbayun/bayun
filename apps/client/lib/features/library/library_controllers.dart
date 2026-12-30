// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/library.dart';
import 'package:bayun/data/progress.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/data/server_back.dart';
import 'package:bayun/features/library/long_list.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

/// The beginning of a long list, as far as someone has scrolled.
@immutable
class Loaded<T> {
  const new(this.items, {this.next, this.error});

  final List<T> items;

  /// Leads to the following part. `null` at the end.
  final String? next;

  /// Why the following part didn't come.
  final Object? error;
}

/// The person decides when to try again.
Duration? _never(int count, Object error) => null;

/// The series with a text in their titles. An empty text means all of them.
final AsyncNotifierProviderFamily<
  SeriesController,
  LongList<Series, SeriesLetter>,
  String
>
seriesProvider = AsyncNotifierProvider.autoDispose.family(
  SeriesController.new,
  retry: _never,
);

class SeriesController extends LongListController<Series, SeriesLetter> {
  new(this._text);

  final String _text;

  @override
  Future<List<SeriesLetter>> loadPlaces(LibraryRepository library) =>
      library.letters(text: _text);

  @override
  bool isChanged(Series item, ClosedWork work) => work.series.contains(item.id);

  @override
  int countIn(SeriesLetter place) => place.seriesCount;

  @override
  String cursorOf(SeriesLetter place) => place.cursor;

  @override
  Future<Part<Series>> loadPart(
    LibraryRepository library, {
    required int limit,
    String? cursor,
  }) => library.series(text: _text, limit: limit, cursor: cursor);
}

/// The works that no series has, with a text in their titles.
final AsyncNotifierProviderFamily<SingleWorksController, Loaded<Work>, String>
singleWorksProvider = AsyncNotifierProvider.autoDispose.family(
  SingleWorksController.new,
  retry: _never,
);

class SingleWorksController extends AsyncNotifier<Loaded<Work>> {
  new(this._text);

  final String _text;
  bool _isLoadingMore = false;

  @override
  Future<Loaded<Work>> build() async {
    _isLoadingMore = false;
    final library = ref.watch(libraryRepositoryProvider);
    ref.listen(closedWorkProvider, (_, work) {
      final isHere = state.value?.items.any((item) => item.id == work!.id);
      if (isHere ?? false) ref.invalidateSelf();
    });
    // As many as before, so that the list doesn't move when it loads again.
    final wanted = state.value?.items.length ?? 0;
    var part = await library.singleWorks(text: _text);
    final items = [...part.items];
    while (part.next != null && items.length < wanted) {
      part = await library.singleWorks(text: _text, cursor: part.next);
      items.addAll(part.items);
    }
    return Loaded(items, next: part.next);
  }

  /// Adds the following part, unless it is already on its way.
  Future<void> loadMore() async {
    final before = state.value;
    if (_isLoadingMore || before == null || before.next == null) return;
    _isLoadingMore = true;
    // Another profile or address starts the list again and ends this one.
    final started = ref;
    Loaded<Work> after;
    try {
      final library = ref.read(libraryRepositoryProvider);
      final part = await library.singleWorks(text: _text, cursor: before.next);
      after = Loaded([...before.items, ...part.items], next: part.next);
      // The screen says what happened and offers to try again.
      // ignore: avoid_catches_without_on_clauses
    } catch (error) {
      after = Loaded(before.items, next: before.next, error: error);
    }
    if (!started.mounted) return;
    _isLoadingMore = false;
    state = AsyncData(after);
  }
}

/// The works of one series.
final AsyncNotifierProviderFamily<
  WorksController,
  LongList<Work, WorkRange>,
  String
>
worksProvider = AsyncNotifierProvider.autoDispose.family(
  WorksController.new,
  retry: _never,
);

class WorksController extends LongListController<Work, WorkRange> {
  new(this._series);

  final String _series;

  @override
  Future<List<WorkRange>> loadPlaces(LibraryRepository library) =>
      library.ranges(_series);

  @override
  bool isChanged(Work item, ClosedWork work) => item.id == work.id;

  @override
  int countIn(WorkRange place) => place.workCount;

  @override
  String cursorOf(WorkRange place) => place.cursor;

  @override
  Future<Part<Work>> loadPart(
    LibraryRepository library, {
    required int limit,
    String? cursor,
  }) => library.works(series: _series, limit: limit, cursor: cursor);
}

final FutureProviderFamily<SeriesDetails, String> oneSeriesProvider =
    FutureProvider.autoDispose.family((ref, id) {
      ref.listen(closedWorkProvider, (_, work) {
        if (work!.series.contains(id)) ref.invalidateSelf();
      });
      return ref.watch(libraryRepositoryProvider).oneSeries(id);
    }, retry: _never);

final FutureProvider<List<NextWork>> nextWorksProvider =
    FutureProvider.autoDispose((ref) async {
      ref.listen(closedWorkProvider, (_, _) => ref.invalidateSelf());
      // Someone comes back, perhaps after reading on another device.
      final lifecycle = AppLifecycleListener(onShow: ref.invalidateSelf);
      ref.onDispose(lifecycle.dispose);
      try {
        return await ref.watch(libraryRepositoryProvider).next();
      } catch (error) {
        // Nothing on the screen says that it is missing, so nobody would try.
        if (ref.mounted &&
            ServerProblem.of(error) == ServerProblem.unreachable) {
          ref.listen(serverBackProvider, (_, _) => ref.invalidateSelf());
        }
        rethrow;
      }
    }, retry: _never);
