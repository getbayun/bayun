// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/api_client.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/server.dart';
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

  /// Disconnects this device on the server, then forgets the connection.
  Future<void> signOut() async {
    final connection = _ref.read(connectionProvider)!;
    try {
      await _ref.read(apiProvider).devices.disconnect(id: connection.deviceId);
    } on ApiException catch (error) {
      // Someone has already disconnected it from another device.
      if (error.status != 401 && error.status != 404) rethrow;
    }
    await _ref.read(connectionProvider.notifier).forget();
  }
}
