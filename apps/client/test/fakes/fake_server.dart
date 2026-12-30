// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:bayun/data/connection.dart';
import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:http_parser/http_parser.dart';

import 'fake_library.dart';

/// The Bayun server without a network. It answers only what a test needs.
class FakeServer {
  /// Where it listens. Nothing answers at other addresses.
  Uri address = Uri.parse('https://bayun.example.org');

  List<String> profiles = ['Tavi'];

  /// The only profile that the next device can use.
  String? onlyProfile;

  String codeExpiresAt = '2099-01-01T00:00:00.000Z';

  /// Works once.
  String? code = 'K7QP-2M9X';

  /// Set to `false` to disconnect the device or the network.
  bool knowsToken = true;
  bool isOnline = true;

  /// The paths of requests that get no answer.
  final unreachable = <String>{};

  /// The status of every answer, without a problem that Bayun would send.
  int? proxyError;

  /// What the profile can read.
  FakeLibrary library = FakeLibrary();

  /// What a profile can read instead of [library], by its ID.
  final libraries = <String, FakeLibrary>{};

  /// Of the server. Empty for one from before 0.1.0, which doesn't say it.
  String version = '0.1.0';

  /// `app.json` of the latest release of the app, or `null` when GitHub doesn't
  /// answer.
  Map<String, Object?>? latestRelease;

  /// The `ETag` of the web app that the server has.
  String? webVersion;

  /// Renditions that are gone from the server.
  final gone = <String>{};

  final requests = <http.Request>[];

  /// How far its clock is from the clock of the device. `null` when a proxy
  /// removes the date of the answers.
  Duration? clockDifference;

  late final http.Client client = MockClient((request) async {
    final answer = await _answer(request);
    return http.Response.bytes(
      answer.bodyBytes,
      answer.statusCode,
      headers: {
        ...answer.headers,
        if (clockDifference case final difference?)
          'date': formatHttpDate(clock.now().add(difference)),
      },
    );
  });

  /// Whether a time in [body] is more than 5 minutes ahead (ADR-0077).
  bool _isAhead(Map<String, Object?> body) {
    final now = clock.now().add(clockDifference ?? Duration.zero);
    return [body['read_at'], body['ended_at']].nonNulls.any(
      (time) =>
          DateTime.parse(time as String)
              .isAfter(now.add(const Duration(minutes: 5))),
    );
  }

  Future<http.Response> _answer(http.Request request) async {
    requests.add(request);
    if (latestRelease case final release?
        when request.url.host != address.host) {
      return switch (request.url.toString()) {
        'https://getbayun.com/app/index.json' => _json(200, {
          'latest': 'https://github.com/latest/app.json',
        }),
        'https://github.com/latest/app.json' => _json(200, release),
        'https://getbayun.com/app/dev.json' => _json(200, {
          'latest': 'https://github.com/early/app.json',
        }),
        'https://github.com/early/app.json' => _json(200, {
          ...release,
          'version': '0.2.1-dev.7',
          'changes': {
            'en': ['An early change'],
          },
        }),
        _ => throw http.ClientException('no answer'),
      };
    }
    final isHere = request.url.toString().startsWith('$address/');
    if (!isOnline || !isHere || unreachable.contains(request.url.path)) {
      throw http.ClientException('no answer');
    }
    if (proxyError case final status?) return http.Response('<html>', status);
    final path = request.url.path.substring(address.path.length);
    return switch ((request.method, path)) {
      ('GET', '/health') => _json(200, {'status': 'ok'}),
      ('HEAD', '/main.dart.js') => http.Response(
        '',
        200,
        headers: {'etag': ?webVersion},
      ),
      ('POST', '/api/v1/tokens') => _signIn(request),
      ('POST', '/api/v1/tokens/pair') => _pair(request),
      _ when !knowsToken => _problem(401, 'unauthorized'),
      ('GET', '/api/v1/server') when version.isNotEmpty => _json(200, {
        'version': version,
      }),
      ('GET', '/api/v1/profiles') => _json(200, {
        'items': [
          for (final (index, name) in profiles.indexed)
            {
              'id': '${index + 1}',
              'name': name,
              'library_ids': <String>[],
              'saves_history': true,
            },
        ],
        'next_cursor': null,
      }),
      ('POST', '/api/v1/pairing-codes') => _json(201, {
        'code': code,
        'expires_at': codeExpiresAt,
      }),
      ('DELETE', '/api/v1/tokens/7') => http.Response('', 204),
      ('GET', _) => switch ((libraries[request.headers['X-Profile-Id']] ??
              library)
          .answer(request.url)) {
        final List<int> picture => http.Response.bytes(picture, 200),
        final Map<String, Object?> body => _json(200, body),
        _ => _problem(404, 'not-found'),
      },
      ('PUT', _)
          when library.broken.contains(path.replaceFirst('/api/v1', '')) =>
        _problem(500, 'internal'),
      ('PUT' || 'POST', _)
          when gone.any((id) => path.contains('/renditions/$id/')) =>
        _problem(404, 'not-found'),
      ('PUT' || 'POST', _)
          when request.body.isNotEmpty &&
              _isAhead(jsonDecode(request.body) as Map<String, Object?>) =>
        _problem(400, 'invalid-request'),
      ('PUT', _) || ('POST', _)
          when path.startsWith('/api/v1/renditions/') ||
              path.endsWith('/page-settings') =>
        switch (library.put(
          request.url,
          jsonDecode(request.body) as Map<String, Object?>,
        )) {
          final Map<String, Object?> body => _json(200, body),
          _ => http.Response('', 204),
        },
      _ => _problem(404, 'not-found'),
    };
  }

  http.Response _signIn(http.Request request) {
    final body = jsonDecode(request.body) as Map<String, Object?>;
    if (body['password'] != 'correct horse') {
      return _problem(401, 'wrong-password');
    }
    return _connected(body);
  }

  http.Response _pair(http.Request request) {
    final body = jsonDecode(request.body) as Map<String, Object?>;
    if (body['code'] != code) return _problem(401, 'wrong-code');
    code = null;
    return _connected(body);
  }

  http.Response _connected(Map<String, Object?> body) => _json(201, {
    'token': body['in_cookie']! as bool ? null : 'secret',
    'device': {
      'id': '7',
      'device_name': body['device_name'] ?? 'Phone',
      'profile_id': onlyProfile,
      'created_at': '2026-12-28T12:00:00.000Z',
    },
  });

  static http.Response _json(int status, Map<String, Object?> body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status);

  static http.Response _problem(int status, String type) => http.Response(
    jsonEncode({
      'type': 'https://getbayun.com/problems/$type',
      'title': type,
      'status': status,
      'detail': null,
    }),
    status,
    headers: {'content-type': 'application/problem+json'},
  );
}

/// Keeps the connection in memory.
class FakeConnectionStore implements ConnectionStore {
  Connection? saved;

  @override
  Future<Connection?> read() async => saved;

  @override
  Future<void> write(Connection connection) async => saved = connection;

  @override
  Future<void> clear() async => saved = null;
}
