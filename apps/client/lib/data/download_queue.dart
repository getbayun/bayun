// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:bayun/data/database/database.dart';
import 'package:bayun/data/downloads.dart';
import 'package:clock/clock.dart';
import 'package:drift/drift.dart';
import 'package:drift/extensions/json1.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show FileImage;

/// One file of a comic.
@immutable
class DownloadPart {
  const new({
    required this.folder,
    required this.name,
    required this.address,
    required this.profile,
  });

  final String folder;
  final String name;
  final Uri address;
  final String profile;

  bool get isThumbnail => name.startsWith('small-');

  /// Names the task that downloads it.
  String get id => '$folder.$name';
}

/// The comic that [DownloadQueue.next] takes files from first.
@immutable
class CurrentDownload {
  const new({
    required this.id,
    required this.folder,
    required this.work,
    required this.isReady,
    required this.done,
    required this.count,
  });

  final int id;
  final String folder;
  final FullWork work;

  /// Whether someone can read it already, and only thumbnails are missing.
  final bool isReady;

  /// How many of its [count] pages or thumbnails are here.
  final int done;
  final int count;
}

class _Copy implements DownloadedCopy {
  const new(this._folder, this.work, this.rendition);

  final Directory _folder;

  @override
  final FullWork work;

  @override
  final FullRendition rendition;

  @override
  Future<Uint8List?> page(int number) async {
    final file = await _read(DownloadQueue.pageName(number));
    // An empty one stands for a page that the server can't read.
    return file == null || file.isEmpty ? null : file;
  }

  @override
  Future<Uint8List?> thumbnail(int number) =>
      _read(DownloadQueue.thumbnailName(number));

  Future<Uint8List?> _read(String name) async {
    try {
      return await File('${_folder.path}/$name').readAsBytes();
    } on FileSystemException {
      // Not here yet, or someone deleted the copy while it was open.
      return null;
    }
  }
}

/// The downloads in the database and their files. The app and the work in the
/// background use it at the same time, so it keeps nothing in memory.
///
/// Which files are here is known only from the folder. The downloader puts a
/// file there when it has all of it.
class DownloadQueue {
  const new(this._database, this._folder);

  final AppDatabase _database;

  /// The folder of all downloads.
  final Directory _folder;

  $DownloadsTable get _downloads => _database.downloads;

  static String pageName(int page) => 'page-$page';
  static String thumbnailName(int page) => 'small-$page';
  static const coverName = 'cover';

  /// Is there while the whole queue is paused (ADR-0097). A file, because the
  /// work in the background has to see it at once. Next to the folder, because
  /// [sweep] empties that.
  File get _pause => File('${_folder.path}.paused');

  bool get isPaused => _pause.existsSync();

  /// Nothing is downloaded until [resumeAll], also what comes later.
  Future<void> pauseAll() async => await _pause.create(recursive: true);

  /// Also goes on with what a problem has stopped, for every profile.
  Future<void> resumeAll(String server) async {
    await _resume((row) => row.server.equals(server), from: [_paused]);
    await _endPause();
  }

  Future<void> _endPause() async {
    if (isPaused) await _pause.delete();
  }

  static const DownloadState _paused = DownloadState.paused;

  Directory folderOf(String name) => Directory('${_folder.path}/$name');

  Future<void> add({
    required String server,
    required String profile,
    required FullWork work,
    required FullRendition rendition,
  }) => _database.transaction(() async {
    final same =
        await (_database.select(_downloads)..where(
              (row) =>
                  row.server.equals(server) &
                  row.rendition.equals(rendition.id),
            ))
            .get();
    if (same.any((row) => row.profile == profile)) return;
    final folder =
        same.firstOrNull?.folder ??
        // A new one each time, so that late files of a cancelled download don't
        // get here.
        '${clock.now().microsecondsSinceEpoch}-${rendition.id}';
    await _database
        .into(_downloads)
        .insert(
          DownloadsCompanion.insert(
            server: server,
            profile: profile,
            rendition: rendition.id,
            folder: folder,
            position: await _position(_downloads.position.max()) + 1,
            state: DownloadState.waiting.name,
            thumbnails: DownloadState.waiting.name,
            workJson: jsonEncode(work.toJson()),
            renditionJson: jsonEncode(rendition.toJson()),
          ),
        );
  });

