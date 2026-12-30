// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/download_settings.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/choice.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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
      for (final value in choices) value: value == 0 ? l10n.no : '$value',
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
