// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// Shown before anything secret goes through a network without HTTPS. Empty
/// when there is nothing to warn about.
class NotEncryptedWarning extends StatelessWidget {
  const new(this.server, {super.key});

  final Uri server;

  /// Nothing leaves the device on the way to a server on the same one.
  static const _sameDevice = ['localhost', '127.0.0.1', '::1'];

  @override
  Widget build(BuildContext context) {
    if (server.isScheme('https') || _sameDevice.contains(server.host)) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    return Card.filled(
      margin: const EdgeInsets.only(bottom: 16),
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          AppLocalizations.of(context).notEncrypted,
          style: TextStyle(color: colors.onErrorContainer),
        ),
      ),
    );
  }
}
