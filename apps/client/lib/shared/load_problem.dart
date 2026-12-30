// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/data/server_back.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// What went wrong, with a button to try again. When the server answers again,
/// it tries on its own. Without the server
/// [onDownloads] leads to the comics on this device, when there are any.
class LoadProblem extends ConsumerWidget {
  const new(this.error, {required this.onRetry, this.onDownloads, super.key});

  final Object error;
  final VoidCallback onRetry;
  final VoidCallback? onDownloads;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final problem = ServerProblem.of(error);
    if (problem == ServerProblem.unreachable) {
      ref.listen(serverBackProvider, (_, _) => onRetry());
    }
    final hasDownloads =
        onDownloads != null &&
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
              onPressed: onDownloads,
              child: Text(l10n.openDownloads),
            ),
        ],
      ),
    );
  }
}