  Future<List<Download>> all(String server, String profile) async {
    final rows =
        await (_database.select(_downloads)
              ..where(
                (row) =>
                    row.server.equals(server) & row.profile.equals(profile),
              )
              ..orderBy([
                (row) => OrderingTerm.asc(
                  row.state.equals(DownloadState.ready.name),
                ),
                (row) => OrderingTerm.asc(row.position),
              ]))
            .get();
    return [for (final row in rows) await _download(row)];
  }

  Future<Download> _download(DownloadRow row) async {
    final rendition = _rendition(row);
    DownloadState stateOf(String name) =>
        switch (DownloadState.values.byName(name)) {
          DownloadState.waiting when isPaused => _paused,
          final state => state,
        };
    final state = stateOf(row.state);
    final thumbnails = stateOf(row.thumbnails);
    final all = rendition.pages.length;
    final areAllHere =
        state == DownloadState.ready && thumbnails == DownloadState.ready;
    final here = areAllHere ? const <String>{} : await _names(row.folder);
    final cover = File('${folderOf(row.folder).path}/$coverName');
    int count(String start) =>
        areAllHere ? all : here.where((name) => name.startsWith(start)).length;
    return Download(
      id: row.id,
      state: state,
      problem: switch (row.problem) {
        final problem? => DownloadProblem.values.byName(problem),
        null => null,
      },
      work: _work(row),
      rendition: rendition,
      pagesReady: count('page-'),
      thumbnails: thumbnails,
      thumbnailsReady: count('small-'),
      bytes: row.bytes,
      cover: cover.existsSync() ? FileImage(cover) : null,
    );
  }

  /// The next [count] files to download from [server], without those with the
  /// IDs in [active]. The pages of every comic come before all thumbnails.
  Future<List<DownloadPart>> next(
    String server, {
    required Set<String> active,
    required int count,
  }) async {
    final parts = <String, DownloadPart>{};
    Future<bool> addMissing(
      DownloadRow row,
      Iterable<(String, String)> wanted,
    ) async {
      final here = await _names(row.folder);
      final missing = [
        for (final (name, path) in wanted)
          if (!here.contains(name))
            DownloadPart(
              folder: row.folder,
              name: name,
              address: Uri.parse('$server$path'),
              profile: row.profile,
            ),
      ];
      for (final part in missing) {
        if (parts.length >= count) break;
        if (!active.contains(part.id)) parts[part.id] = part;
      }
      return missing.isNotEmpty;
    }

    for (final row in await _waiting(server)) {
      if (parts.length >= count) break;
      if (await addMissing(row, _pages(_rendition(row)))) continue;
      await _set(
        (other) => other.id.equals(row.id),
        DownloadsCompanion(
          state: Value(DownloadState.ready.name),
          bytes: Value(await _size(row.folder)),
        ),
      );
    }
    for (final row in await _waitingForThumbnails(server)) {
      if (parts.length >= count) break;
      if (await addMissing(row, _thumbnails(_rendition(row)))) continue;
      await _set(
        (other) => other.id.equals(row.id),
        DownloadsCompanion(
          thumbnails: Value(DownloadState.ready.name),
          bytes: Value(await _size(row.folder)),
        ),
      );
    }
    return parts.values.toList();
  }

