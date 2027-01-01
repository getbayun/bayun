// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/waiting_store_device.dart'
    if (dart.library.js_interop) 'package:bayun/data/waiting_store_web.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum WaitingKind {
  /// Where someone is in a comic. Only the latest one waits.
  place,

  /// The last page, which finishes a reading. A later place doesn't replace it.
  finished,

  session,

  /// How a series or a work is read. Only the latest one waits. What it belongs
  /// to stands in place of the rendition.
  settings;

  /// Of which kind an earlier one doesn't have to wait any more.
  WaitingKind? get replaces => switch (this) {
    place || finished => place,
    session => null,
    settings => settings,
  };
}

/// The profile that something waits for. A profile has its number only on its
/// own server.
typedef WaitingOwner = ({String server, String profile});

/// Something that the server doesn't know yet.
@immutable
class WaitingReport {
  const new({
    required this.id,
    required this.kind,
    required this.rendition,
    required this.body,
  });

  /// Never used again, also for the next place in the same comic.
  final int id;
  final WaitingKind kind;
  final String rendition;

  /// What the server gets, and next to it entries of the app itself, whose
  /// names start with [ownPrefix].
  final Map<String, Object?> body;

  static const ownPrefix = 'waiting_';

  /// [body] without the entries of the app, because models refuse others.
  Map<String, Object?> get forServer => {
    for (final MapEntry(:key, :value) in body.entries)
      if (!key.startsWith(ownPrefix)) key: value,
  };
}

/// Keeps what waits for the server, in the order in which it happened
/// (ADR-0098).
abstract interface class WaitingStore {
  /// The last page replaces the place too, because it is the place.
  Future<void> add(
    WaitingOwner owner,
    WaitingKind kind,
    String rendition,
    Map<String, Object?> body,
  );

  /// What has waited for the longest time.
  Future<WaitingReport?> next(WaitingOwner owner);

  /// Everything that waits, the oldest first.
  Future<List<WaitingReport>> all(WaitingOwner owner);

  /// The latest place in a rendition.
  Future<WaitingReport?> place(WaitingOwner owner, String rendition);

  Future<void> remove(int id);

  /// Whether something of any profile waits for [server].
  Future<bool> hasAny(String server);

  Future<void> clear(String server);

  Future<void> close();
}

final waitingStoreProvider = Provider<WaitingStore>((ref) {
  final store = openWaitingStore();
  ref.onDispose(store.close);
  return store;
});

/// Forgets everything when the app ends. For a browser and for tests.
class MemoryWaitingStore implements WaitingStore {
  final _waiting = <({WaitingOwner owner, WaitingReport report})>[];
  int _lastId = 0;

  @override
  Future<void> add(
    WaitingOwner owner,
    WaitingKind kind,
    String rendition,
    Map<String, Object?> body,
  ) async {
    if (kind.replaces case final old?) {
      _waiting.removeWhere(
        (one) =>
            one.owner == owner &&
            one.report.kind == old &&
            one.report.rendition == rendition,
      );
    }
    final report = WaitingReport(
      id: ++_lastId,
      kind: kind,
      rendition: rendition,
      body: body,
    );
    _waiting.add((owner: owner, report: report));
  }

  @override
  Future<WaitingReport?> next(WaitingOwner owner) async =>
      _waiting.where((one) => one.owner == owner).firstOrNull?.report;

  @override
  Future<List<WaitingReport>> all(WaitingOwner owner) async => [
    for (final one in _waiting)
      if (one.owner == owner) one.report,
  ];

  @override
  Future<WaitingReport?> place(WaitingOwner owner, String rendition) async =>
      _waiting
          .where(
            (one) =>
                one.owner == owner &&
                one.report.kind != WaitingKind.session &&
                one.report.rendition == rendition,
          )
          .lastOrNull
          ?.report;

  @override
  Future<void> remove(int id) async =>
      _waiting.removeWhere((one) => one.report.id == id);

  @override
  Future<bool> hasAny(String server) async =>
      _waiting.any((one) => one.owner.server == server);

  @override
  Future<void> clear(String server) async =>
      _waiting.removeWhere((one) => one.owner.server == server);

  @override
  Future<void> close() async {}
}
