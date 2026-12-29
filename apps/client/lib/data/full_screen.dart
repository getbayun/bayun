// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/full_screen_none.dart'
    if (dart.library.js_interop) 'package:bayun/data/full_screen_web.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Shows the app without the bars of the browser (ADR-0092).
abstract interface class FullScreen {
  bool get isOn;

  /// The person can leave it at any time, for example with Escape.
  Stream<void> get changes;

  /// A browser allows it only right after a tap or a key.
  void turn({required bool isOn});
}

/// `null` where the browser doesn't allow it, and outside a browser.
final fullScreenApiProvider = Provider<FullScreen?>((ref) => findFullScreen());

/// Whether full screen is on, or `null` where there is none.
final fullScreenProvider = NotifierProvider<FullScreenController, bool?>(
  FullScreenController.new,
);

class FullScreenController extends Notifier<bool?> {
  FullScreen? _api;

  @override
  bool? build() {
    final api = _api = ref.watch(fullScreenApiProvider);
    if (api == null) return null;
    final changes = api.changes.listen((_) => state = api.isOn);
    ref.onDispose(() => unawaited(changes.cancel()));
    return api.isOn;
  }

  void turn({required bool isOn}) {
    if (_api case final api? when api.isOn != isOn) api.turn(isOn: isOn);
  }
}
