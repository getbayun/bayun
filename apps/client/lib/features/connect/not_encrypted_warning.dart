// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/server.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/warning_card.dart';
import 'package:material_ui/material_ui.dart';

/// Shown before anything secret goes through a network without HTTPS. Empty
/// when there is nothing to warn about.
class NotEncryptedWarning extends StatelessWidget {
  const new(this.server, {super.key});

  final Uri server;

  @override
  Widget build(BuildContext context) =>
      // Nothing leaves the device on the way to a server on the same one.
      server.isScheme('https') || isOnThisDevice(server)
      ? const SizedBox.shrink()
      : WarningCard(AppLocalizations.of(context).notEncrypted);
}
