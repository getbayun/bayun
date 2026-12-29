// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/page_settings.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/load_problem.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:design/design.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The names of the ways to read a comic, in the order of the buttons.
Map<ReadingMode, String> readingModes(AppLocalizations l10n) => {
  ReadingMode.leftToRight: l10n.leftToRight,
  ReadingMode.rightToLeft: l10n.rightToLeft,
  ReadingMode.verticalStrip: l10n.verticalStrip,
};

/// Chooses how to read the comics of a library or a series.
class OwnModeButtons extends ConsumerWidget {
  const new(
    this.owner, {
    required this.label,
    required this.noChoice,
    super.key,
  });

  final SettingsOwner owner;

  /// What someone chooses, for a screen reader.
  final String label;

  /// The name of the button that removes the choice.
  final String noChoice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = ownSettingsProvider(owner);
    final own = ref.watch(provider);
    if (own.error case final error? when !own.isLoading) {
      return LoadProblem(error, onRetry: () => ref.invalidate(provider));
    }
    final settings = own.value;
    if (settings == null) return const SizedBox(height: 48);
    final modes = readingModes(AppLocalizations.of(context));
    // `null` can't be a value of the buttons, so they have numbers.
    final values = [null, ...modes.keys];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConnectedButtons(
          label: label,
          values: {
            for (final (index, mode) in values.indexed)
              index: modes[mode] ?? noChoice,
          },
          selected: values.indexOf(settings.chosen.mode),
          onChanged: (index) =>
              ref.read(provider.notifier).chooseMode(values[index]),
        ),
        if (settings.problem case final problem?) ServerProblemText(problem),
      ],
    );
  }
}
