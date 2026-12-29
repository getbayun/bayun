// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:bayun/data/shrink_image.dart'
    if (dart.library.js_interop) 'package:bayun/data/shrink_image_web.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// A picture that needs the token of this device. The address alone says which
/// one it is.
// shortcut: Android keeps pictures only in memory and gets them again after a
// restart, a browser keeps them. Offline reading brings files on the device.
@immutable
class ServerImage extends ImageProvider<ServerImage> {
  const new(this.address, this._get, {this.within});

  final Uri address;

  /// It is decoded only as large as it fits in here, or whole without it.
  final Size? within;
  final Future<Uint8List> Function(Uri address) _get;

  @override
  Future<ServerImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    ServerImage key,
    ImageDecoderCallback decode,
  ) => kIsWeb && within != null
      ? OneFrameImageStreamCompleter(
          _load(
            (file) async => ImageInfo(image: await shrinkImage(file, _sizeFor)),
          ),
        )
      : MultiFrameImageStreamCompleter(
          codec: _load(
            (file) async => await decode(
              await ui.ImmutableBuffer.fromUint8List(file),
              getTargetSize: within == null ? null : _sizeFor,
            ),
          ),
          scale: 1,
        );

  /// The largest size within [within], but never larger than the image.
  ui.TargetImageSize _sizeFor(int width, int height) {
    final Size(width: widest, height: highest) = within!;
    final scale = min(1, min(widest / width, highest / height));
    return ui.TargetImageSize(
      width: max(1, (width * scale).round()),
      height: max(1, (height * scale).round()),
    );
  }

  Future<T> _load<T>(Future<T> Function(Uint8List file) decode) async {
    try {
      return await decode(await _get(address));
      // Whatever it was, the next look at this picture has to try again.
    } catch (_) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ServerImage &&
      other.address == address &&
      other.within == within;

  @override
  int get hashCode => Object.hash(address, within);
}
