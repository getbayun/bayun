// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/api_client.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/progress.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/data/waiting_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final accountRepositoryProvider = Provider<AccountRepository>(
  AccountRepository.new,
);

/// The account behind the connection.
class AccountRepository {
  const new(this._ref);

  final Ref _ref;

  /// All profiles of the account, the oldest first.
  Future<List<Profile>> profiles() async {
    final account = _ref.read(apiProvider).account;
    final profiles = <Profile>[];
    String? cursor;
    do {
      final page = await account.profiles(limit: 200, cursor: cursor);
      profiles.addAll(page.items);
      cursor = page.nextCursor;
    } while (cursor != null);
    return profiles;
  }

  /// Makes the cookie of a browser last longer (ADR-0083). Nothing depends on
  /// it, and a browser limited to one profile isn't allowed to ask.
  Future<void> renewCookie() async {
    try {
      await _ref.read(apiProvider).account.account();
      // It will work the next time.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {}
  }

  /// Sends what waits, disconnects this device on the server and forgets the
  /// connection. Throws [UnsentReading] when some of the reading would be lost,
  /// unless [losesUnsent], and [CopiesOnDevice] when downloads would be
  /// deleted, unless [deletesCopies].
  Future<void> signOut({
    bool losesUnsent = false,
    bool deletesCopies = false,
  }) async {
    final connection = _ref.read(connectionProvider)!;
    final downloads = _ref.read(downloadRepositoryProvider);
    if (!deletesCopies &&
        downloads != null &&
        await downloads.hasAny(connection.server.toString())) {
      throw const CopiesOnDevice();
    }
    if (!losesUnsent) {
      final progress = _ref.read(progressRepositoryProvider);
      await progress.send();
      // The server didn't know the device any more. What waits stays, until
      // someone signs in again.
      if (_ref.read(connectionProvider) == null) return;
      final server = connection.server.toString();
      if (await _ref.read(waitingStoreProvider).hasAny(server)) {
        throw UnsentReading(progress.problem);
      }
    }
    try {
      await _ref.read(apiProvider).devices.disconnect(id: connection.deviceId);
    } on ApiException catch (error) {
      // Someone has already disconnected it from another device.
      if (error.status != 401 && error.status != 404) rethrow;
    }
    await forget(connection);
  }

  /// Forgets [connection] and everything of its server on this device.
  Future<void> forget(Connection connection) async {
    final server = connection.server.toString();
    try {
      await _ref.read(waitingStoreProvider).clear(server);
      await _ref.read(downloadRepositoryProvider)?.clear(server);
    } finally {
      await _ref.read(connectionProvider.notifier).forget();
    }
  }
}

/// Signing out would delete comics from this device.
class CopiesOnDevice implements Exception {
  const new();
}

/// Some of the reading isn't on the server yet.
class UnsentReading implements Exception {
  const new(this.problem);

  /// Why it couldn't be sent. `null` when it belongs to another profile.
  final Object? problem;
}
