// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/connection.dart';
import 'package:bayun/data/pairing.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/features/connect/link_controller.dart';
import 'package:bayun/features/connect/not_encrypted_warning.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/narrow_screen.dart';
import 'package:bayun/shared/progress_button.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Shows where a link leads, and connects only after a tap, because the code
/// works once and the link can come from a stranger (ADR-0085).
class LinkScreen extends ConsumerWidget {
  const new(this.link, {super.key});

  final PairingLink link;

  /// Only Android has the app. Chrome on an Android tablet says that it runs on
  /// Linux, because it asks for the pages for computers.
  static bool get _canHaveApp => [
    TargetPlatform.android,
    TargetPlatform.linux,
  ].contains(defaultTargetPlatform);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final isBrowser = ref.watch(ownServerProvider) != null;
    final connection = ref.watch(connectionProvider);
    final progress = ref.watch(linkControllerProvider(link));
    return NarrowScreen(
      title: l10n.linkTitle,
      children: [
        Text(l10n.linkServer),
        Text(
          link.server.toString(),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 16),
        NotEncryptedWarning(link.server),
        if (isBrowser && _canHaveApp) ...[
          FilledButton(
            onPressed: () => unawaited(
              launchUrl(link.appAddress, webOnlyWindowName: '_self'),
            ),
            child: Text(l10n.linkOpenApp),
          ),
          const SizedBox(height: 16),
        ],
        if (connection == null) ...[
          if (progress case AsyncError(:final error)) ...[
            ServerProblemText(ServerProblem.of(error)),
            const SizedBox(height: 16),
          ],
          ProgressButton(
            isBusy: progress.isLoading,
            onPressed: () =>
                ref.read(linkControllerProvider(link).notifier).connect(),
            label: isBrowser ? l10n.linkConnectBrowser : l10n.linkConnect,
          ),
        ] else
          Text(l10n.linkAlreadyConnected('${connection.server}')),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => context.go(Routes.library),
          child: Text(connection == null ? l10n.cancel : l10n.linkToLibrary),
        ),
      ],
    );
  }
}
