// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/connection.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/sign_out_button.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class SettingsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final connection = ref.watch(connectionProvider);
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          ScreenHeading(l10n.settingsTitle),
          const SizedBox(height: 16),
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
