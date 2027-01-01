// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/api_client.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/cover_files.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/data/server_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

final coversProvider = Provider<Covers>(
  (ref) => Covers(
    ref.watch(connectedClientProvider),
    ref.watch(connectionProvider)!.server,
    ref.watch(coverFilesProvider),
  ),
);

/// The pictures of covers from the connected server.
class Covers {
  const new(this._client, this._server, this._files);

  final http.Client _client;
  final Uri _server;
  final CoverFiles? _files;

  /// `null` when the server has no cover.
  ImageProvider? of(Cover? cover) => cover == null
      ? null
      : ServerImage(
          Uri.parse('$_server${cover.large}'),
          _load,
          forget: _files?.forget,
        );

  Future<Uint8List> _load(Uri address) =>
      _files?.load(address, _download) ?? _download(address);

  Future<Uint8List> _download(Uri address) async =>
      (await _client.get(address)).bodyBytes;
}