  /// The task with [id] ended without its file. [answer] is what the server
  /// said, and [problem] is what the downloader knows.
  Future<void> failed(
    String server,
    String id,
    DownloadProblem problem, {
    String? answer,
  }) async {
    final [folder, name] = id.split('.');
    if (answer != null &&
        (answer.contains('/problems/page-unreadable') ||
            answer.contains('/problems/no-thumbnail'))) {
      final query = _database.select(_downloads)
        ..where((row) => row.folder.equals(folder))
        ..limit(1);
      // Without one someone has cancelled the download.
      if (await query.getSingleOrNull() != null) {
        final file = File('${folderOf(folder).path}/$name');
        await file.create(recursive: true);
      }
      return;
    }
    // Nothing else would come either, so the others don't have to try.
    if (problem == DownloadProblem.noSpace ||
        problem == DownloadProblem.signedOut) {
      return await _stop((row) => row.server.equals(server), problem: problem);
    }
    if (name.startsWith('small-')) {
      return await _change(
        (row) => row.server.equals(server) & row.folder.equals(folder),
        (row) => row.thumbnails,
        from: [DownloadState.waiting],
        values: DownloadsCompanion(
          thumbnails: Value(DownloadState.failed.name),
        ),
      );
    }
    await _change(
      (row) => row.server.equals(server) & row.folder.equals(folder),
      (row) => row.state,
      from: [DownloadState.waiting],
      values: DownloadsCompanion(
        state: Value(DownloadState.failed.name),
        problem: Value(problem.name),
      ),
    );
  }

  Future<DownloadedCopy?> copy(
    String server,
    String profile,
    String work,
  ) async {
    final query = _database.select(_downloads)
      ..where(
        (row) =>
            _isOwn(row, server, profile) &
            row.state.equals(DownloadState.ready.name) &
            row.workJson.jsonExtract<String>(r'$.id').equals(work),
      )
      ..orderBy([(row) => OrderingTerm.desc(row.id)])
      ..limit(1);
    final row = await query.getSingleOrNull();
    return row == null
        ? null
        : _Copy(folderOf(row.folder), _work(row), _rendition(row));
  }

  Future<void> remember(
    String server,
    String profile,
    FullRendition rendition,
  ) => _set(
    (row) => _isOwn(row, server, profile) & row.rendition.equals(rendition.id),
    DownloadsCompanion(renditionJson: Value(jsonEncode(rendition.toJson()))),
  );

  Future<bool> hasAny(String server) async {
    final query = _database.select(_downloads)
      ..where((row) => row.server.equals(server))
      ..limit(1);
    return await query.getSingleOrNull() != null;
  }

  Future<bool> hasWaiting(String server) async =>
      (await _waiting(server)).isNotEmpty ||
      (await _waitingForThumbnails(server)).isNotEmpty;

  /// An earlier version paused every volume on its own. Thumbnails alone say
  /// nothing, because a lack of space leaves them the same way.
  Future<void> adoptOldPauses() async {
    Expression<bool> isOld($DownloadsTable row) =>
        row.state.equals(_paused.name) & row.problem.isNull();
    final query = _database.select(_downloads)
      ..where(isOld)
      ..limit(1);
    if (await query.getSingleOrNull() == null) return;
    await pauseAll();
    await _set(
      isOld,
      DownloadsCompanion(
        state: Value(DownloadState.waiting.name),
        thumbnails: Value(DownloadState.waiting.name),
      ),
    );
  }

  /// Tries the thumbnails again that didn't come the last time.
  Future<void> retryThumbnails() => _change(
    (row) => const Constant(true),
    (row) => row.thumbnails,
    from: [DownloadState.failed],
    values: DownloadsCompanion(thumbnails: Value(DownloadState.waiting.name)),
  );

  /// `null` when nothing waits.
  Future<CurrentDownload?> current(String server) async {
    final pages = (await _waiting(server)).firstOrNull;
    final row = pages ?? (await _waitingForThumbnails(server)).firstOrNull;
    return row == null ? null : await _progress(row, isReady: pages == null);
  }

  /// The comic with [id] when the pause holds it, and `null` otherwise.
  Future<CurrentDownload?> paused(int id) async {
    final row = await (_database.select(
      _downloads,
    )..where((row) => row.id.equals(id))).getSingleOrNull();
    if (row == null || !isPaused) return null;
    final isReady = row.state == DownloadState.ready.name;
    final state = isReady ? row.thumbnails : row.state;
    return state == DownloadState.waiting.name
        ? await _progress(row, isReady: isReady)
        : null;
  }

