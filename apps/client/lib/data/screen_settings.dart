// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:bayun/data/connection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What is around a page (ADR-0090).
enum PageBackground {
  dark,
  light,

  /// The colours along the edges of the page.
  automatic,
}

/// How the reader looks on this device (ADR-0044).
@immutable
class ScreenSettings {
  const new({
    this.hasPairs = true,
    this.isAnimated = true,
    this.background = PageBackground.dark,
    this.canZoomOut = true,
    this.isSliderLeft = false,
    this.isFullScreen = false,
  });

  /// What an older or newer app saved can lack a value.
  factory fromJson(Map<String, Object?> json) {
    bool read(String key, {required bool or}) => switch (json[key]) {
      final bool value => value,
      _ => or,
    };
    const start = ScreenSettings();
    return ScreenSettings(
      hasPairs: read('has_pairs', or: start.hasPairs),
      isAnimated: read('is_animated', or: start.isAnimated),
      background:
          PageBackground.values.asNameMap()[json['background']] ??
          start.background,
      canZoomOut: read('can_zoom_out', or: start.canZoomOut),
      isSliderLeft: read('is_slider_left', or: start.isSliderLeft),
      isFullScreen: read('is_full_screen', or: start.isFullScreen),
    );
  }

  /// Whether a wide screen shows two pages next to each other.
  final bool hasPairs;

  /// Whether the pages move when they turn.
  final bool isAnimated;

  final PageBackground background;

  /// Whether two fingers can make a page smaller than the screen.
  final bool canZoomOut;

  /// The side of the slider in a strip.
  final bool isSliderLeft;

  /// Whether a browser hides its bars with the first tap or key (ADR-0092).
  final bool isFullScreen;

  Map<String, Object?> toJson() => {
    'has_pairs': hasPairs,
    'is_animated': isAnimated,
    'background': background.name,
    'can_zoom_out': canZoomOut,
    'is_slider_left': isSliderLeft,
    'is_full_screen': isFullScreen,
  };

  ScreenSettings copyWith({
    bool? hasPairs,
    bool? isAnimated,
    PageBackground? background,
    bool? canZoomOut,
    bool? isSliderLeft,
    bool? isFullScreen,
  }) => ScreenSettings(
    hasPairs: hasPairs ?? this.hasPairs,
    isAnimated: isAnimated ?? this.isAnimated,
    background: background ?? this.background,
    canZoomOut: canZoomOut ?? this.canZoomOut,
    isSliderLeft: isSliderLeft ?? this.isSliderLeft,
    isFullScreen: isFullScreen ?? this.isFullScreen,
  );
}

class ScreenSettingsStore {
  const new();

  Future<String?> read(String key) => SharedPreferencesAsync().getString(key);

  Future<void> write(String key, String value) =>
      SharedPreferencesAsync().setString(key, value);
}

final screenSettingsStoreProvider = Provider<ScreenSettingsStore>(
  (ref) => const ScreenSettingsStore(),
);

/// The settings of the current profile on this device.
final screenSettingsProvider =
    AsyncNotifierProvider<ScreenSettingsController, ScreenSettings>(
      ScreenSettingsController.new,
    );

class ScreenSettingsController extends AsyncNotifier<ScreenSettings> {
  late String _key;

  @override
  Future<ScreenSettings> build() async {
    // Profiles of two servers can have the same ID.
    final (server, profile) = ref.watch(
      connectionProvider.select((now) => (now?.server, now?.profileId)),
    );
    _key = 'screen_settings $server $profile';
    try {
      final saved = await ref.watch(screenSettingsStoreProvider).read(_key);
      if (saved == null) return const ScreenSettings();
      return ScreenSettings.fromJson(jsonDecode(saved) as Map<String, Object?>);
      // Comics open also when the settings can't be read.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return const ScreenSettings();
    }
  }

  Future<void> change(ScreenSettings settings) async {
    state = AsyncData(settings);
    await ref
        .read(screenSettingsStoreProvider)
        .write(_key, jsonEncode(settings.toJson()));
  }
}
