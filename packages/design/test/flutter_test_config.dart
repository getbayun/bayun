// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads our fonts. The font that Flutter uses in tests draws every letter as a
/// square, so nothing about the size of text would be true.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final name in ['SofiaSans', 'SofiaSansCondensed']) {
    // The theme uses the names that other packages see.
    final loader = FontLoader('packages/design/$name')
      ..addFont(rootBundle.load('fonts/$name.ttf'));
    await loader.load();
  }
  await testMain();
}
