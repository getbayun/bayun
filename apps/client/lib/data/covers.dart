// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/api_client.dart';
import 'package:bayun/data/connection.dart';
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
  ),
);

/// The pictures of covers from the connected server.
class Covers {
  const new(this._client, this._server);

  final http.Client _client;
  final Uri _server;

  /// `null` when the server has no cover.
  ImageProvider? of(Cover? cover) => cover == null
      ? null
      : ServerImage(Uri.parse('$_server${cover.large}'), _load);

  Future<Uint8List> _load(Uri address) async =>
      (await _client.get(address)).bodyBytes;
}
