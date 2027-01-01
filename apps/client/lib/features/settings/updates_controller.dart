// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/connection.dart';
import 'package:bayun/data/updates.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the connected server works with the new version.
enum ServerFit {
  fits,

  /// The server has to be updated first.
  tooOld,

  /// The server doesn't answer. The person decides, because the new version can
  /// be the one that repairs the connection.
  unknown,
}

enum UpdateStep { waiting, checking, downloading, installing }

@immutable
class Updates {
  const new({
    required this.app,
    required this.isDaily,
    this.release,
    this.server = ServerFit.fits,
    this.step = UpdateStep.waiting,
    this.progress = 0,
    this.isChecked = false,
    this.problem,
  });

  final InstalledApp app;

  /// Whether the app checks once a day.
  final bool isDaily;

  /// The new version, if there is one.
  final Release? release;
  final ServerFit server;
  final UpdateStep step;

  /// Of the download, from 0 to 1.
  final double progress;

  /// Whether the person has just checked, so the screen says when there is
  /// nothing new.
  final bool isChecked;

  /// An [InstallException], or anything else when the network is the problem.
  final Object? problem;
}

/// `null` where the app doesn't update itself.
final updatesProvider = AsyncNotifierProvider<UpdatesController, Updates?>(
  UpdatesController.new,
);

class UpdatesController extends AsyncNotifier<Updates?> {
  UpdateRepository get _repository => ref.read(updateRepositoryProvider);

  @override
  Future<Updates?> build() async {
    if (ref.watch(appInstallerProvider) == null) return null;
    // Another server can have another version.
    ref.watch(connectionProvider.select((connection) => connection?.server));
    final app = await _repository.installed();
    final release = await _repository.known(app);
    return Updates(
      app: app,
      isDaily: await _repository.isDaily(),
      release: release,
      server: await _fit(release),
    );
  }

  /// The check when the app starts. Nobody waits for it, so it is silent.
  Future<void> checkDaily() async {
    final updates = await future;
    if (updates == null || !await _repository.isTime()) return;
    try {
      final release = await _repository.check(updates.app);
      final server = await _fit(release);
      if (_isBusy) return;
      _set(release: release, server: server);
      // The next start tries again.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {}
  }

  Future<void> check() async {
    if (_isBusy) return;
    final before = state.requireValue!;
    _set(
      release: before.release,
      server: before.server,
      step: UpdateStep.checking,
    );
    try {
      final release = await _repository.check(before.app);
      _set(release: release, server: await _fit(release), isChecked: true);
      // Whatever it is, the check didn't work.
      // ignore: avoid_catches_without_on_clauses
    } catch (error) {
      _set(release: before.release, server: before.server, problem: error);
    }
  }

  Future<void> install() async {
    if (_isBusy) return;
    final Updates(:release!, :server) = state.requireValue!;
    void show(UpdateStep step, [double progress = 0]) =>
        _set(release: release, server: server, step: step, progress: progress);
    show(UpdateStep.downloading);
    try {
      await _repository.install(
        release,
        // The package reports special states with numbers below zero.
        onProgress: (progress) =>
            show(UpdateStep.downloading, progress.clamp(0, 1)),
        onDownloaded: () => show(UpdateStep.installing),
      );
      show(UpdateStep.waiting);
      // Whatever it is, the new version isn't there.
      // ignore: avoid_catches_without_on_clauses
    } catch (error) {
      _set(release: release, server: server, problem: error);
    }
  }

  /// A way out when Android doesn't answer.
  Future<void> cancelInstall() async {
    if (state.value?.step != UpdateStep.installing) return;
    await _repository.cancelInstall();
  }

  Future<void> setDaily({required bool isDaily}) async {
    await _repository.setDaily(isDaily: isDaily);
    final now = state.requireValue!;
    state = AsyncData(
      Updates(
        app: now.app,
        isDaily: isDaily,
        release: now.release,
        server: now.server,
        step: now.step,
        progress: now.progress,
        isChecked: now.isChecked,
        problem: now.problem,
      ),
    );
  }

  bool get _isBusy => state.value?.step != UpdateStep.waiting;

  void _set({
    required Release? release,
    required ServerFit server,
    UpdateStep step = UpdateStep.waiting,
    double progress = 0,
    bool isChecked = false,
    Object? problem,
  }) {
    final now = state.requireValue!;
    state = AsyncData(
      Updates(
        app: now.app,
        isDaily: now.isDaily,
        release: release,
        server: server,
        step: step,
        progress: progress,
        isChecked: isChecked,
        problem: problem,
      ),
    );
  }

  Future<ServerFit> _fit(Release? release) async {
    if (release == null) return ServerFit.fits;
    try {
      final version = await _repository.serverVersion();
      if (version == null || release.fits(version)) return ServerFit.fits;
      return ServerFit.tooOld;
      // Without an answer, or with one that isn't a version.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return ServerFit.unknown;
    }
  }
}
