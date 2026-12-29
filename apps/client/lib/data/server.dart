// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/pairing.dart';
import 'package:bayun/data/server_clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// Why the server didn't do what the person asked for.
enum ServerProblem {
  /// The text isn't an address.
  wrongAddress,

  /// Nothing answers at the address, or the network is down.
  unreachable,

  /// Something answers, but it isn't Bayun.
  notBayun,

  wrongPassword,

  /// The code of a link was used, or its time has passed.
  wrongCode,
  tooManyAttempts,

  /// The server doesn't know this device any more.
  signedOut,

  /// The server doesn't have it, or the profile can't see it.
  notFound,

  /// Anything else, such as a fault of the server.
  unknown;

  static ServerProblem of(Object error) => switch (error) {
    ServerException(:final problem) => problem,
    ApiException(status: 401, :final problem?)
        when problem.type.endsWith('/wrong-password') =>
      wrongPassword,
    ApiException(:final problem?) when problem.type.endsWith('/wrong-code') =>
      wrongCode,
    ApiException(status: 401) => signedOut,
    ApiException(status: 404, problem: _?) => notFound,
    ApiException(status: 429) => tooManyAttempts,
    ApiException(status: 502 || 503 || 504) => unreachable,
    ApiException(problem: null) => notBayun,
    ApiException() => unknown,
    // The generated code reports an answer it can't read with an error.
    FormatException() || Error() => notBayun,
    // No network, no such name, a wrong certificate or no answer in time.
    _ => unreachable,
  };
}

class ServerException implements Exception {
  const new(this.problem);

  final ServerProblem problem;
}

/// Creates the client for all requests. Tests put a fake one here.
final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

/// The server that the web app came from. `null` in other apps, where a person
/// types the address (ADR-0084).
final ownServerProvider = Provider<Uri?>(
  (ref) => kIsWeb ? Uri.parse(Uri.base.origin) : null,
);

final serverRepositoryProvider = Provider<ServerRepository>(
  (ref) => ServerRepository(
    ref.watch(httpClientProvider),
    isBrowser: ref.watch(ownServerProvider) != null,
  ),
);

/// What the app does with a server before it is connected.
class ServerRepository {
  const new(this._client, {required this.isBrowser});

  final http.Client _client;

  /// Whether the token goes to a cookie (ADR-0083).
  final bool isBrowser;

  static const _patience = Duration(seconds: 8);

  /// Finds the server from what a person typed. Without `https://` or `http://`
  /// the safe one is tried first.
  Future<Uri> find(String text) async {
    var problem = ServerProblem.wrongAddress;
    for (final address in addresses(text)) {
      try {
        final health = await _api(address).server.health().timeout(_patience);
        if (health.status == 'ok') return address;
        problem = ServerProblem.notBayun;
        // A broken answer comes as an error, see [ServerProblem.of].
        // ignore: avoid_catches_without_on_clauses
      } catch (error) {
        final next = ServerProblem.of(error);
        // An answer from something else says more than no answer.
        if (problem != ServerProblem.notBayun) problem = next;
      }
    }
    throw ServerException(problem);
  }

  Future<Connection> signIn(
    Uri server, {
    required String login,
    required String password,
    required String deviceName,
  }) async {
    final body = SignIn(
      login: login,
      password: password,
      deviceName: deviceName,
      inCookie: isBrowser,
    );
    return _connection(server, await _api(server).devices.signIn(body: body));
  }

  /// Connects with the code of [link], which works only once.
  Future<Connection> pair(PairingLink link) async {
    final body = Pairing(code: link.code, inCookie: isBrowser);
    final answer = await _api(link.server).devices.pair(body: body);
    return _connection(link.server, answer);
  }

  static Connection _connection(Uri server, NewToken answer) => Connection(
    server: server,
    token: answer.token,
    deviceId: answer.device.id,
    isLimitedToProfile: answer.device.profileId != null,
    profileId: answer.device.profileId,
  );

  BayunApi _api(Uri server) =>
      BayunApi(ApiHttpClient(_client), baseUrl: server);

  /// The addresses that [text] can mean, the best first.
  static List<Uri> addresses(String text) {
    final typed = text.trim();
    final hasScheme = typed.contains('://');
    return [
      for (final start in hasScheme ? [''] : ['https://', 'http://'])
        if (Uri.tryParse('$start$typed') case final uri?
            when RegExp(r'^[^%]+$').hasMatch(uri.host) &&
                ['https', 'http'].contains(uri.scheme))
          Uri(
            scheme: uri.scheme,
            host: uri.host,
            port: uri.hasPort ? uri.port : null,
            path: uri.path.replaceFirst(RegExp(r'/+$'), ''),
          ),
    ];
  }
}

/// Sends requests to the connected server. Only `data` uses it.
final connectedClientProvider = Provider<http.Client>((ref) {
  final connection = ref.watch(connectionProvider);
  if (connection == null) throw StateError('The app is not connected.');
  return _ConnectedClient(
    _ListeningClient(
      ref.watch(httpClientProvider),
      ref.watch(serverClockProvider),
    ),
    connection,
    onSignedOut: () => ref.read(connectionProvider.notifier).forget(),
  );
});

/// The API of the connected server. Only repositories use it.
final apiProvider = Provider<BayunApi>(
  (ref) => BayunApi(
    ref.watch(connectedClientProvider),
    baseUrl: ref.watch(connectionProvider)!.server,
  ),
);

/// Adds the token and the profile to every request.
class _ConnectedClient extends ApiHttpClient {
  new(super._inner, this._connection, {required this.onSignedOut});

  final Connection _connection;

  /// Called when the server doesn't know the token any more.
  final Future<void> Function() onSignedOut;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_connection.token case final token?) {
      request.headers['Authorization'] = 'Bearer $token';
    } else {
      // Shows the server that no other page sent it (ADR-0083).
      request.headers['X-Bayun-App'] = '1';
    }
    if (_connection.profileId case final id?) {
      request.headers['X-Profile-Id'] = id;
    }
    try {
      return await super.send(request);
    } on ApiException catch (error) {
      // Without a problem from Bayun, a proxy can be asking for a password.
      if (error.status == 401 && error.problem != null) await onSignedOut();
      rethrow;
    }
  }
}

/// Learns the time of the server from its answers, also from refusals.
class _ListeningClient extends http.BaseClient {
  new(this._inner, this._clock);

  final http.Client _inner;
  final ServerClock _clock;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final answer = await _inner.send(request);
    // A browser or a proxy can keep other answers, with their old date.
    if (request.method != 'GET' || request.url.path.endsWith('/health')) {
      _clock.hear(answer.headers['date']);
    }
    return answer;
  }

  @override
  void close() => _inner.close();
}

/// Whether [server] has an address that means a different computer on every
/// device.
bool isOnThisDevice(Uri server) =>
    const ['localhost', '127.0.0.1', '::1'].contains(server.host);
