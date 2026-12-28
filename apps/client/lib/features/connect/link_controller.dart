// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/connection.dart';
import 'package:bayun/data/pairing.dart';
import 'package:bayun/data/server.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

/// One for every opened link, so that a new one doesn't show the error of the
/// last one.
final AsyncNotifierProviderFamily<LinkController, void, PairingLink>
linkControllerProvider = AsyncNotifierProvider.autoDispose.family(
  LinkController.new,
);

/// Connects this device with the code from [link].
class LinkController extends AsyncNotifier<void> {
  new(this.link);

  final PairingLink link;

  @override
  void build() {}

  Future<void> connect() async {
    if (state.isLoading) return;
    state = const AsyncLoading();
    final result = await AsyncValue.guard(() async {
      final connection = await ref.read(serverRepositoryProvider).pair(link);
      // The app opens the next screen by itself, see `routerProvider`.
      if (ref.mounted) {
        await ref.read(connectionProvider.notifier).connect(connection);
      }
    });
    if (ref.mounted) state = result;
  }
}
