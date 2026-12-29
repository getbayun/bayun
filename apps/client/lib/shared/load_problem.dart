// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/server.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:material_ui/material_ui.dart';

/// What went wrong, with a button to try again.
class LoadProblem extends StatelessWidget {
  const new(this.error, {required this.onRetry, super.key});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final problem = ServerProblem.of(error);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          ServerProblemText(problem),
          if (problem != ServerProblem.notFound)
            FilledButton(
              onPressed: onRetry,
              child: Text(AppLocalizations.of(context).retry),
            ),
        ],
      ),
    );
  }
}
