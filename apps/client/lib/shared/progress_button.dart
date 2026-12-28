// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// The main button of a screen, which shows that the app waits for the server.
///
/// It stays enabled, so that it keeps the focus of the keyboard. [onPressed]
/// has to ignore a second press.
class ProgressButton extends StatelessWidget {
  const new({
    required this.label,
    required this.isBusy,
    required this.onPressed,
    super.key,
  });

  final String label;
  final bool isBusy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: onPressed,
    child: isBusy
        ? SizedBox.square(
            dimension: 24,
            child: LoadingIndicator(
              color: Theme.of(context).colorScheme.onPrimary,
              semanticsLabel: AppLocalizations.of(context).loading,
            ),
          )
        : Text(label),
  );
}
