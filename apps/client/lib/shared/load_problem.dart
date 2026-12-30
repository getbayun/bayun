// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// What went wrong, with a button to try again. Without the server it also
/// shows the way to the comics on this device.
class LoadProblem extends ConsumerWidget {
  const new(this.error, {required this.onRetry, super.key});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final problem = ServerProblem.of(error);
    final hasDownloads =
        problem == ServerProblem.unreachable &&
        (ref.watch(downloadsProvider).value ?? const []).any(
          (one) => one.state == DownloadState.ready,
        );
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          ServerProblemText(problem),
          if (problem != ServerProblem.notFound)
            FilledButton(onPressed: onRetry, child: Text(l10n.retry)),
          if (hasDownloads)
            OutlinedButton(
              onPressed: () => context.go(Routes.downloads),
              child: Text(l10n.openDownloads),
            ),
        ],
      ),
    );
  }
}
