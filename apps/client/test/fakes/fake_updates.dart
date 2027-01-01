// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:app_installer/app_installer.dart';
import 'package:bayun/data/updates.dart';

/// `app.json` of a release, newer than the app in [FakeInstaller].
Map<String, Object?> newRelease({
  int versionCode = 2002,
  String oldestServer = '0.1.0',
}) => {
  'version': '0.2.0',
  'oldestServer': oldestServer,
  'changes': {
    'en': ['A reader for comics'],
    'pl': ['Czytnik komiksów'],
  },
  'android': {
    'arm64-v8a': {
      'versionCode': versionCode,
      'url': 'https://github.com/v0.2.0/bayun.apk',
      'size': 19624581,
      'sha256': 'ab12',
    },
  },
};

/// Everything that updates need from the device.
class FakeUpdates {
  final installer = FakeInstaller();
  final store = FakeUpdateStore();

  /// The download waits until a test completes it. Made on the first use, so
  /// that it belongs to the clock of the test.
  late final downloaded = Completer<void>();
  void Function(double) onProgress = (_) {};
  final downloads = <Uri>[];

  Future<String> download(Uri url, void Function(double) onProgress) async {
    downloads.add(url);
    this.onProgress = onProgress;
    await downloaded.future;
    return '/update.apk';
  }
}

class FakeInstaller implements AppInstaller {
  List<String> processors = ['arm64-v8a', 'armeabi-v7a'];

  /// What was given to Android.
  final installs = <(String, int, String)>[];

  InstallProblem? problem;

  /// Android says nothing until this completes.
  Completer<void>? answer;

  @override
  Future<InstalledApp> installed() async =>
      InstalledApp(version: '0.1.0', versionCode: 2001, processors: processors);

  @override
  Future<void> install(
    String path, {
    required int size,
    required String sha256,
  }) async {
    installs.add((path, size, sha256));
    await answer?.future;
    if (problem case final problem?) {
      throw InstallException(problem, '3: ABORTED');
    }
  }

  @override
  Future<void> cancel() async =>
      answer!.completeError(const InstallException(InstallProblem.cancelled));
}

/// Keeps everything in memory.
class FakeUpdateStore implements UpdateStore {
  bool daily = true;
  (DateTime, String)? last;

  @override
  Future<bool> isDaily() async => daily;

  @override
  Future<void> setDaily({required bool isDaily}) async => daily = isDaily;

  @override
  Future<(DateTime, String)?> lastCheck() async => last;

  @override
  Future<void> saveCheck(DateTime at, String latest) async =>
      last = (at, latest);
}
