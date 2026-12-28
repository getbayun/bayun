// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/library.dart';
import 'package:flutter/foundation.dart';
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

/// Loads a list in parts.
abstract class PartsController<T> extends AsyncNotifier<Loaded<T>> {
  bool _isLoadingMore = false;

  @protected
  Future<Part<T>> load(LibraryRepository library, String? cursor);

  @override
  Future<Loaded<T>> build() async {
    _isLoadingMore = false;
    final part = await load(ref.watch(libraryRepositoryProvider), null);
    return Loaded(part.items, next: part.next);
  }

  /// Adds the following part, unless it is already on its way.
  Future<void> loadMore() async {
    final before = state.value;
    if (_isLoadingMore || before == null || before.next == null) return;
    _isLoadingMore = true;
    // Another profile or address starts the list again and ends this one.
    final started = ref;
    Loaded<T> after;
    try {
      final library = ref.read(libraryRepositoryProvider);
      final part = await load(library, before.next);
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

typedef PartsProvider<T> = AsyncNotifierProvider<PartsController<T>, Loaded<T>>;

/// The person decides when to try again.
Duration? _never(int count, Object error) => null;

/// The series with a text in their titles. An empty text means all of them.
final AsyncNotifierProviderFamily<SeriesController, Loaded<Series>, String>
seriesProvider = AsyncNotifierProvider.autoDispose.family(
  SeriesController.new,
  retry: _never,
);

class SeriesController extends PartsController<Series> {
  new(this._text);

  final String _text;

  @override
  Future<Part<Series>> load(LibraryRepository library, String? cursor) =>
      library.series(text: _text, cursor: cursor);
}

/// The works that no series has, with a text in their titles.
final AsyncNotifierProviderFamily<SingleWorksController, Loaded<Work>, String>
singleWorksProvider = AsyncNotifierProvider.autoDispose.family(
  SingleWorksController.new,
  retry: _never,
);

class SingleWorksController extends PartsController<Work> {
  new(this._text);

  final String _text;

  @override
  Future<Part<Work>> load(LibraryRepository library, String? cursor) =>
      library.singleWorks(text: _text, cursor: cursor);
}

/// The works of one series.
final AsyncNotifierProviderFamily<WorksController, Loaded<Work>, String>
worksProvider = AsyncNotifierProvider.autoDispose.family(
  WorksController.new,
  retry: _never,
);

class WorksController extends PartsController<Work> {
  new(this._series);

  final String _series;

  @override
  Future<Part<Work>> load(LibraryRepository library, String? cursor) =>
      library.works(series: _series, cursor: cursor);
}

final FutureProviderFamily<SeriesDetails, String> oneSeriesProvider =
    FutureProvider.autoDispose.family(
      (ref, id) => ref.watch(libraryRepositoryProvider).oneSeries(id),
      retry: _never,
    );

final FutureProvider<List<NextWork>> nextWorksProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(libraryRepositoryProvider).next(),
      retry: _never,
    );
