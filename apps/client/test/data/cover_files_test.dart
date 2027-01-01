// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:io';

import 'package:bayun/data/cover_files_device.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

Uri cover(int id, {String server = 'https://bayun.example.org'}) => Uri.parse(
  '$server/api/v1/renditions/$id/thumbnail?size=large&version=5f0c',
);

void main() {
  late Directory folder;
  late List<Uri> downloaded;

  setUp(() {
    final cache = Directory.systemTemp.createTempSync('covers');
    addTearDown(() => cache.deleteSync(recursive: true));
    folder = Directory('${cache.path}/covers');
    downloaded = [];
  });

  FolderCoverFiles open({int limit = 1000}) =>
      FolderCoverFiles(() async => folder, limit: limit);

  Future<Uint8List> download(Uri address) async {
    downloaded.add(address);
    return Uint8List(100)..[0] = downloaded.length;
  }

  /// Ends after everything that was asked for before.
  Future<void> settle(FolderCoverFiles files) => files.forget(cover(0));

  test('downloads a cover once, also after a restart', () async {
    final files = open();
    final first = await files.load(cover(1), download);
    await settle(files);
    expect(await files.load(cover(1), download), first);
    final again = open();
    expect(await again.load(cover(1), download), first);
    expect(downloaded, [cover(1)]);
    await settle(files);
    await settle(again);
  });

  test('tells servers apart', () async {
    final files = open();
    final other = cover(1, server: 'https://other.example.org');
    await files.load(cover(1), download);
    await settle(files);
    await files.load(other, download);
    expect(downloaded, [cover(1), other]);
    await settle(files);
  });

  test('downloads a broken one again', () async {
    final files = open();
    await files.load(cover(1), download);
    await files.forget(cover(1));
    await files.load(cover(1), download);
    expect(downloaded, hasLength(2));
    await settle(files);
  });

  test('the longest not shown go first when there are too many', () async {
    final before = open();
    for (var id = 1; id <= 4; id++) {
      await before.load(cover(id), download);
      await settle(before);
      File('${folder.path}/${Uri.encodeComponent('${cover(id)}')}')
          .setLastModifiedSync(DateTime(2026, 1, id));
    }
    // Counts also what an earlier start of the app saved.
    final files = open(limit: 400);
    await files.load(cover(1), download);
    await files.load(cover(5), download);
    await settle(files);
    downloaded.clear();
    for (final id in [1, 4, 5]) {
      await files.load(cover(id), download);
    }
    expect(downloaded, isEmpty);
    await files.load(cover(2), download);
    await files.load(cover(3), download);
    expect(downloaded, [cover(2), cover(3)]);
    await settle(files);
  });

  test('saves nothing that comes after all were deleted', () async {
    final files = open();
    await files.load(cover(1), download);
    final answer = Completer<Uint8List>();
    final late = files.load(cover(2), (_) => answer.future);
    await pumpEventQueue();
    await files.clear();
    answer.complete(Uint8List(100));
    await late;
    await settle(files);
    expect(folder.existsSync(), isFalse);
  });

  test('shows a cover that it cannot save', () async {
    // A file stands where the folder should be.
    File(folder.path).writeAsStringSync('');
    addTearDown(() => File(folder.path).deleteSync());
    final files = open();
    expect(await files.load(cover(1), download), hasLength(100));
    await settle(files);
  });
}