  Future<CurrentDownload> _progress(
    DownloadRow row, {
    required bool isReady,
  }) async {
    final start = isReady ? 'small-' : 'page-';
    final here = await _names(row.folder);
    return CurrentDownload(
      id: row.id,
      folder: row.folder,
      work: _work(row),
      isReady: isReady,
      done: here.where((name) => name.startsWith(start)).length,
      count: _rendition(row).pages.length,
    );
  }

  /// The folders of all that waits.
  Future<Set<String>> waitingFolders(String server) async => {
    for (final row in await _waiting(server)) row.folder,
    for (final row in await _waitingForThumbnails(server)) row.folder,
  };

  /// A pause can come just when the last file does. Nothing is missing then, so
  /// nothing is left to pause.
  Future<void> completePaused(String server) async {
    if (!isPaused) return;
    final waiting = DownloadState.waiting.name;
    final ready = Value(DownloadState.ready.name);
    final rows = await (_database.select(
      _downloads,
    )..where((row) => row.server.equals(server))).get();
    for (final row in rows) {
      final here = await _names(row.folder);
      bool hasAll(Iterable<(String, String)> files) =>
          files.every((file) => here.contains(file.$1));
      final rendition = _rendition(row);
      final hasPages = row.state == waiting && hasAll(_pages(rendition));
      final hasThumbnails =
          row.thumbnails == waiting && hasAll(_thumbnails(rendition));
      if (!hasPages && !hasThumbnails) continue;
      await _set(
        (other) => other.id.equals(row.id),
        DownloadsCompanion(
          state: hasPages ? ready : const Value.absent(),
          thumbnails: hasThumbnails ? ready : const Value.absent(),
          bytes: Value(await _size(row.folder)),
        ),
      );
    }
  }

  /// How many pages still have to come, in all that waits.
  Future<int> pagesLeft(String server) async {
    var left = 0;
    for (final row in await _waiting(server)) {
      final here = await _names(row.folder);
      left += _pages(_rendition(row))
          .where((page) => !here.contains(page.$1))
          .length;
    }
    return left;
  }

  Future<void> _stop(
    Expression<bool> Function($DownloadsTable row) which, {
    required DownloadProblem problem,
  }) async {
    await _change(
      which,
      (row) => row.state,
      from: [DownloadState.waiting],
      values: DownloadsCompanion(
        state: Value(DownloadState.paused.name),
        problem: Value(problem.name),
      ),
    );
    await _change(
      which,
      (row) => row.thumbnails,
      from: [DownloadState.waiting],
      values: DownloadsCompanion(thumbnails: Value(DownloadState.paused.name)),
    );
  }

  /// Tries one again that a problem has stopped. In a paused queue it waits.
  Future<void> retry(int id) => _resume(
    (row) => row.id.equals(id),
    from: [_paused, DownloadState.failed],
  );

  Future<void> _resume(
    Expression<bool> Function($DownloadsTable row) which, {
    required List<DownloadState> from,
  }) async {
    await _change(
      which,
      (row) => row.state,
      from: from,
      values: DownloadsCompanion(
        state: Value(DownloadState.waiting.name),
        problem: const Value(null),
      ),
    );
    await _change(
      which,
      (row) => row.thumbnails,
      from: [_paused, DownloadState.failed],
      values: DownloadsCompanion(thumbnails: Value(DownloadState.waiting.name)),
    );
  }

  Future<void> moveToFront(int id) async => await _set(
    (row) => row.id.equals(id),
    DownloadsCompanion(
      position: Value(await _position(_downloads.position.min()) - 1),
    ),
  );

  Future<void> remove(int id) async {
    await (_database.delete(
      _downloads,
    )..where((row) => row.id.equals(id))).go();
    await sweep();
  }

