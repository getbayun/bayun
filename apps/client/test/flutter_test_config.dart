// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the real fonts. The font that Flutter uses in tests draws every letter
/// as a square, so nothing about the size of text would be true.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final manifest = await rootBundle.loadString('FontManifest.json');
  for (final font in jsonDecode(manifest) as List<dynamic>) {
    final {'family': String family, 'fonts': List<dynamic> files} =
        font as Map<String, dynamic>;
    final loader = FontLoader(family);
    for (final file in files.cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(file['asset'] as String));
    }
    await loader.load();
  }
  await testMain();
}
