// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/account.dart';
import 'package:bayun/data/connection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final AsyncNotifierProvider<ProfilesController, List<Profile>>
profilesControllerProvider = AsyncNotifierProvider.autoDispose(
  ProfilesController.new,
  // The person decides when to try again.
  retry: (count, error) => null,
);

/// The profiles to choose from.
class ProfilesController extends AsyncNotifier<List<Profile>> {
  @override
  Future<List<Profile>> build() async {
    final profiles = await ref.read(accountRepositoryProvider).profiles();
    // With one profile there is nothing to ask about (ADR-0032).
    if (profiles case [final only] when ref.mounted) await choose(only);
    return profiles;
  }

  /// The app opens the next screen by itself, see `routerProvider`.
  Future<void> choose(Profile profile) => ref
      .read(connectionProvider.notifier)
      .chooseProfile(id: profile.id, name: profile.name);
}
