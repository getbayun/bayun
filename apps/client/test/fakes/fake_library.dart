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

  /// Whether files say that they are read from right to left.
  bool isRightToLeft = false;

  /// Whether the pages make a vertical strip.
  bool isStrip = false;

  /// Pages that are wider than high. The server knows it only from
  /// [measuredPages], and the images say it for the others.
  final widePages = <int>{};

  /// Of the comic that is open.
  int pageCount = 40;

  /// Pages in a format that the server makes no thumbnails of.
  Set<int> withoutThumbnail = {};
  int measuredPages = 0;

  /// Whether the format has fixed pages. The app can't open others yet.
  bool hasFixedPages = true;

  /// The settings that the profile saved, by what they belong to, such as
  /// `series/1`.
  final settings = <String, Json>{};
  static const Json _noSettings = {'mode': null, 'first_page_alone': null};

  /// What someone reports in the reader.
  final places = <Json>[];
  final sessions = <Json>[];

  /// Saves a report of the reader. Every rendition has the ID of its work.
  Object? put(Uri address, Json body) {
    if (_settingsOwner(address) case final owner?) {
      if (body.keys.toSet().difference(_noSettings.keys.toSet()).isNotEmpty ||
          body.length != _noSettings.length) {
        return null;
      }
      return settings[owner] = body;
    }
    final id = address.pathSegments[3];
    if (address.path.endsWith('/sessions')) {
      sessions.add(body);
      return const <int>[];
    }
    places.add(body);
    final index = (body['position']! as Json)['index']! as int;
    for (final work in [
      ...works.values.expand((all) => all),
      for (final item in next) item['work']! as Json,
    ]) {
      if (work['id'] != id) continue;
      work['progress'] = FakeLibrary.work(
        id,
        page: index,
        isRead: index == 39,
      )['progress'];
    }
    return _progress(_find(id));
  }

  static String? _settingsOwner(Uri address) =>
      switch (address.pathSegments.skip(2).toList()) {
        [final place, final id, 'page-settings'] => '$place/$id',
        _ => null,
      };

  /// The first choice of the series or the work, the library, the file and the
  /// server.
  Json _appliedSettings(String work) {
    final series = works.entries
        .where((entry) => entry.value.any((one) => one['id'] == work))
        .firstOrNull
        ?.key;
    final own = series == null ? 'works/$work' : 'series/$series';
    final file = isStrip
        ? 'vertical_strip'
        : isRightToLeft
        ? 'right_to_left'
        : null;
    (Object, String) first(String key, Object? ofFile, Object standard) {
      final ofOwn = settings[own]?[key];
      final ofLibrary = settings['libraries/1']?[key];
      if (ofOwn != null) return (ofOwn, series == null ? 'work' : 'series');
      if (ofLibrary != null) return (ofLibrary, 'library');
      return ofFile == null ? (standard, 'default') : (ofFile, 'file');
    }

    final (mode, modeSource) = first('mode', file, 'left_to_right');
    final (alone, aloneSource) = first('first_page_alone', null, true);
    return {
      'mode': mode,
      'mode_source': modeSource,
      'first_page_alone': alone,
      'first_page_alone_source': aloneSource,
      'series_id': series,
      'work_id': series == null ? work : null,
      'library_id': '1',
    };
  }

  Json _find(String id) => [
    ...works.values.expand((all) => all),
    for (final item in next) item['work']! as Json,
  ].firstWhere((work) => work['id'] == id);

  static Json _progress(Json work) {
    final saved = work['progress'] as Json?;
    return {
      'position': saved?['position'],
      'fraction': saved?['fraction'],
      'is_read': saved?['is_read'] ?? false,
      'times_read': 0,
      'last_finished_at': null,
      'updated_at': saved?['updated_at'],
    };
  }

  Json _fullWork(Json work) {
    final id = work['id']! as String;
    return {
      'id': id,
      'title': work['title'],
      'first_published': null,
      'series': [
        for (final one in series)
          if ((works[one['id']] ?? []).contains(work))
            {
              'series_id': one['id'],
              'title': one['title'],
              'number': work['number'],
              'number_unit': work['number_unit'],
              'next': works[one['id']]!
                  .skipWhile((other) => other != work)
                  .skip(1)
                  .where(
                    (other) =>
                        other['number_unit'] == work['number_unit'] &&
                        (other['progress'] as Json?)?['is_read'] != true,
                  )
                  .firstOrNull,
            },
      ],
      'editions': [
        {
          'id': id,
          'kind': 'comic',
          'title': null,
          'edition_number': null,
          'statement': null,
          'publisher': null,
          'published': null,
          'language': null,
          'line': null,
          'coverage': <Json>[],
          'renditions': [
            {
              'id': id,
              'format': 'cbz',
              'page_count': pageCount,
              'cover': null,
              'progress': _progress(work),
            },
          ],
        },
      ],
    };
  }

  Json _rendition(Json work) => {
    'id': work['id'],
    'kind': 'comic',
    'format': 'cbz',
    'capabilities': ['pages'],
    'cover': null,
    'right_to_left': isRightToLeft,
    'progress': _progress(work),
    'pages': [
      for (var i = 0; i < pageCount; i++)
        if (i >= measuredPages)
          {'width': null, 'height': null}
        else if (widePages.contains(i))
          {'width': 300, 'height': 200}
        else
          {'width': 200, 'height': 300},
    ],
    'page_settings': hasFixedPages
        ? _appliedSettings(work['id']! as String)
        : null,
  };

  /// A body, the bytes of a picture, or `null` when there is nothing.
  Object? answer(Uri address) {
    final path = address.path.replaceFirst('/api/v1', '');
    final query = address.queryParameters;
    if (broken.contains(path)) return null;
    if (_settingsOwner(address) case final owner?) {
      return settings[owner] ?? _noSettings;
    }
    bool isFound(Json item) => item['title']!.toString().toLowerCase().contains(
      (query['q'] ?? '').toLowerCase(),
    );
    return switch (path.split('/').skip(1).toList()) {
      ['libraries'] => _part([
        {'id': '1', 'name': 'Shelf'},
        {'id': '2', 'name': 'Attic'},
      ], query),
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
      ['works', final id] => _fullWork(_find(id)),
      ['renditions', final id] => _rendition(_find(id)),
      ['renditions', _, 'pages', final page, 'thumbnail'] =>
        withoutThumbnail.contains(int.parse(page)) ? null : _picture,
      ['renditions', _, 'pages', final page]
          when widePages.contains(int.parse(page)) =>
        _widePicture,
      ['renditions', _, 'pages', _] || ['covers', ...] => _picture,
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

  static final List<int> _widePicture = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAAAAAC4HznGAAAAEElEQVR4nGNoaGhgaGhoAAAM'
    'CAMB'
    'HLUdewAAAABJRU5ErkJggg==',
  );

  /// Grey, as wide and high as a cover.
  static final List<int> _picture = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAAAAACcgYFdAAAADUlEQVR4nGNoaGAAIwANiQMB'
    'Nh/1KwAAAABJRU5ErkJggg==',
  );
}
