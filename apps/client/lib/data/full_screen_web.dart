// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:bayun/data/full_screen.dart';
import 'package:web/web.dart';

FullScreen? findFullScreen() {
  // Safari on an iPhone doesn't have it at all.
  final isAllowed = document.getProperty<JSAny?>('fullscreenEnabled'.toJS);
  return isAllowed.dartify() == true ? const _BrowserFullScreen() : null;
}

class _BrowserFullScreen implements FullScreen {
  const new();

  @override
  bool get isOn => document.fullscreenElement != null;

  @override
  Stream<void> get changes =>
      const EventStreamProvider<Event>('fullscreenchange').forTarget(document);

  @override
  void turn({required bool isOn}) {
    final done = isOn
        ? document.documentElement!.requestFullscreen(
            FullscreenOptions(navigationUI: 'hide'),
          )
        : document.exitFullscreen();
    // The browser can refuse, and then everything stays as it is.
    unawaited(done.toDart.then((_) {}, onError: (Object _) {}));
  }
}
