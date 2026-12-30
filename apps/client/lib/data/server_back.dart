// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/server.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Changes when the server answers again. Only something that couldn't reach it
/// should listen, because this asks the server until then.
final NotifierProvider<ServerBack, int> serverBackProvider =
    NotifierProvider.autoDispose(ServerBack.new);

class ServerBack extends Notifier<int> {
  /// Between two questions, and for the answer to one.
  static const pause = Duration(seconds: 5);

  bool _isAsking = false;

  @override
  int build() {
    final timer = Timer.periodic(pause, (_) => unawaited(_ask()));
    ref.onDispose(timer.cancel);
    return 0;
  }

  Future<void> _ask() async {
    final state = WidgetsBinding.instance.lifecycleState;
    final isHidden = state != null && state != AppLifecycleState.resumed;
    if (_isAsking || isHidden) return;
    _isAsking = true;
    try {
      await ref.read(apiProvider).server.health().timeout(pause);
      if (ref.mounted) this.state++;
      // Whatever it was, the next question comes soon.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
    } finally {
      _isAsking = false;
    }
  }
}
