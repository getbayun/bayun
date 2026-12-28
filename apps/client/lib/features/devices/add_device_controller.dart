// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/account.dart';
import 'package:bayun/data/pairing.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

typedef NewLink = ({PairingLink link, DateTime expiresAt});

final AsyncNotifierProvider<AddDeviceController, NewLink?>
addDeviceControllerProvider = AsyncNotifierProvider.autoDispose(
  AddDeviceController.new,
);

/// Creates a link for another device. `null` before the first one.
class AddDeviceController extends AsyncNotifier<NewLink?> {
  @override
  NewLink? build() => null;

  Future<void> create({
    required String deviceName,
    required String? profileId,
  }) async {
    if (state.isLoading) return;
    state = const AsyncLoading();
    final result = await AsyncValue.guard(
      () => ref
          .read(pairingRepositoryProvider)
          .create(deviceName: deviceName, profileId: profileId),
    );
    if (ref.mounted) state = result;
  }

  /// Back to the form. The old code stops working by itself.
  void startAgain() => state = const AsyncData(null);
}

/// The profiles that a new device can be limited to.
final FutureProvider<List<Profile>> deviceProfilesProvider =
    FutureProvider.autoDispose(
      (ref) => ref.read(accountRepositoryProvider).profiles(),
      // The person decides when to try again.
      retry: (count, error) => null,
    );
