// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:io';

import 'package:bayun/data/cover_files.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

CoverFiles? openCoverFiles() => FolderCoverFiles(
  () async =>
      Directory('${(await getApplicationCacheDirectory()).path}/covers'),
);

/// Keeps covers in a folder that the system may empty at any time.
class FolderCoverFiles implements CoverFiles {
  new(this._find, {this.limit = 200 * 1000 * 1000});

  final Future<Directory> Function() _find;
  late final Future<Directory> _folder = _find();

  /// How many bytes all of them can take.
  final int limit;

  /// Every change waits for the one before it.
  Future<void> _last = Future.value();

  /// How many bytes they take now. `null` until the first one is saved.
  int? _used;

  /// Grows when all are deleted, so that a late answer isn't saved after that.
  int _round = 0;

  @override
  Future<Uint8List> load(
    Uri address,
    Future<Uint8List> Function(Uri address) download,
  ) async {
    final round = _round;
    final file = await _file(address);
    try {
      final saved = await file.readAsBytes();
      // The ones that weren't shown for the longest time go first.
      unawaited(_inTurn(() => file.setLastModified(clock.now())));
      return saved;
    } on FileSystemException {
      final cover = await download(address);
      unawaited(
        _inTurn(() async {
          if (round == _round) await _save(file, cover);
        }),
      );
      return cover;
    }
  }

  @override
  Future<void> forget(Uri address) => _inTurn(() async {
    final file = await _file(address);
    if (!file.existsSync()) return;
    await file.delete();
    _used = null;
  });

  @override
  Future<void> clear() {
    _round++;
    return _inTurn(() async {
      _used = null;
      final folder = await _folder;
      if (folder.existsSync()) await folder.delete(recursive: true);
    });
  }

  /// The address has the server in it. Without `/`, it is the name of a file.
  Future<File> _file(Uri address) async =>
      File('${(await _folder).path}/${Uri.encodeComponent('$address')}');

  /// A cover is shown also when it can't be saved, for example on a full disk.
  Future<void> _inTurn(Future<void> Function() change) =>
      _last = _last.then((_) async {
        try {
          await change();
        } on FileSystemException catch (error) {
          debugPrint('The saved covers stay as they are: $error');
        }
      });

  Future<void> _save(File file, Uint8List cover) async {
    await file.parent.create(recursive: true);
    // Under another name until it is whole.
    final part = File('${file.parent.path}/part');
    await part.writeAsBytes(cover, flush: true);
    await part.rename(file.path);
    final used = _used;
    _used = used == null ? await _measure(file.parent) : used + cover.length;
    if (_used! > limit) await _makeRoom(file.parent);
  }

  Future<int> _measure(Directory folder) async =>
      (await _all(folder)).fold<int>(0, (sum, one) => sum + one.$2.size);

  Future<List<(File, FileStat)>> _all(Directory folder) async => [
    await for (final file in folder.list())
      if (file is File) (file, file.statSync()),
  ];

  /// Goes a bit below the limit, so that it isn't needed for every new cover.
  Future<void> _makeRoom(Directory folder) async {
    final all = await _all(folder)
      ..sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
    var used = all.fold(0, (sum, one) => sum + one.$2.size);
    for (final (file, stat) in all) {
      if (used <= limit * 0.9) break;
      await file.delete();
      used -= stat.size;
    }
    _used = used;
  }
}
