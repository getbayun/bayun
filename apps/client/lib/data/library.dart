// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/api_client.dart';
import 'package:bayun/data/server.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A part of a long list. `next` leads to the following one.
typedef Part<T> = ({List<T> items, String? next});

/// What the profile can read. It is a new one after a change of the profile, so
/// everything that watches it loads again.
final libraryRepositoryProvider = Provider<LibraryRepository>(
  (ref) => LibraryRepository(ref.watch(apiProvider)),
);

class LibraryRepository {
  const new(this._api);

  final BayunApi _api;

  /// The letters that the titles in [series] start with (ADR-0089).
  Future<List<SeriesLetter>> letters({required String text}) async =>
      (await _api.catalogue.letters(q: text)).items;

  /// The series with [text] in one of their titles, or all of them.
  Future<Part<Series>> series({
    required String text,
    required int limit,
    String? cursor,
  }) async {
    final page = await _api.catalogue.listSeries(
      q: text,
      limit: limit,
      cursor: cursor,
    );
    return (items: page.items, next: page.nextCursor);
  }

  /// The works that no series has.
  Future<Part<Work>> singleWorks({required String text, String? cursor}) async {
    final page = await _api.catalogue.listWorks(
      q: text,
      withoutSeries: true,
      cursor: cursor,
    );
    return (items: page.items, next: page.nextCursor);
  }

  /// What to read next, the last read series first (ADR-0086).
  Future<List<NextWork>> next() async =>
      (await _api.catalogue.continueReading(limit: 20)).items;

  Future<SeriesDetails> oneSeries(String id) =>
      _api.catalogue.oneSeries(id: id);

  /// The ranges of numbers in the [works] of a series (ADR-0089).
  Future<List<WorkRange>> ranges(String series) async =>
      (await _api.catalogue.ranges(id: series)).items;

  /// The works of a series in the order of reading.
  Future<Part<Work>> works({
    required String series,
    required int limit,
    String? cursor,
  }) async {
    final page = await _api.catalogue.listWorks(
      seriesId: series,
      limit: limit,
      cursor: cursor,
    );
    return (items: page.items, next: page.nextCursor);
  }
}
