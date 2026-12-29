// SPDX-License-Identifier: MPL-2.0

import 'dart:typed_data';
import 'dart:ui' as ui;

/// Only a browser needs it. Everywhere else Flutter decodes an image at the
/// size that it asks for.
Future<ui.Image> shrinkImage(
  Uint8List file,
  ui.TargetImageSizeCallback sizeFor,
) => throw UnsupportedError('Only for a browser');
