// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:app_installer/app_installer.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/flavor.dart';
import 'package:bayun/data/server.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

export 'package:app_installer/app_installer.dart'
    show InstallException, InstallProblem, InstalledApp;

/// A new version of the app, from `app.json` of a release (ADR-0088).
@immutable
class Release {
  const new({
    required this.version,
    required this.oldestServer,
    required this.changes,
    required this.versionCode,
    required this.url,
    required this.size,
    required this.sha256,
  });

  /// Throws when [json] doesn't describe a release. `null` when the release has
  /// nothing for these types of [processors].
  static Release? fromJson(Map<String, Object?> json, List<String> processors) {
    final packages = json['android']! as Map<String, Object?>;
    final processor = processors.where(packages.containsKey).firstOrNull;
    if (processor == null) return null;
    final package = packages[processor]! as Map<String, Object?>;
    return Release(
      version: json['version']! as String,
      oldestServer: json['oldestServer']! as String,
      changes: {
        for (final MapEntry(:key, :value)
            in (json['changes']! as Map<String, Object?>).entries)
          key: (value! as List).cast<String>(),
      },
      versionCode: package['versionCode']! as int,
      url: Uri.parse(package['url']! as String),
      size: package['size']! as int,
      sha256: package['sha256']! as String,
    );
  }

  final String version;

  /// The oldest version of the server that the new app works with.
  final String oldestServer;

  /// What is new, by the code of a language.
  final Map<String, List<String>> changes;

  final int versionCode;
  final Uri url;

  /// In bytes.
  final int size;
  final String sha256;

  /// What is new for someone who has [installed]. Every title of an early
  /// version is one change, the newest first, and the last number of the
  /// version counts them (ADR-0094).
  List<String> changesSince(String installed, String language) {
    final all = changes[language] ?? const [];
    final [base, ...count] = version.split('-dev.');
    final [oldBase, ...oldCount] = installed.split('-dev.');
    if (count.isEmpty || oldCount.isEmpty || base != oldBase) return all;
    final news = int.parse(count.first) - int.parse(oldCount.first);
    return all.take(news).toList();
  }

  /// Whether a server with the version [server] is new enough.
  bool fits(String server) => compareVersions(server, oldestServer) >= 0;
}

/// Compares versions such as `0.9.1` and `0.10.0` by their numbers.
int compareVersions(String a, String b) {
  List<int> numbers(String version) => [
    for (final part in version.split(RegExp('[+-]')).first.split('.'))
      int.parse(part),
  ];
  final (first, second) = (numbers(a), numbers(b));
  for (var i = 0; i < 3; i++) {
    final difference = first[i].compareTo(second[i]);
    if (difference != 0) return difference;
  }
  return 0;
}

/// What the device remembers about updates.
class UpdateStore {
  const new();

  static const _isDaily = 'updates_daily';
  static const _checkedAt = 'updates_checked_at';
  static const _latest = 'updates_latest';

  Future<bool> isDaily() async =>
      await SharedPreferencesAsync().getBool(_isDaily) ?? true;

  Future<void> setDaily({required bool isDaily}) =>
      SharedPreferencesAsync().setBool(_isDaily, isDaily);

  /// `app.json` from the last check, and when it was.
  Future<(DateTime, String)?> lastCheck() async {
    final at = await SharedPreferencesAsync().getInt(_checkedAt);
    final latest = await SharedPreferencesAsync().getString(_latest);
    if (at == null || latest == null) return null;
    return (DateTime.fromMillisecondsSinceEpoch(at), latest);
  }

  Future<void> saveCheck(DateTime at, String latest) async {
    await SharedPreferencesAsync().setInt(
      _checkedAt,
      at.millisecondsSinceEpoch,
    );
    await SharedPreferencesAsync().setString(_latest, latest);
  }
}

final updateStoreProvider = Provider<UpdateStore>((ref) => const UpdateStore());

/// Installs the new version. `null` where something else does it: the server in
/// a browser, and later the stores of other systems.
final appInstallerProvider = Provider<AppInstaller?>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? const AppInstaller()
      : null,
);

/// Downloads a file and returns its path.
typedef Download = Future<String> Function(
  Uri url,
  void Function(double) onProgress,
);

