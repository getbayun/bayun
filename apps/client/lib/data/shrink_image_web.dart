// SPDX-License-Identifier: MPL-2.0

import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui_web' as ui_web;

import 'package:web/web.dart';

/// Decodes a [file] and makes the image smaller before the graphics card gets
/// it. Flutter itself gives it the whole image first, and one that is wider
/// than the card allows, often 8192 pixels, can't be shown.
Future<ui.Image> shrinkImage(
  Uint8List file,
  ui.TargetImageSizeCallback sizeFor,
) async {
  final whole = await window.createImageBitmap(Blob([file.toJS].toJS)).toDart;
  final ui.TargetImageSize(:width, :height) = sizeFor(
    whole.width,
    whole.height,
  );
  final small = await window
      .createImageBitmap(
        whole,
        ImageBitmapOptions(
          resizeWidth: width!,
          resizeHeight: height!,
          resizeQuality: 'high',
        ),
      )
      .toDart;
  whole.close();
  return await ui_web.createImageFromImageBitmap(small);
}
