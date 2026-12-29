// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/connection.dart';
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http_parser/http_parser.dart';

final serverClockProvider = Provider<ServerClock>((ref) {
  // Another server has another clock.
  ref.watch(connectionProvider.select((connection) => connection?.server));
  return ServerClock();
});

/// How far the clock of the server is from the clock of this device
/// (ADR-0098).
class ServerClock {
  /// Smaller differences come from the network and from whole seconds.
  static const _tolerance = Duration(minutes: 1);

  Duration? _difference;

  /// Whether the server has already said its time.
  bool get isKnown => _difference != null;

  /// What to add to a time of this device.
  Duration get correction => switch (_difference) {
    final difference? when difference.abs() > _tolerance => difference,
    _ => Duration.zero,
  };

  /// Learns the time from the `Date` of an answer that comes right now.
  void hear(String? date) {
    try {
      _difference = parseHttpDate(date!).difference(clock.now());
      // Without a date, or with a broken one, the clocks count as equal.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      _difference ??= Duration.zero;
    }
  }
}
