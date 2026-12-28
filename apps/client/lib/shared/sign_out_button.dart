// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/account.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Disconnects this device. When the server can't be told, the person decides.
class SignOutButton extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<SignOutButton> createState() => _SignOutButtonState();
}

class _SignOutButtonState extends ConsumerState<SignOutButton> {
  bool _isBusy = false;
  ServerProblem? _problem;

  Future<void> _signOut() async {
    if (_isBusy) return;
    _isBusy = true;
    try {
      await ref.read(accountRepositoryProvider).signOut();
      // ServerProblem explains errors of every kind.
      // ignore: avoid_catches_without_on_clauses
    } catch (error) {
      if (mounted) setState(() => _problem = ServerProblem.of(error));
    }
    _isBusy = false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_problem case final problem?) ...[
          ServerProblemText(problem),
          const SizedBox(height: 8),
          Text(l10n.signOutFailed),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: ref.read(connectionProvider.notifier).forget,
            child: Text(l10n.signOutAnyway),
          ),
          const SizedBox(height: 8),
        ],
        OutlinedButton(onPressed: _signOut, child: Text(l10n.signOut)),
      ],
    );
  }
}
