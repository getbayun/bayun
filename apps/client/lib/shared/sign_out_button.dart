// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/account.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Disconnects this device. When the server can't be told, or some of the
/// reading would be lost, the person decides.
class SignOutButton extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<SignOutButton> createState() => _SignOutButtonState();
}

class _SignOutButtonState extends ConsumerState<SignOutButton> {
  bool _isBusy = false;
  bool _losesReading = false;
  bool _hasCopies = false;
  ServerProblem? _problem;

  Future<void> _signOut({bool anyway = false}) async {
    if (_isBusy) return;
    _isBusy = true;
    final account = ref.read(accountRepositoryProvider);
    final connection = ref.read(connectionProvider)!;
    var losesReading = false;
    var hasCopies = false;
    Object? problem;
    try {
      // The server already couldn't be told, so it isn't asked again.
      await (anyway && _problem != null
          ? account.forget(connection)
          : account.signOut(
              losesUnsent: anyway && _losesReading,
              deletesCopies: anyway,
            ));
    } on CopiesOnDevice {
      hasCopies = true;
    } on UnsentReading catch (error) {
      losesReading = true;
      problem = error.problem;
      // ServerProblem explains errors of every kind.
      // ignore: avoid_catches_without_on_clauses
    } catch (error) {
      problem = error;
    }
    _isBusy = false;
    if (!mounted) return;
    setState(() {
      _losesReading = losesReading;
      _hasCopies = hasCopies;
      _problem = problem == null ? null : ServerProblem.of(problem);
    });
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
        ],
        if (_losesReading) ...[
          Text(l10n.signOutLosesReading),
          const SizedBox(height: 8),
        ],
        if (_hasCopies) ...[
          Semantics(liveRegion: true, child: Text(l10n.signOutDeletesCopies)),
          const SizedBox(height: 8),
        ],
        if (_losesReading || _hasCopies || _problem != null) ...[
          FilledButton(
            onPressed: () => _signOut(anyway: true),
            child: Text(l10n.signOutAnyway),
          ),
          const SizedBox(height: 8),
        ],
        OutlinedButton(onPressed: _signOut, child: Text(l10n.signOut)),
      ],
    );
  }
}
