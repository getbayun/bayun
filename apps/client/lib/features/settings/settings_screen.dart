// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/connection.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/features/settings/updates_controller.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/new_web_version.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/sign_out_button.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class SettingsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final connection = ref.watch(connectionProvider);
    final updates = ref.watch(updatesProvider).value;
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        children: [
          TopRow(child: ScreenHeading(l10n.settingsTitle)),
          const NewWebVersion(),
          if (connection != null) ...[
            Text('${l10n.connectedServer}: ${connection.server}'),
            if (connection.profileName case final name?)
              Text('${l10n.currentProfile}: $name'),
            const SizedBox(height: 16),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              // A device with one profile can't connect others (ADR-0012).
              if (connection != null && !connection.isLimitedToProfile) ...[
                OutlinedButton(
                  onPressed: () => context.go(Routes.addDevice),
                  child: Text(l10n.addDeviceTitle),
                ),
                OutlinedButton(
                  onPressed: ref.read(connectionProvider.notifier).leaveProfile,
                  child: Text(l10n.changeProfile),
                ),
              ],
              if (connection != null)
                OutlinedButton(
                  onPressed: () => context.go(Routes.comicsSettings),
                  child: Text(l10n.comicsSettingsTitle),
                ),
              if (ref.watch(downloadRepositoryProvider) != null)
                OutlinedButton(
                  onPressed: () => context.go(Routes.downloadSettings),
                  child: Text(l10n.downloadSettingsTitle),
                ),
              if (updates != null)
                OutlinedButton(
                  onPressed: () => context.go(Routes.updates),
                  child: switch (updates.release) {
                    null => Text(l10n.updatesTitle),
                    // The mark of a new version: a dot and words, because a
                    // colour alone isn't enough.
                    final release => Badge(
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: Text(l10n.updateAvailable(release.version)),
                      ),
                    ),
                  },
                ),
              OutlinedButton(
                onPressed: () => context.go(Routes.licenses),
                child: Text(l10n.licenses),
              ),
            ],
          ),
          const SizedBox(height: 24),
          const SignOutButton(),
        ],
      ),
    );
  }
}
