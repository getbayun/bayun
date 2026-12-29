// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/reload_page.dart'
    if (dart.library.js_interop) 'package:bayun/data/reload_page_web.dart';
import 'package:bayun/data/server.dart';
import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// Loads the page again. Tests put something else here.
final reloadPageProvider = Provider<VoidCallback>((ref) => reloadPage);

/// Whether the server has another web app than the one that runs (ADR-0091).
/// Always `false` outside a browser.
final webVersionProvider = NotifierProvider<WebVersionController, bool>(
  WebVersionController.new,
);

class WebVersionController extends Notifier<bool> {
  static const _pause = Duration(minutes: 15);
  static const _patience = Duration(seconds: 8);

  /// The `ETag` of the app that runs.
  // shortcut: it is asked for right after the start, not taken from the file
  // that the browser loaded. An update within that second goes unnoticed.
  String? _own;
  DateTime? _asked;

  @override
  bool build() {
    final server = ref.watch(ownServerProvider);
    if (server == null) return false;
    final file = server.replace(path: '/main.dart.js');
    final lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_ask(file)),
    );
    ref.onDispose(lifecycle.dispose);
    unawaited(_ask(file));
    return false;
  }

  Future<void> _ask(Uri file) async {
    final now = clock.now();
    if (_asked case final asked? when now.difference(asked).abs() < _pause) {
      return;
    }
    _asked = now;
    try {
      final client = ref.read(httpClientProvider);
      final answer = await client.head(file).timeout(_patience);
      final tag = answer.headers['etag'];
      if (!ref.mounted || answer.statusCode != 200 || tag == null) return;
      _own ??= tag;
      if (tag != _own) state = true;
    } on http.ClientException {
      // There is no connection. It asks again later.
    } on TimeoutException {
      // The same.
    }
  }
}
