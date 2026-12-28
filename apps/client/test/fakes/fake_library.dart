// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';
import 'dart:math';

typedef Json = Map<String, Object?>;

/// A small library with titles that nobody has published.
class FakeLibrary {
  /// How many items a part of a list has at most.
  int partSize = 50;

  /// Paths that answer as if the server had nothing there.
  final broken = <String>{};

  List<Json> next = [
    {
      'series': {'id': '1', 'title': 'Senvar'},
      'work': work('12', volume: '2', page: 11),
    },
    {
      'series': {'id': '2', 'title': 'Moon Lantern'},
      'work': work('21', chapter: '9'),
    },
  ];

  List<Json> series = [
    _series('2', 'Moon Lantern', chapters: 12, read: 8),
    _series('1', 'Senvar', volumes: 3, chapters: 1, read: 1),
    _series('3', 'Tide Letters', volumes: 2),
  ];

  /// The works of each series. `null` has those without one.
  Map<String?, List<Json>> works = {
    '1': [
      work('11', volume: '1', isRead: true),
      work('12', volume: '2', page: 11),
      work('13', volume: '3'),
      work('14', chapter: '10.5'),
    ],
    null: [work('31', title: 'The Quiet Kiln')],
  };

  /// A body, the bytes of a picture, or `null` when there is nothing.
  Object? answer(Uri address) {
    final path = address.path.replaceFirst('/api/v1', '');
    final query = address.queryParameters;
    if (broken.contains(path)) return null;
    bool isFound(Json item) => item['title']!.toString().toLowerCase().contains(
      (query['q'] ?? '').toLowerCase(),
    );
    return switch (path.split('/').skip(1).toList()) {
      ['continue-reading'] => _part(next, query),
      ['series'] => _part(series.where(isFound), query),
      ['series', 'letters'] => _places(
        series.where(isFound),
        (one) => one['title']!.toString()[0],
        (letter, count) => {'letter': letter, 'series_count': count},
      ),
      ['series', final id, 'ranges'] => _places(
        works[id] ?? [],
        (work) => (
          work['number_unit'],
          switch (double.tryParse('${work['number']}')) {
            final number? => (number - 1) ~/ 10,
            null => null,
          },
        ),
        (range, count) => {'number_unit': range.$1, 'work_count': count},
      ),
      ['series', final id] => switch (series.where((one) => one['id'] == id)) {
        final found when found.isEmpty => null,
        final found => {
          ...found.first,
          'other_titles': [
            {
              'id': '9',
              // The test fonts have no Japanese letters.
              'title': '${found.first['title']} no Monogatari',
              'language': 'ja',
              'source': 'user',
            },
          ],
        },
      },
      ['works'] => _part(
        (works[query['series_id']] ?? []).where(isFound),
        query,
      ),
      ['covers', ...] => _picture,
      _ => null,
    };
  }

  /// Neighbours with the same key are one place.
  Json _places<K>(
    Iterable<Json> all,
    K Function(Json item) keyOf,
    Json Function(K key, int count) describe,
  ) {
    final items = all.toList();
    final starts = [
      for (var i = 0; i < items.length; i++)
        if (i == 0 || keyOf(items[i]) != keyOf(items[i - 1])) i,
    ];
    return {
      'items': [
        for (final (index, start) in starts.indexed)
          {
            'first_number': items[start]['number'],
            'last_number': items[_endOf(starts, index, items) - 1]['number'],
            'cursor': '$start',
            ...describe(
              keyOf(items[start]),
              _endOf(starts, index, items) - start,
            ),
          },
      ],
      'next_cursor': null,
    };
  }

  static int _endOf(List<int> starts, int index, List<Json> items) =>
      index + 1 < starts.length ? starts[index + 1] : items.length;

  Json _part(Iterable<Json> all, Map<String, String> query) {
    final start = int.parse(query['cursor'] ?? '0');
    final size = min(partSize, int.parse(query['limit'] ?? '50'));
    final end = start + size;
    return {
      'items': all.skip(start).take(size).toList(),
      'next_cursor': end < all.length ? '$end' : null,
    };
  }

  static Json _series(
    String id,
    String title, {
    int volumes = 0,
    int chapters = 0,
    int read = 0,
  }) => {
    'id': id,
    'title': title,
    'work_count': volumes + chapters,
    'volume_count': volumes,
    'chapter_count': chapters,
    'read_count': read,
    'first_year': 2019,
    'last_year': 2024,
    'cover': {'small': '/api/v1/covers/$id/1/s', 'large': '/api/v1/covers/$id'},
  };

  /// A work of 40 pages. With [page] it is started.
  static Json work(
    String id, {
    String title = 'A comic',
    String? volume,
    String? chapter,
    int? page,
    bool isRead = false,
  }) => {
    'id': id,
    'title': title,
    'kind': 'comic',
    'language': null,
    'published': null,
    'page_count': 40,
    'number': volume ?? chapter,
    'number_unit': volume != null
        ? 'volume'
        : chapter != null
        ? 'chapter'
        : null,
    'cover': null,
    'progress': page == null && !isRead
        ? null
        : {
            'rendition_id': id,
            'position': {'type': 'page', 'index': page ?? 39},
            'fraction': isRead ? 1 : (page! + 1) / 40,
            'page_count': 40,
            'is_read': isRead,
            'updated_at': '2026-12-28T12:00:00.000Z',
          },
  };

  /// One grey point.
  static final List<int> _picture = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mM8c+bMfwAG/gLoWl7t'
    'nAAAAABJRU5ErkJggg==',
  );
}
