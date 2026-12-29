// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/page_settings.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/load_problem.dart';
import 'package:bayun/shared/own_mode_buttons.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// How to read the comics of each library (ADR-0044).
class ComicsSettingsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final textTheme = Theme.of(context).textTheme;
    final profile = ref.watch(
      connectionProvider.select((connection) => connection?.profileName),
    );
    final libraries = ref.watch(librariesProvider);
    return Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const TopRow.back(),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ScreenHeading(l10n.comicsSettingsTitle),
                        const SizedBox(height: 8),
                        Text(l10n.comicsSettingsHint),
                        const SizedBox(height: 16),
                        ...switch (libraries) {
                          AsyncData(:final value) => [
                            for (final library in value) _LibraryCard(library),
                          ],
                          AsyncError(:final error, isLoading: false) => [
                            LoadProblem(
                              error,
                              onRetry: () => ref.invalidate(librariesProvider),
                            ),
                          ],
                          _ => [
                            Center(
                              child: LoadingIndicator(
                                semanticsLabel: l10n.loading,
                              ),
                            ),
                          ],
                        },
                        const SizedBox(height: 8),
                        Text(
                          profile == null
                              ? l10n.onAllDevices
                              : l10n.inProfileOnAllDevices(profile),
                          style: textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LibraryCard extends StatelessWidget {
  const new(this.library);

  final Library library;

  @override
  Widget build(BuildContext context) => Card.filled(
    margin: const EdgeInsets.only(bottom: 4),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          Semantics(
            headingLevel: 2,
            child: Text(
              library.name,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          OwnModeButtons(
            (place: SettingsPlace.library, id: library.id),
            label: AppLocalizations.of(context).readingMode,
            noChoice: AppLocalizations.of(context).automatic,
          ),
        ],
      ),
    ),
  );
}
