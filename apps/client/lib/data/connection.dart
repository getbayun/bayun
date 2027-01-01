// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:bayun/data/cover_files.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The server this device is connected to, and the person who reads.
@immutable
class Connection {
  const new({
    required this.server,
    required this.token,
    required this.deviceId,
    this.isLimitedToProfile = false,
    this.profileId,
    this.profileName,
  });

  /// Throws when [json] isn't a saved connection.
  factory fromJson(Map<String, Object?> json, {required String? token}) =>
      Connection(
        server: Uri.parse(json['server']! as String),
        token: token,
        deviceId: json['device_id']! as String,
        isLimitedToProfile: json['is_limited_to_profile']! as bool,
        profileId: json['profile_id'] as String?,
        profileName: json['profile_name'] as String?,
      );

  final Uri server;

  /// Never shown and never logged (ADR-0012). `null` in a browser, which keeps
  /// it in a cookie that the app can't read (ADR-0083).
  final String? token;

  final String deviceId;

  /// Whether the device can use only one profile (ADR-0012).
  final bool isLimitedToProfile;

  /// `null` until someone chooses who reads.
  final String? profileId;
  final String? profileName;

  /// Everything except the token, which has a safer place.
  Map<String, Object?> toJson() => {
    'server': server.toString(),
    'device_id': deviceId,
    'is_limited_to_profile': isLimitedToProfile,
    'profile_id': profileId,
    'profile_name': profileName,
  };

  Connection withProfile({required String? id, required String? name}) =>
      Connection(
        server: server,
        token: token,
        deviceId: deviceId,
        isLimitedToProfile: isLimitedToProfile,
        profileId: id,
        profileName: name,
      );
}

/// Keeps the connection on the device between starts of the app.
class ConnectionStore {
  const new();

  static const _connection = 'connection';
  static const _token = 'token';
  static const _secrets = FlutterSecureStorage();

  Future<Connection?> read() async {
    final connection = await SharedPreferencesAsync().getString(_connection);
    if (connection == null) return null;
    try {
      final token = kIsWeb ? null : await _secrets.read(key: _token);
      if (token == null && !kIsWeb) return null;
      final json = jsonDecode(connection) as Map<String, Object?>;
      return Connection.fromJson(json, token: token);
      // The system can lose its key, and an older app could save something
      // else. Signing in again fixes both.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return null;
    }
  }

  Future<void> write(Connection connection) async {
    if (connection.token case final token?) {
      await _secrets.write(key: _token, value: token);
    }
    final json = jsonEncode(connection.toJson());
    await SharedPreferencesAsync().setString(_connection, json);
  }

  Future<void> clear() async {
    await SharedPreferencesAsync().remove(_connection);
    if (!kIsWeb) await _secrets.delete(key: _token);
  }
}

final connectionStoreProvider = Provider<ConnectionStore>(
  (ref) => const ConnectionStore(),
);

/// The connection saved by the last start of the app. `main` reads it before
/// the first screen, so no screen has to wait for it.
final savedConnectionProvider = Provider<Connection?>((ref) => null);

/// The current connection. `null` when the app isn't connected.
final connectionProvider = NotifierProvider<ConnectionNotifier, Connection?>(
  ConnectionNotifier.new,
);

class ConnectionNotifier extends Notifier<Connection?> {
  @override
  Connection? build() => ref.watch(savedConnectionProvider);

  Future<void> connect(Connection connection) => _save(connection);

  Future<void> chooseProfile({required String id, required String name}) =>
      _save(state!.withProfile(id: id, name: name));

  /// Opens the choice of a profile again.
  Future<void> leaveProfile() =>
      _save(state!.withProfile(id: null, name: null));

  Future<void> forget() async {
    await ref.read(connectionStoreProvider).clear();
    state = null;
    await ref.read(coverFilesProvider)?.clear();
  }

  Future<void> _save(Connection connection) async {
    await ref.read(connectionStoreProvider).write(connection);
    state = connection;
  }
}
