// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/flavor.dart';
import 'package:bayun/data/updates.dart';
import 'package:bayun/features/settings/updates_controller.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/progress_button.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:bayun/shared/warning_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

final Uri _devApp = Uri.parse('https://github.com/getbayun/bayun-dev');

/// The version of the app and the way to a newer one (ADR-0088).
class UpdatesScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final updates = ref.watch(updatesProvider).value;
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
                        ScreenHeading(l10n.updatesTitle),
                        const SizedBox(height: 16),
                        if (updates != null) ..._content(l10n, updates, ref),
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

  List<Widget> _content(AppLocalizations l10n, Updates updates, WidgetRef ref) {
    final controller = ref.read(updatesProvider.notifier);
    return [
      Text(l10n.installedVersion(updates.app.version)),
      if (updates.release case final release?)
        _NewVersion(release, updates)
      else ...[
        if (updates.isChecked)
          Semantics(liveRegion: true, child: Text(l10n.noUpdate)),
        const SizedBox(height: 16),
        ProgressButton(
          label: l10n.checkForUpdates,
          isBusy: updates.step == UpdateStep.checking,
          onPressed: () => unawaited(controller.check()),
        ),
      ],
      if (updates.problem case final problem?) ...[
        const SizedBox(height: 16),
        _Problem(problem),
      ],
      const SizedBox(height: 16),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(l10n.dailyUpdates),
        subtitle: Text(l10n.dailyUpdatesHint),
        value: updates.isDaily,
        onChanged: (isDaily) =>
            unawaited(controller.setDaily(isDaily: isDaily)),
      ),
      if (!ref.watch(isDevProvider))
        Semantics(
          link: true,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.devApp),
            subtitle: Text(l10n.devAppHint),
            trailing: const Icon(Icons.open_in_new),
            onTap: () => unawaited(
              launchUrl(_devApp, mode: LaunchMode.externalApplication),
            ),
          ),
        ),
    ];
  }
}

class _NewVersion extends ConsumerWidget {
  const new(this.release, this.updates);

  final Release release;
  final Updates updates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(updatesProvider.notifier);
    final step = updates.step;
    final megabytes = NumberFormat.decimalPatternDigits(
      locale: l10n.localeName,
      decimalDigits: 0,
    ).format(release.size / 1000000);
    // Early versions have them only in English. A screen reader has to know it.
    final language = release.changes.containsKey(l10n.localeName)
        ? l10n.localeName
        : 'en';
    final changes = release.changesSince(updates.app.version, language);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Semantics(
          headingLevel: 2,
          child: Text(
            l10n.updateAvailable(release.version),
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        const SizedBox(height: 8),
        for (final change in changes)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ExcludeSemantics(child: Text('•  ')),
                Expanded(
                  child: Text.rich(
                    TextSpan(text: change, locale: Locale(language)),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        if (updates.server == ServerFit.tooOld) ...[
          WarningCard(l10n.updateServerFirst(release.oldestServer)),
          // The person comes back here after updating the server.
          ProgressButton(
            label: l10n.checkForUpdates,
            isBusy: step == UpdateStep.checking,
            onPressed: () => unawaited(controller.check()),
          ),
        ] else ...[
          if (updates.server == ServerFit.unknown)
            WarningCard(l10n.updateServerUnknown(release.oldestServer)),
          Text(l10n.installUpdateHint),
          const SizedBox(height: 16),
          ProgressButton(
            label: l10n.installUpdate(megabytes),
            isBusy: step != UpdateStep.waiting,
            onPressed: () => unawaited(controller.install()),
          ),
          if (step == UpdateStep.downloading) ...[
            const SizedBox(height: 8),
            // Not a live region, which would read every percent.
            Text(l10n.downloadingUpdate((updates.progress * 100).floor())),
          ],
          if (step == UpdateStep.installing) ...[
            const SizedBox(height: 8),
            Semantics(liveRegion: true, child: Text(l10n.installingUpdate)),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () => unawaited(controller.cancelInstall()),
                child: Text(l10n.cancel),
              ),
            ),
          ],
        ],
      ],
    );
  }
}

/// A problem in the colour of errors. A screen reader reads it when it appears.
class _Problem extends StatelessWidget {
  const new(this.problem);

  final Object problem;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = switch (problem) {
      InstallException(:final problem) => switch (problem) {
        InstallProblem.cancelled => l10n.problemUpdateCancelled,
        InstallProblem.blocked => l10n.problemUpdateBlocked,
        InstallProblem.otherKey => l10n.problemUpdateOtherKey,
        InstallProblem.noSpace => l10n.problemUpdateNoSpace,
        InstallProblem.damaged => l10n.problemUpdateDamaged,
        InstallProblem.unknown => l10n.problemUpdateUnknown,
      },
      _ => l10n.problemUpdateNetwork,
    };
    // Only where the text alone doesn't say what happened.
    final details = switch (problem) {
      InstallException(
        problem: InstallProblem.blocked || InstallProblem.unknown,
        :final message?,
      ) =>
        message,
      _ => null,
    };
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            text,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          if (details != null)
            Text.rich(
              TextSpan(text: 'Android: $details', locale: const Locale('en')),
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}
