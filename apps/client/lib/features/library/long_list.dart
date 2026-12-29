// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:collection';

import 'package:bayun/data/library.dart';
import 'package:bayun/data/progress.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A list whose length and places are known before its items (ADR-0089).
@immutable
class LongList<T, P> {
  const new({
    required this.items,
    required this.places,
    required this.starts,
    this.error,
  });

  /// `null` stands for an item that isn't loaded.
  final List<T?> items;

  /// The letters or ranges of numbers, in the order of the list.
  final List<P> places;

  /// The index of the first item in each of the [places].
  final List<int> starts;

  /// Why a part didn't come. Nothing more loads until someone tries again.
  final Object? error;

  LongList<T, P> _with({List<T?>? items, Object? error}) => LongList(
    items: items ?? this.items,
    places: places,
    starts: starts,
    error: error,
  );
}

/// Loads only the parts of a long list that someone looks at.
abstract class LongListController<T, P> extends AsyncNotifier<LongList<T, P>> {
  /// How many items the server sends at least and at most.
  static const _smallest = 50;
  static const _largest = 200;

  /// What to ask for to get the items from an index on.
  final _cursors = SplayTreeMap<int, String?>();
  bool _isLoading = false;
  bool _hasStartedAgain = false;

  @protected
  Future<List<P>> loadPlaces(LibraryRepository library);

  /// How many items a place has.
  @protected
  int countIn(P place);

  /// Leads to the first item of a place.
  @protected
  String cursorOf(P place);

  @protected
  Future<Part<T>> loadPart(
    LibraryRepository library, {
    required int limit,
    String? cursor,
  });

  /// Whether [work] changed the progress that an item shows.
  @protected
  bool isChanged(T item, ClosedWork work);

  @override
  Future<LongList<T, P>> build() async {
    _isLoading = false;
    ref.listen(closedWorkProvider, (_, work) => unawaited(_refresh(work!)));
    final library = ref.watch(libraryRepositoryProvider);
    // Most people start at the beginning, so it doesn't wait for the places.
    final beginning = loadPart(library, limit: _smallest)..ignore();
    final empty = _emptyList(await loadPlaces(library));
    return _fill(empty, 0, await beginning);
  }

  /// Loads the first missing part between these indexes. After it came, someone
  /// has to ask again, because they can be elsewhere by then.
  Future<void> want(int first, int last) async {
    final before = state.value;
    if (_isLoading || before == null || before.error != null) return;
    var missing = first;
    while (missing <= last && before.items[missing] != null) {
      missing++;
    }
    if (missing > last) return;
    _isLoading = true;
    // Another profile or address starts the list again and ends this one.
    final started = ref;
    LongList<T, P> after;
    try {
      after = await _load(before, missing, last);
      // The screen says what happened and offers to try again.
      // ignore: avoid_catches_without_on_clauses
    } catch (error) {
      after = before._with(error: error);
    }
    if (!started.mounted) return;
    _isLoading = false;
    state = AsyncData(after);
  }

  /// Loads the items again whose progress changed. The others stay, so that
  /// the list doesn't move under someone who comes back to it.
  Future<void> _refresh(ClosedWork work) async {
    final before = state.value;
    if (before == null) return;
    // What loads now would put the old items back.
    if (_isLoading) return ref.invalidateSelf();
    _isLoading = true;
    final started = ref;
    var after = before;
    try {
      for (final (index, item) in before.items.indexed) {
        if (item != null && isChanged(item, work)) {
          after = await _load(after, index, index);
        }
      }
      // An old bookmark is better than no list.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {}
    if (!started.mounted) return;
    _isLoading = false;
    state = AsyncData(after);
  }

  /// Lets [want] load again after an error.
  void tryAgain() {
    if (state.value case final list?) state = AsyncData(list._with());
  }

  Future<LongList<T, P>> _load(
    LongList<T, P> before,
    int missing,
    int last,
  ) async {
    final library = ref.read(libraryRepositoryProvider);
    final start = _cursors.lastKeyBefore(missing + 1)!;
    final part = await loadPart(
      library,
      cursor: _cursors[start],
      limit: (last + 1 - start).clamp(_smallest, _largest),
    );
    final end = start + part.items.length;
    if (part.next != null || end >= before.items.length) {
      return _fill(before, start, part);
    }
    // The library got smaller meanwhile, so the places are wrong too. Once is
    // enough: a server that contradicts itself would never let it end.
    if (_hasStartedAgain) throw StateError('The list is shorter than it says');
    _hasStartedAgain = true;
    return _emptyList(await loadPlaces(library));
  }

  LongList<T, P> _emptyList(List<P> places) {
    _cursors
      ..clear()
      ..[0] = null;
    final starts = <int>[];
    var count = 0;
    for (final place in places) {
      starts.add(count);
      _cursors[count] = cursorOf(place);
      count += countIn(place);
    }
    return LongList(
      items: List.filled(count, null),
      places: places,
      starts: starts,
    );
  }

  LongList<T, P> _fill(LongList<T, P> list, int start, Part<T> part) {
    final items = [...list.items];
    // New items can have made it longer than the places say.
    for (final (index, item) in part.items.indexed) {
      if (start + index < items.length) items[start + index] = item;
    }
    if (part.next case final next?) {
      _cursors.putIfAbsent(start + part.items.length, () => next);
    }
    return list._with(items: items);
  }
}
