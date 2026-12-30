// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:api_client/api_client.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/server.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:http/http.dart' as http;

/// An open comic: the ID of its rendition, and its copy on this device.
typedef OpenedPages = ({String rendition, DownloadedCopy? copy});

/// The thumbnails of an open comic.
final ProviderFamily<PageThumbnails, OpenedPages> pageThumbnailsProvider =
    Provider.autoDispose.family(
      (ref, opened) => PageThumbnails(
        ref.watch(connectedClientProvider),
        Uri.parse(
          '${ref.watch(connectionProvider)!.server}'
          '/api/v1/renditions/${opened.rendition}/pages/',
        ),
        copy: opened.copy,
      ),
    );

/// Small images of pages. The server makes each one when it is asked for, so
/// only those on the screen should be (ADR-0093).
class PageThumbnails {
  new(this._client, this._pages, {this._copy});

  final http.Client _client;
  final Uri _pages;
  final DownloadedCopy? _copy;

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
    if (_copy case final copy?) {
      final file = await copy.thumbnail(page);
      if (file != null && file.isEmpty) {
        _missing.add(page);
        return null;
      }
      final here = file ?? await _shrinkNext(copy, page, gone);
      if (here != null) return _files[page] = here;
    }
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

  /// Ends when the last page so far is small.
  Future<void> _shrunk = Future.value();

  /// The page from the device, made smaller. One at a time, because a large
  /// one takes much memory (ADR-0099).
  Future<Uint8List?> _shrinkNext(
    DownloadedCopy copy,
    int page,
    Future<void> gone,
  ) {
    var isGone = false;
    unawaited(gone.then((_) => isGone = true));
    final before = _shrunk;
    final small = () async {
      await before;
      if (isGone) return null;
      final file = await copy.page(page);
      return file == null ? null : await shrinkPage(file);
    }();
    _shrunk = small;
    return small;
  }
}

/// The width of a thumbnail from the server (ADR-0093).
const _width = 240;

/// A larger page has too many pixels to be decoded only for a small image.
const _mostPixels = 12000000;

/// A small PNG of the page in [file]. `null` for a very large page, and for a
/// damaged one.
Future<Uint8List?> shrinkPage(Uint8List file) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(file);
    final page = await ui.ImageDescriptor.encoded(buffer);
    buffer.dispose();
    try {
      if (page.width * page.height > _mostPixels) return null;
      final codec = await page.instantiateCodec(
        targetWidth: min(_width, page.width),
      );
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      final small = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return small?.buffer.asUint8List();
    } finally {
      page.dispose();
    }
    // The engine throws more than one type for a file that it can't read.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return null;
  }
}
