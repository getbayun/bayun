// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  late http.Request sent;

  BayunApi answering(
    Object? body, {
    int status = 200,
    String type = 'application/json',
  }) => BayunApi(
    ApiHttpClient(
      MockClient((request) async {
        sent = request;
        return http.Response.bytes(
          utf8.encode(body is String ? body : jsonEncode(body)),
          status,
          headers: {'content-type': type},
        );
      }),
    ),
    baseUrl: Uri.parse('https://home.example.org/bayun/'),
  );

  Map<String, Object?> series(String id) => {
    'id': id,
    'title': 'Żółty smok',
    'cover': null,
    'first_year': 2020,
    'last_year': null,
    'volume_count': 3,
    'chapter_count': 0,
    'work_count': 3,
    'read_count': 0,
  };

  group('an answer', () {
    test('becomes a type, also from a server in a subfolder', () async {
      final api = answering({
        'items': [series('7')],
        'next_cursor': null,
      });
      final page = await api.catalogue.listSeries(xProfileId: '1');

      expect(sent.url.path, '/bayun/api/v1/series');
      expect(sent.headers['X-Profile-Id'], '1');
      expect(page.items.single.id, '7');
      expect(page.items.single.title, 'Żółty smok');
      expect(page.items.single.cover, isNull);
    });

    test('can have fields that this version does not know', () async {
      final api = answering({
        'items': [
          {...series('7'), 'mood': 'dark'},
        ],
        'next_cursor': null,
      });
      final page = await api.catalogue.listSeries();
      expect(page.items, hasLength(1));
    });

    test('can have a kind that this version does not know', () {
      expect(Kind.fromJson('comic'), Kind.comic);
      expect(Kind.fromJson('hologram'), isA<KindUnknown>());
    });
  });

  test('a correction says what to clear and what to leave', () {
    const correction = CorrectEdition(
      title: (value: null),
      publisher: (value: 'Nowa Półka'),
    );
    expect(correction.toJson(), {'title': null, 'publisher': 'Nowa Półka'});
  });

  group('an error', () {
    Matcher fails(int status, Matcher problem) => throwsA(
      isA<ApiException>()
          .having((e) => e.status, 'status', status)
          .having((e) => e.problem, 'problem', problem),
    );

    test('keeps the kind of the problem', () async {
      final api = answering(
        {
          'type': 'https://getbayun.com/problems/not-found',
          'title': 'Not found',
          'status': 404,
          'detail': null,
        },
        status: 404,
        type: 'application/problem+json',
      );
      await expectLater(
        api.catalogue.oneSeries(id: '7'),
        fails(
          404,
          isA<Problem>().having(
            (p) => p.type,
            'type',
            'https://getbayun.com/problems/not-found',
          ),
        ),
      );
    });

    test('from a proxy has only a status', () async {
      final api = answering(
        '<h1>Bad gateway</h1>',
        status: 502,
        type: 'text/html',
      );
      await expectLater(api.server.health(), fails(502, isNull));
    });

    test('with a broken description has only a status', () async {
      for (final body in ['{', '[]', '{"title": 5}']) {
        final api = answering(
          body,
          status: 500,
          type: 'application/problem+json',
        );
        await expectLater(api.server.health(), fails(500, isNull));
      }
    });
  });
}
