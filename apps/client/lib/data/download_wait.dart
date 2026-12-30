// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/download_settings.dart';
import 'package:bayun/data/downloads.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The network that this device uses now.
enum DeviceNetwork { none, wifi, other }

/// What downloads wait for. They go on by themselves.
enum DownloadWait {
  network,

  /// Neither Wi-Fi nor another network is there.
  wifi,

  /// There is another network, but the settings don't allow it.
  wifiOnly,
}

/// `null` when nothing is being downloaded or nothing stops it.
final NotifierProvider<DownloadWaitNotifier, DownloadWait?>
downloadWaitProvider = NotifierProvider.autoDispose(DownloadWaitNotifier.new);

class DownloadWaitNotifier extends Notifier<DownloadWait?> {
  @override
  DownloadWait? build() {
    final downloads = ref.watch(downloadRepositoryProvider);
    final isMoving = ref.watch(
      downloadsProvider.select(
        (all) => all.value?.any((one) => one.isMoving) ?? false,
      ),
    );
    final isWifiOnly = ref.watch(
      downloadSettingsProvider.select((all) => all.value?.isWifiOnly ?? true),
    );
    if (downloads == null || !isMoving) return null;
    DownloadWait? now() => switch (downloads.network()) {
      DeviceNetwork.wifi => null,
      DeviceNetwork.other => isWifiOnly ? DownloadWait.wifiOnly : null,
      DeviceNetwork.none =>
        isWifiOnly ? DownloadWait.wifi : DownloadWait.network,
    };
    final timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => state = now(),
    );
    ref.onDispose(timer.cancel);
    return now();
  }
}
