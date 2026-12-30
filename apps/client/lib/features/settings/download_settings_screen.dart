// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/download_settings.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/new_chapters.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/choice.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// What this device downloads by itself and how (ADR-0097).
class DownloadSettingsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = ref.watch(downloadSettingsProvider).value;
    void change(DownloadSettings settings) =>
        unawaited(ref.read(downloadSettingsProvider.notifier).change(settings));
    Map<int, String> names(List<int> choices) => {
      for (final value in choices)
        value: switch (value) {
          0 => l10n.no,
          DownloadSettings.all => l10n.allNew,
          _ => '$value',
        },
    };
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
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                    children: [
                      ScreenHeading(l10n.downloadSettingsTitle),
                      const SizedBox(height: 8),
                      Text(l10n.onlyThisDevice),
                      if (now != null) ...[
                        const SizedBox(height: 8),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(l10n.wifiOnly),
                          subtitle: Text(l10n.wifiOnlyHint),
                          value: now.isWifiOnly,
                          onChanged: (value) =>
                              change(now.copyWith(isWifiOnly: value)),
                        ),
                        Choice(
                          label: l10n.pagesAtOnce,
                          values: names(DownloadSettings.atOnceChoices),
                          selected: now.atOnce,
                          onChanged: (value) =>
                              change(now.copyWith(atOnce: value)),
                        ),
                        const SizedBox(height: 8),
                        Choice(
                          label: l10n.newChapters,
                          values: names(DownloadSettings.newChaptersChoices),
                          selected: now.newChapters,
                          hint: l10n.newChaptersHint,
                          onChanged: (value) =>
                              change(now.copyWith(newChapters: value)),
                        ),
                        if (now.newChapters != 0) const _LastLook(),
                        Choice(
                          label: l10n.downloadWhileReading,
                          values: names(DownloadSettings.whileReadingChoices),
                          selected: now.whileReading,
                          hint: l10n.downloadWhileReadingHint,
                          onChanged: (value) =>
                              change(now.copyWith(whileReading: value)),
                        ),
                        const SizedBox(height: 8),
                        Choice(
                          label: l10n.deleteAfterReading,
                          values: names(DownloadSettings.deleteAfterChoices),
                          selected: now.deleteAfter,
                          hint: l10n.deleteAfterReadingHint,
                          onChanged: (value) =>
                              change(now.copyWith(deleteAfter: value)),
                        ),
                      ],
                    ],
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

/// When the app last looked for new chapters, with help when that stops.
class _LastLook extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_LastLook> createState() => _LastLookState();
}

class _LastLookState extends ConsumerState<_LastLook> {
  bool _wantsHelp = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final look = ref.watch(lastLookProvider).value;
    final downloads = ref.watch(downloadRepositoryProvider)!;
    final date = DateFormat.yMMMd(l10n.localeName).add_Hm();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(switch (look?.at) {
          final at? => l10n.lastLook(date.format(at.toLocal())),
          null => l10n.noLookYet,
        }),
        if (_wantsHelp || (look?.isStopped ?? false)) ...[
          const SizedBox(height: 8),
          Semantics(liveRegion: true, child: Text(l10n.nothingComesHelp)),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: downloads.openSystemSettings,
            child: Text(l10n.openSystemSettings),
          ),
          Semantics(
            link: true,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.helpForDevice),
              subtitle: Text(l10n.helpForDeviceHint),
              trailing: const Icon(Icons.open_in_new),
              onTap: () => unawaited(
                launchUrl(
                  Uri.https('dontkillmyapp.com', downloads.maker ?? 'general'),
                  mode: LaunchMode.externalApplication,
                ),
              ),
            ),
          ),
        ] else
          TextButton(
            onPressed: () => setState(() => _wantsHelp = true),
            child: Text(l10n.nothingComes),
          ),
      ],
    );
  }
}
