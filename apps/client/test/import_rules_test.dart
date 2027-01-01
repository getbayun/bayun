// SPDX-License-Identifier: MPL-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The part of the app that a file in `lib` belongs to, such as `data` or
/// `features/reader`.
String partOf(String file) {
  final folders = file.split('/');
  if (folders.length == 1) return file;
  return folders.first == 'features' && folders.length > 2
      ? 'features/${folders[1]}'
      : folders.first;
}

/// Says whether [from] may import [to], both as paths in `lib` (ADR-0081).
bool isAllowed(String from, String to) {
  final part = partOf(from);
  final imported = partOf(to);
  if (part == imported) return true;
  return switch (part.split('/').first) {
    'features' => !imported.startsWith('features/') && imported != 'app',
    'shared' => imported == 'data' || imported == 'l10n',
    'data' || 'l10n' || 'routes.dart' => false,
    _ => true, // app and main.dart put everything together
  };
}

/// Says whether [from] may import [package], such as `http/http.dart`. Only
/// `data` calls the server, downloads files and installs updates. The others
/// can use the types in `models.dart`.
bool isAllowedPackage(String from, String package) =>
    package == 'api_client/models.dart' ||
    partOf(from) == 'data' ||
    !const {
      'api_client',
      'app_installer',
      'background_downloader',
      'drift',
      'purr',
    }.contains(package.split('/').first);

void main() {
  test('every file in lib keeps to the borders', () {
    final import = RegExp("^(?:import|export) 'package:(.+?)'");
    final broken = <String>[];
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();
    for (final file in files) {
      final from = file.uri.pathSegments.skip(1).join('/');
      for (final line in file.readAsLinesSync()) {
        final to = import.firstMatch(line)?.group(1);
        if (to == null) continue;
        final allowed = to.startsWith('bayun/')
            ? isAllowed(from, to.substring('bayun/'.length))
            : isAllowedPackage(from, to);
        if (!allowed) broken.add('$from: $to');
      }
    }
    expect(files, isNotEmpty);
    expect(broken, isEmpty);
  });

  test('the rules find mistakes', () {
    const screen = 'features/reader/reader_screen.dart';
    expect(isAllowed(screen, 'features/reader/page.dart'), isTrue);
    expect(isAllowed(screen, 'data/progress.dart'), isTrue);
    expect(isAllowed(screen, 'shared/edition_choice.dart'), isTrue);
    expect(isAllowed(screen, 'routes.dart'), isTrue);
    expect(isAllowed(screen, 'features/library/filter.dart'), isFalse);
    expect(isAllowed(screen, 'app/router.dart'), isFalse);

    expect(isAllowed('shared/edition_choice.dart', 'data/a.dart'), isTrue);
    expect(isAllowed('shared/edition_choice.dart', screen), isFalse);
    expect(isAllowed('data/progress.dart', screen), isFalse);
    expect(isAllowed('data/progress.dart', 'shared/a.dart'), isFalse);
    expect(isAllowed('app/router.dart', screen), isTrue);

    const client = 'api_client/api_client.dart';
    expect(isAllowedPackage(screen, 'api_client/models.dart'), isTrue);
    expect(isAllowedPackage(screen, client), isFalse);
    expect(isAllowedPackage('data/progress.dart', client), isTrue);
    const installer = 'app_installer/app_installer.dart';
    expect(isAllowedPackage(screen, installer), isFalse);
    expect(isAllowedPackage('data/updates.dart', installer), isTrue);
  });
}
