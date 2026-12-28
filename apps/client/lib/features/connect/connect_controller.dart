// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/connection.dart';
import 'package:bayun/data/server.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

@immutable
class ConnectState {
  const new({this.server, this.isBusy = false, this.problem});

  /// The server that was found, or the one that the web app came from. `null`
  /// while the person types its address.
  final Uri? server;

  /// Whether the app waits for the server.
  final bool isBusy;

  final ServerProblem? problem;
}

final NotifierProvider<ConnectController, ConnectState>
connectControllerProvider = NotifierProvider.autoDispose(ConnectController.new);

/// Finds a server, then signs in to it.
class ConnectController extends Notifier<ConnectState> {
  @override
  ConnectState build() => ConnectState(server: ref.watch(ownServerProvider));

  Future<void> findServer(String address) => _ask(() async {
    final server = await ref.read(serverRepositoryProvider).find(address);
    if (ref.mounted) state = ConnectState(server: server);
  });

  void changeServer() => state = const ConnectState();

  Future<void> signIn({
    required String login,
    required String password,
    required String deviceName,
  }) => _ask(() async {
    final connection = await ref
        .read(serverRepositoryProvider)
        .signIn(
          state.server!,
          login: login,
          password: password,
          deviceName: deviceName,
        );
    // The app opens the next screen by itself, see `routerProvider`.
    if (ref.mounted) {
      await ref.read(connectionProvider.notifier).connect(connection);
    }
  });

  Future<void> _ask(Future<void> Function() question) async {
    if (state.isBusy) return;
    final server = state.server;
    state = ConnectState(server: server, isBusy: true);
    try {
      await question();
      // ServerProblem explains errors of every kind.
      // ignore: avoid_catches_without_on_clauses
    } catch (error) {
      if (!ref.mounted) return;
      state = ConnectState(server: server, problem: ServerProblem.of(error));
    }
  }
}