  Future<void> clear(String server) async {
    await (_database.delete(
      _downloads,
    )..where((row) => row.server.equals(server))).go();
    await _endPause();
    await sweep();
  }

  /// Deletes files that belong to no download. A task that was still running
  /// can leave one behind.
  Future<void> sweep() async {
    if (!_folder.existsSync()) return;
    final folders = _folder.listSync();
    final query = _database.selectOnly(_downloads, distinct: true)
      ..addColumns([_downloads.folder]);
    // Read after the folders, so that a new download keeps its own.
    final used = {
      for (final row in await query.get()) row.read(_downloads.folder),
    };
    for (final folder in folders) {
      final name = folder.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
      if (!used.contains(name)) await folder.delete(recursive: true);
    }
  }

  Future<List<DownloadRow>> _waiting(String server) async => isPaused
      ? const []
      : await (_database.select(_downloads)
              ..where(
                (row) =>
                    row.server.equals(server) &
                    row.state.equals(DownloadState.waiting.name),
              )
              ..orderBy([(row) => OrderingTerm.asc(row.position)]))
            .get();

  Future<List<DownloadRow>> _waitingForThumbnails(String server) async =>
      isPaused
      ? const []
      : await (_database.select(_downloads)
              ..where(
                (row) =>
                    row.server.equals(server) &
                    row.state.equals(DownloadState.ready.name) &
                    row.thumbnails.equals(DownloadState.waiting.name),
              )
              ..orderBy([(row) => OrderingTerm.asc(row.position)]))
            .get();

  /// Changes those of [which] whose [state] is one of [from].
  Future<void> _change(
    Expression<bool> Function($DownloadsTable row) which,
    Expression<String> Function($DownloadsTable row) state, {
    required List<DownloadState> from,
    required DownloadsCompanion values,
  }) => _set(
    (row) => which(row) & state(row).isIn([for (final one in from) one.name]),
    values,
  );

  Future<void> _set(
    Expression<bool> Function($DownloadsTable row) which,
    DownloadsCompanion values,
  ) async {
    await (_database.update(_downloads)..where(which)).write(values);
  }

  Future<int> _position(Expression<int> which) async {
    final query = _database.selectOnly(_downloads)..addColumns([which]);
    final position = (await query.getSingle()).read(which);
    return position ?? 0;
  }

  /// The files that are here.
  Future<Set<String>> _names(String folder) async {
    final place = folderOf(folder);
    return {
      if (place.existsSync())
        await for (final file in place.list()) file.uri.pathSegments.last,
    };
  }

  Future<int> _size(String folder) async {
    final place = folderOf(folder);
    if (!place.existsSync()) return 0;
    var size = 0;
    await for (final file in place.list()) {
      if (file is File) size += await file.length();
    }
    return size;
  }

  static Expression<bool> _isOwn(
    $DownloadsTable row,
    String server,
    String profile,
  ) => row.server.equals(server) & row.profile.equals(profile);

  static FullWork _work(DownloadRow row) =>
      FullWork.fromJson(jsonDecode(row.workJson) as Map<String, Object?>);

  static FullRendition _rendition(DownloadRow row) => FullRendition.fromJson(
    jsonDecode(row.renditionJson) as Map<String, Object?>,
  );

  /// The names of the files that someone needs to read [rendition], and where
  /// they come from.
  static Iterable<(String, String)> _pages(FullRendition rendition) sync* {
    if (rendition.cover case final cover?) yield (coverName, cover.large);
    for (var page = 0; page < rendition.pages.length; page++) {
      yield (pageName(page), '${_address(rendition)}/$page');
    }
  }

  static Iterable<(String, String)> _thumbnails(FullRendition rendition) sync* {
    for (var page = 0; page < rendition.pages.length; page++) {
      yield (thumbnailName(page), '${_address(rendition)}/$page/thumbnail');
    }
  }

  static String _address(FullRendition rendition) =>
      '/api/v1/renditions/${rendition.id}/pages';
}
