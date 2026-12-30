// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/data/server_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

final comicRepositoryProvider = Provider<ComicRepository>(
  (ref) => ComicRepository(
    ref.watch(apiProvider),
    ref.watch(connectedClientProvider),
    ref.watch(connectionProvider)!.server,
  ),
);

/// A work with the rendition to read.
typedef OpenedWork = ({FullWork work, FullRendition rendition});

/// Opens comics and gets their pages.
class ComicRepository {
  new(this._api, this._client, this._server);

  final BayunApi _api;
  final http.Client _client;
  final Uri _server;

  /// Files of the last pages. A page is decoded again after a turn of the
  /// screen or a zoom, and it shouldn't be downloaded again for that.
  final _files = <Uri, Future<Uint8List>>{};
  static const _filesKept = 12;

  /// What Flutter shows on every system. The server converts other pages when
  /// it can (ADR-0095).
  static const formats = {'X-Bayun-Formats': 'jpeg, png, webp, gif'};

  /// How long the server has to say where someone was. A downloaded comic opens
  /// without it then.
  static const _patience = Duration(seconds: 2);

  /// The pages of [copy], with the place and the settings from the server when
  /// it answers in time.
  Future<OpenedWork> openCopy(DownloadedCopy copy) async {
    try {
      final (work, now) = await (
        _api.catalogue.oneWork(id: copy.work.id),
        _api.catalogue.rendition(id: copy.rendition.id),
      ).wait.timeout(_patience);
      return (
        work: work,
        rendition: copy.rendition.withPlace(now.progress, now.pageSettings),
      );
      // Whatever it was, the comic is here.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return (work: copy.work, rendition: copy.rendition);
    }
  }

  /// Opens the rendition that was read last, or else the oldest one, whose
  /// cover the lists show.
  Future<OpenedWork> open(String id) async {
    final work = await _api.catalogue.oneWork(id: id);
    final renditions = [
      for (final edition in work.editions) ...edition.renditions,
    ];
    if (renditions.isEmpty) {
      throw const ServerException(ServerProblem.notFound);
    }
    final chosen = renditions.reduce((a, b) {
      final (first, second) = (a.progress.updatedAt, b.progress.updatedAt);
      if (first != null || second != null) {
        return second == null || (first != null && !second.isAfter(first))
            ? a
            : b;
      }
      return int.parse(b.id) < int.parse(a.id) ? b : a;
    });
    return (
      work: work,
      rendition: await _api.catalogue.rendition(id: chosen.id),
    );
  }

  /// The image of a page, counted from 0, not larger than [within]. It comes
  /// from the server when [copy] doesn't have it.
  ImageProvider page(
    String rendition,
    int number,
    Size within, {
    DownloadedCopy? copy,
  }) => ServerImage(
    Uri.parse('$_server/api/v1/renditions/$rendition/pages/$number'),
    (address) async => await copy?.page(number) ?? await _file(address),
    within: within,
  );

  Future<Uint8List> _file(Uri address) {
    final file = _files.remove(address) ?? _download(address);
    _files[address] = file;
    if (_files.length > _filesKept) {
      unawaited(_files.remove(_files.keys.first));
    }
    return file;
  }

  Future<Uint8List> _download(Uri address) async {
    try {
      final page = await _client.get(address, headers: formats);
      return page.bodyBytes;
    } catch (_) {
      unawaited(_files.remove(address));
      rethrow;
    }
  }
}

extension KnownPlace on FullRendition {
  /// The same comic with another place and other settings.
  FullRendition withPlace(
    ReadingProgress progress,
    AppliedSettings? settings,
  ) => FullRendition.fromJson({
    ...toJson(),
    'progress': progress.toJson(),
    'page_settings': settings?.toJson(),
  });
}
