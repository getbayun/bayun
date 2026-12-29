// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/screen_settings.dart';

/// Keeps the settings of the screen in memory.
class FakeScreenSettingsStore implements ScreenSettingsStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}
