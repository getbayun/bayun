// SPDX-License-Identifier: MPL-2.0

/// Installs a new version of the app on Android (ADR-0088).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The version of the app that runs now.
@immutable
class InstalledApp {
  /// Says what Android knows about the app.
  const new({
    required this.version,
    required this.versionCode,
    required this.processors,
  });

  /// The version for people, such as `0.1.0`.
  final String version;

  /// Android installs only a larger one.
  final int versionCode;

  /// The types of processor that the device supports, the best first.
  final List<String> processors;
}

/// Why Android didn't install the new version.
enum InstallProblem {
  /// The person said no.
  cancelled,

  /// Android or its protection doesn't allow it, for example because the app
  /// isn't registered with Google.
  blocked,

  /// The installed app has another key, such as one built on a computer.
  otherKey,

  /// The device is full.
  noSpace,

  /// The file isn't the one from the release.
  damaged,

  /// Android gave another reason, or none.
  unknown,
}

/// The new version isn't installed.
class InstallException implements Exception {
  /// The reason, with the words of Android if there are any.
  const new(this.problem, [this.message]);

  /// The reason.
  final InstallProblem problem;

  /// What Android says about it, in English and not for people.
  final String? message;

  @override
  String toString() => 'InstallException: ${problem.name}, $message';
}

/// Talks to the installer of Android.
class AppInstaller {
  /// Works only on Android.
  const new();

  static const _channel = MethodChannel('com.getbayun/installer');

  /// Reads the version of the app that runs now.
  Future<InstalledApp> installed() async {
    final app = (await _channel.invokeMapMethod<String, Object?>('installed'))!;
    return InstalledApp(
      version: app['version']! as String,
      versionCode: app['versionCode']! as int,
      processors: (app['processors']! as List).cast(),
    );
  }

  /// Installs the APK at [path] and deletes the file. Android can ask the
  /// person first. It closes the app when it installs the new version, so an
  /// answer comes only with a problem, as an [InstallException].
  Future<void> install(
    String path, {
    required int size,
    required String sha256,
  }) async {
    try {
      await _channel.invokeMethod<void>('install', {
        'path': path,
        'size': size,
        'sha256': sha256,
      });
    } on PlatformException catch (error) {
      final problem = InstallProblem.values.asNameMap()[error.code];
      throw InstallException(problem ?? InstallProblem.unknown, error.message);
    }
  }

  /// Gives up when Android doesn't answer. [install] then ends with
  /// [InstallProblem.cancelled].
  Future<void> cancel() => _channel.invokeMethod<void>('cancel');
}
