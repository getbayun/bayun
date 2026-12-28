// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:api_client/src/generated/exports.dart';
import 'package:http/http.dart' as http;

/// The server answered, but not with what was asked for.
class ApiException implements Exception {
  /// Creates an exception for an answer with [status].
  const new(this.status, [this.problem]);

  /// The HTTP status.
  final int status;

  /// What the server says about it. `null` when the answer didn't come from
  /// Bayun, for example from a proxy in front of it.
  final Problem? problem;

  @override
  String toString() => 'ApiException: $status ${problem?.type ?? ''}';
}

/// Turns the errors of the server into an [ApiException].
///
/// The generated code only knows the status of an error. The app needs the
/// `type` from the answer to choose the text for the person (ADR-0071).
class ApiHttpClient extends http.BaseClient {
  /// Creates a client that sends requests with [_inner].
  new(this._inner);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    if (response.statusCode < 400) return response;
    final body = await response.stream.toBytes();
    throw ApiException(response.statusCode, _problem(response, body));
  }

  @override
  void close() => _inner.close();

  static Problem? _problem(http.StreamedResponse response, List<int> body) {
    final type = response.headers['content-type'] ?? '';
    if (!type.startsWith('application/problem+json')) return null;
    try {
      final json = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
      return Problem.fromJson(json);
      // The answer comes from outside, so it can be broken in any way. The
      // generated code reports that with errors, not with exceptions.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return null;
    }
  }
}
