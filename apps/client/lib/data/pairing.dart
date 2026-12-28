// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/api_client.dart';
import 'package:bayun/data/server.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A link that connects one device (ADR-0012), such as
/// `https://bayun.example.org/connect#K7QP-2M9X`.
@immutable
class PairingLink {
  const new({required this.server, required this.code});

  final Uri server;

  /// Works once and for a few minutes. Never logged.
  final String code;

  static const _path = '/connect';

  /// Reads an ordinary link, or one that a browser passed to the app. `null`
  /// when [text] is anything else, such as the address of a server.
  static PairingLink? parse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null) return null;
    if (uri.isScheme('bayun')) {
      final link = uri.queryParameters['link'] ?? '';
      return link.startsWith('http') ? parse(link) : null;
    }
    if (!uri.path.endsWith(_path) || uri.fragment.isEmpty) return null;
    final path = uri.path.substring(0, uri.path.length - _path.length);
    final server = ServerRepository.addresses(
      '${uri.scheme}://${uri.authority}$path',
    );
    if (server.isEmpty) return null;
    return PairingLink(server: server.first, code: uri.fragment);
  }

  /// The ordinary link, for the QR code and for people.
  Uri get address => Uri.parse('$server$_path#$code');

  /// The same link for the Bayun app on this device (ADR-0085).
  Uri get appAddress => Uri(
    scheme: 'bayun',
    host: 'connect',
    queryParameters: {'link': '$address'},
  );
}

final pairingRepositoryProvider = Provider<PairingRepository>(
  PairingRepository.new,
);

/// Creates links for other devices.
class PairingRepository {
  const new(this._ref);

  final Ref _ref;

  /// Without [profileId] the new device can use every profile of the account.
  Future<({PairingLink link, DateTime expiresAt})> create({
    required String deviceName,
    required String? profileId,
  }) async {
    final api = _ref.read(apiProvider);
    final code = await api.devices.createPairingCode(
      body: NewPairingCode(
        deviceName: deviceName,
        profileId: (value: profileId),
      ),
    );
    return (
      link: PairingLink(server: api.baseUrl, code: code.code),
      expiresAt: code.expiresAt,
    );
  }
}
