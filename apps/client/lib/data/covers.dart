// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:ui' as ui;

import 'package:api_client/api_client.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/server.dart';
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
      : CoverImage(_client, Uri.parse('$_server${cover.large}'));
}

/// A picture that needs the token of this device. The same address never leads
/// to another picture, so the address alone says which one it is.
// shortcut: Android keeps covers only in memory and gets them again after a
// restart, a browser keeps them. Offline reading brings files on the device.
@immutable
class CoverImage extends ImageProvider<CoverImage> {
  const new(this._client, this.address);

  final http.Client _client;
  final Uri address;

  @override
  Future<CoverImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(CoverImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    try {
      final answer = await _client.get(address);
      return await decode(
        await ui.ImmutableBuffer.fromUint8List(answer.bodyBytes),
      );
      // Whatever it was, the next look at this cover has to try again.
    } catch (_) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is CoverImage && other.address == address;

  @override
  int get hashCode => address.hashCode;
}
