// SPDX-License-Identifier: MPL-2.0

import 'dart:typed_data';

import 'package:bayun/data/cover_files_device.dart'
    if (dart.library.js_interop) 'package:bayun/data/cover_files_web.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The covers saved on this device (ADR-0102). `null` in a browser, which keeps
/// them by itself.
final coverFilesProvider = Provider<CoverFiles?>((ref) => openCoverFiles());

/// Another picture has another address, so a saved one never gets old.
abstract interface class CoverFiles {
  /// From the device, or from [download], and then it is saved too.
  Future<Uint8List> load(
    Uri address,
    Future<Uint8List> Function(Uri address) download,
  );

  /// Deletes one that can't be shown, so that it is downloaded again.
  Future<void> forget(Uri address);

  Future<void> clear();
}
