// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// A picture that needs the token of this device. The address alone says which
/// one it is.
// shortcut: Android keeps pictures only in memory and gets them again after a
// restart, a browser keeps them. Offline reading brings files on the device.
@immutable
class ServerImage extends ImageProvider<ServerImage> {
  const new(this.address, this._get);

  final Uri address;
  final Future<Uint8List> Function(Uri address) _get;

  @override
  Future<ServerImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    ServerImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    try {
      final bytes = await _get(address);
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
      // Whatever it was, the next look at this picture has to try again.
    } catch (_) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ServerImage && other.address == address;

  @override
  int get hashCode => address.hashCode;
}
