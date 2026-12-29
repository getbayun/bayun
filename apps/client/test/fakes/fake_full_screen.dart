// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/full_screen.dart';

/// A browser that allows full screen.
class FakeFullScreen implements FullScreen {
  final _changes = StreamController<void>.broadcast(sync: true);

  @override
  bool isOn = false;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  void turn({required bool isOn}) {
    this.isOn = isOn;
    // Like in a browser, not at once.
    scheduleMicrotask(() => _changes.add(null));
  }
}
