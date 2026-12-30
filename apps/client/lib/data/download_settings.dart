// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:convert';

import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/screen_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What this device downloads and how, for all profiles (ADR-0097).
@immutable
class DownloadSettings {
  const new({
    this.isWifiOnly = true,
    this.atOnce = 3,
    this.newChapters = 0,
    this.whileReading = 0,
    this.deleteAfter = 0,
  });

  /// What an older or newer app saved can lack a value or have another one.
  factory fromJson(Map<String, Object?> json) {
    int read(String key, List<int> choices, int or) => switch (json[key]) {
      final int value when choices.contains(value) => value,
      _ => or,
    };
    const start = DownloadSettings();
    return DownloadSettings(
      isWifiOnly: switch (json['is_wifi_only']) {
        final bool value => value,
        _ => start.isWifiOnly,
      },
      newChapters: read('new_chapters', newChaptersChoices, start.newChapters),
      atOnce: read('at_once', atOnceChoices, start.atOnce),
      whileReading: read(
        'while_reading',
        whileReadingChoices,
        start.whileReading,
      ),
      deleteAfter: read('delete_after', deleteAfterChoices, start.deleteAfter),
    );
  }

  static const atOnceChoices = [1, 2, 3, 5, 10];
  static const List<int> newChaptersChoices = [0, 3, 5, 10, all];
  static const whileReadingChoices = [0, 2, 3, 5, 10];
  static const deleteAfterChoices = [0, 1, 2, 3, 4, 5];

  /// Stands for no limit.
  static const all = -1;

  final bool isWifiOnly;

  /// How many pages are downloaded at the same time.
  final int atOnce;

  /// How many new ones of each series that someone reads come on their own at
  /// one time. With 0 none do, with [all] every one.
  final int newChapters;

  /// How many of the next unread volumes come when one is opened.
  final int whileReading;

  /// Which one goes away when someone finishes a volume: 1 is that volume, 2 is
  /// the one before it. With 0 none does.
  final int deleteAfter;

  Map<String, Object?> toJson() => {
    'is_wifi_only': isWifiOnly,
    'at_once': atOnce,
    'new_chapters': newChapters,
    'while_reading': whileReading,
    'delete_after': deleteAfter,
  };

  DownloadSettings copyWith({
    bool? isWifiOnly,
    int? atOnce,
    int? newChapters,
    int? whileReading,
    int? deleteAfter,
  }) => DownloadSettings(
    isWifiOnly: isWifiOnly ?? this.isWifiOnly,
    atOnce: atOnce ?? this.atOnce,
    newChapters: newChapters ?? this.newChapters,
    whileReading: whileReading ?? this.whileReading,
    deleteAfter: deleteAfter ?? this.deleteAfter,
  );
}

const _key = 'download_settings';

/// Also for the work in the background, which has no providers.
Future<DownloadSettings> readDownloadSettings(ScreenSettingsStore store) async {
  try {
    final saved = await store.read(_key);
    if (saved == null) return const DownloadSettings();
    return DownloadSettings.fromJson(jsonDecode(saved) as Map<String, Object?>);
    // Downloads work also when the settings can't be read.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return const DownloadSettings();
  }
}

final downloadSettingsProvider =
    AsyncNotifierProvider<DownloadSettingsController, DownloadSettings>(
      DownloadSettingsController.new,
    );

class DownloadSettingsController extends AsyncNotifier<DownloadSettings> {
  @override
  Future<DownloadSettings> build() =>
      readDownloadSettings(ref.watch(screenSettingsStoreProvider));

  Future<void> change(DownloadSettings settings) async {
    final before = state.value;
    state = AsyncData(settings);
    await ref
        .read(screenSettingsStoreProvider)
        .write(_key, jsonEncode(settings.toJson()));
    // The system already has the next pages, with the old condition.
    if (before?.isWifiOnly != settings.isWifiOnly) {
      await ref.read(downloadRepositoryProvider)?.restart();
    }
  }
}
