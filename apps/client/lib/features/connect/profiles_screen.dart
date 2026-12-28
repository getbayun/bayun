// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/server.dart';
import 'package:bayun/features/connect/profiles_controller.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/narrow_screen.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:bayun/shared/sign_out_button.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Asks who reads on this device.
class ProfilesScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(profilesControllerProvider.notifier);
    return NarrowScreen(
      title: l10n.chooseProfileTitle,
      children: [
        ...switch (ref.watch(profilesControllerProvider)) {
          AsyncData(:final value) => [
            for (final profile in value)
              Card.filled(
                margin: const EdgeInsets.only(bottom: 8),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: const Icon(Icons.person),
                  title: Text(profile.name),
                  onTap: () => controller.choose(profile),
                ),
              ),
          ],
          AsyncError(:final error, isLoading: false) => [
            ServerProblemText(ServerProblem.of(error)),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => ref.invalidate(profilesControllerProvider),
              child: Text(l10n.retry),
            ),
          ],
          _ => [Center(child: LoadingIndicator(semanticsLabel: l10n.loading))],
        },
        const SizedBox(height: 16),
        const SignOutButton(),
      ],
    );
  }
}
