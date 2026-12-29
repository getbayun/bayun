// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/server.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:http/http.dart' as http;

/// The thumbnails of an open comic, by the ID of its rendition.
final ProviderFamily<PageThumbnails, String> pageThumbnailsProvider = Provider
    .autoDispose
    .family(
      (ref, rendition) => PageThumbnails(
        ref.watch(connectedClientProvider),
        Uri.parse(
          '${ref.watch(connectionProvider)!.server}'
          '/api/v1/renditions/$rendition/pages/',
        ),
      ),
    );

/// Small images of pages. The server makes each one when it is asked for, so
/// only those on the screen should be (ADR-0093).
class PageThumbnails {
  new(this._client, this._pages);

  final http.Client _client;
  final Uri _pages;

  /// A thumbnail has about 30 KB, so those of a whole comic fit in memory.
  final _files = <int, Uint8List>{};

  /// The server can't make these.
  final _missing = <int>{};

  Uint8List? ready(int page) => _files[page];

  /// Whether the server said that it can't make it.
  bool isMissing(int page) => _missing.contains(page);

  /// `null` when there is none or it can't come now. When [gone] completes, the
  /// server doesn't have to make it any more.
  Future<Uint8List?> load(int page, {required Future<void> gone}) async {
    if (_missing.contains(page)) return null;
    final request = http.AbortableRequest(
      'GET',
      _pages.resolve('$page/thumbnail'),
      abortTrigger: gone,
    );
    try {
      final answer = await _client.send(request);
      return _files[page] = await answer.stream.toBytes();
    } on ApiException catch (error) {
      // Neither a format without thumbnails nor a damaged page gets better.
      if (error.status case 404 || 500) _missing.add(page);
    } on http.ClientException {
      // No connection, or nobody waits any more.
    }
    return null;
  }
}
