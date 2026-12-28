// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/server.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// What to tell a person about [problem].
String serverProblemText(AppLocalizations l10n, ServerProblem problem) =>
    switch (problem) {
      ServerProblem.wrongAddress => l10n.problemWrongAddress,
      ServerProblem.unreachable => l10n.problemUnreachable,
      ServerProblem.notBayun => l10n.problemNotBayun,
      ServerProblem.wrongPassword => l10n.problemWrongPassword,
      ServerProblem.wrongCode => l10n.problemWrongCode,
      ServerProblem.tooManyAttempts => l10n.problemTooManyAttempts,
      ServerProblem.signedOut => l10n.problemSignedOut,
      ServerProblem.notFound => l10n.problemNotFound,
      ServerProblem.unknown => l10n.problemUnknown,
    };

/// A problem in the colour of errors. A screen reader reads it when it appears.
class ServerProblemText extends StatelessWidget {
  const new(this.problem, {super.key});

  final ServerProblem problem;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      serverProblemText(AppLocalizations.of(context), problem),
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}