/// Replaced in tests, because the package works only on a device.
final downloadProvider = Provider<Download>((ref) => _download);

Future<String> _download(Uri url, void Function(double) onProgress) async {
  final task = DownloadTask(
    url: '$url',
    // Always the same name, so that old files don't pile up.
    filename: 'update.apk',
    baseDirectory: BaseDirectory.temporary,
    retries: 2,
  );
  final end = await FileDownloader().download(task, onProgress: onProgress);
  if (end.status != TaskStatus.complete) throw const DownloadException();
  return await task.filePath();
}

/// The file didn't come, usually because the network is down.
class DownloadException implements Exception {
  const new();
}

final updateRepositoryProvider = Provider<UpdateRepository>(
  UpdateRepository.new,
);

class UpdateRepository {
  const new(this._ref);

  /// They never change, because every installed app asks here (ADR-0088). Bayun
  /// Dev has its own releases (ADR-0094).
  static final Uri index = Uri.parse('https://getbayun.com/app/index.json');
  static final Uri devIndex = Uri.parse('https://getbayun.com/app/dev.json');

  static const _patience = Duration(seconds: 15);
  static const _day = Duration(days: 1);

  final Ref _ref;

  UpdateStore get _store => _ref.read(updateStoreProvider);

  Future<InstalledApp> installed() =>
      _ref.read(appInstallerProvider)!.installed();

  Future<bool> isDaily() => _store.isDaily();

  Future<void> setDaily({required bool isDaily}) =>
      _store.setDaily(isDaily: isDaily);

  /// The release from the last check, if it is newer than [app].
  Future<Release?> known(InstalledApp app) async {
    final last = await _store.lastCheck();
    if (last == null) return null;
    try {
      return _newer(last.$2, app);
      // An older app could save something else. The next check replaces it.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return null;
    }
  }

  /// Whether it is time for the daily check.
  Future<bool> isTime() async {
    if (!await isDaily()) return false;
    final last = await _store.lastCheck();
    // Also when the clock of the device went back.
    return last == null || clock.now().difference(last.$1).abs() >= _day;
  }

  /// Asks for the latest release and returns it if it is newer than [app]. The
  /// requests say nothing about the app, the device or the server (ADR-0057).
  Future<Release?> check(InstalledApp app) async {
    final address = _ref.read(isDevProvider) ? devIndex : index;
    final where = jsonDecode(await _read(address)) as Map<String, Object?>;
    final latest = await _read(Uri.parse(where['latest']! as String));
    final release = _newer(latest, app);
    await _store.saveCheck(clock.now(), latest);
    return release;
  }

  /// The version of the connected server. `null` without a connection.
  Future<String?> serverVersion() async {
    if (_ref.read(connectionProvider) == null) return null;
    try {
      final server = _ref.read(apiProvider).server;
      return (await server.version().timeout(_patience)).version;
    } on ApiException catch (error) {
      // A server from before 0.1.0 doesn't know this address.
      if (error.status == 404) return '0.0.0';
      rethrow;
    }
  }

  /// Downloads [release] and gives it to Android, which closes the app.
  Future<void> install(
    Release release, {
    required void Function(double) onProgress,
    required void Function() onDownloaded,
  }) async {
    final path = await _ref.read(downloadProvider)(release.url, onProgress);
    onDownloaded();
    await _ref
        .read(appInstallerProvider)!
        .install(path, size: release.size, sha256: release.sha256);
  }

  /// Stops waiting for Android, which then ends [install] with a problem.
  Future<void> cancelInstall() => _ref.read(appInstallerProvider)!.cancel();

  static Release? _newer(String latest, InstalledApp app) {
    final json = jsonDecode(latest) as Map<String, Object?>;
    final release = Release.fromJson(json, app.processors);
    return release != null && release.versionCode > app.versionCode
        ? release
        : null;
  }

  Future<String> _read(Uri address) async {
    final client = _ref.read(httpClientProvider);
    final answer = await client.get(address).timeout(_patience);
    if (answer.statusCode != 200) {
      throw FormatException('HTTP ${answer.statusCode}', address);
    }
    return utf8.decode(answer.bodyBytes);
  }
}
