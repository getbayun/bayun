// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:bayun/data/database/database.dart';
import 'package:bayun/data/downloads.dart';
import 'package:clock/clock.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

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

  /// Names the task that downloads it.
  String get id => '$folder.$name';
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
    final state = DownloadState.values.byName(row.state);
    return Download(
      id: row.id,
      state: state,
      problem: switch (row.problem) {
        final problem? => DownloadProblem.values.byName(problem),
        null => null,
      },
      work: FullWork.fromJson(jsonDecode(row.workJson) as Map<String, Object?>),
      rendition: rendition,
      pagesReady: state == DownloadState.ready
          ? rendition.pages.length
          : (await _names(row.folder))
                .where((name) => name.startsWith('page-'))
                .length,
      bytes: row.bytes,
    );
  }

  /// The next [count] files to download from [server], without those with the
  /// IDs in [active].
  Future<List<DownloadPart>> next(
    String server, {
    required Set<String> active,
    required int count,
  }) async {
    final parts = <String, DownloadPart>{};
    for (final row in await _waiting(server)) {
      if (parts.length >= count) break;
      final here = await _names(row.folder);
      final missing = [
        for (final (name, path) in _wanted(_rendition(row)))
          if (!here.contains(name))
            DownloadPart(
              folder: row.folder,
              name: name,
              address: Uri.parse('$server$path'),
              profile: row.profile,
            ),
      ];
      if (missing.isEmpty) {
        await _set(
          (other) => other.id.equals(row.id),
          DownloadsCompanion(
            state: Value(DownloadState.ready.name),
            bytes: Value(await _size(row.folder)),
          ),
        );
      }
      for (final part in missing) {
        if (parts.length >= count) break;
        if (!active.contains(part.id)) parts[part.id] = part;
      }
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
    final isForAll =
        problem == DownloadProblem.noSpace ||
        problem == DownloadProblem.signedOut;
    await _set(
      (row) =>
          row.server.equals(server) &
          row.state.equals(DownloadState.waiting.name) &
          (isForAll ? const Constant(true) : row.folder.equals(folder)),
      DownloadsCompanion(
        state: Value(
          (isForAll ? DownloadState.paused : DownloadState.failed).name,
        ),
        problem: Value(problem.name),
      ),
    );
  }

  Future<bool> hasWaiting(String server) async =>
      (await _waiting(server)).isNotEmpty;

  Future<void> pause(String server, String profile, {int? id}) => _set(
    (row) =>
        _isOwn(row, server, profile, id) &
        row.state.equals(DownloadState.waiting.name),
    DownloadsCompanion(state: Value(DownloadState.paused.name)),
  );

  Future<void> resume(String server, String profile, {int? id}) => _set(
    (row) =>
        _isOwn(row, server, profile, id) &
        // Together with the others only those that a pause stopped.
        row.state.isIn([
          DownloadState.paused.name,
          if (id != null) DownloadState.failed.name,
        ]),
    DownloadsCompanion(
      state: Value(DownloadState.waiting.name),
      problem: const Value(null),
    ),
  );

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

  Future<List<DownloadRow>> _waiting(String server) =>
      (_database.select(_downloads)
            ..where(
              (row) =>
                  row.server.equals(server) &
                  row.state.equals(DownloadState.waiting.name),
            )
            ..orderBy([(row) => OrderingTerm.asc(row.position)]))
          .get();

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
    int? id,
  ) =>
      row.server.equals(server) &
      row.profile.equals(profile) &
      (id == null ? const Constant(true) : row.id.equals(id));

  static FullRendition _rendition(DownloadRow row) => FullRendition.fromJson(
    jsonDecode(row.renditionJson) as Map<String, Object?>,
  );

  /// The names of all files of [rendition] and where they come from. The pages
  /// come before their thumbnails, because someone can read without those.
  static Iterable<(String, String)> _wanted(FullRendition rendition) sync* {
    final pages = '/api/v1/renditions/${rendition.id}/pages';
    if (rendition.cover case final cover?) yield (coverName, cover.large);
    for (var page = 0; page < rendition.pages.length; page++) {
      yield (pageName(page), '$pages/$page');
    }
    for (var page = 0; page < rendition.pages.length; page++) {
      yield (thumbnailName(page), '$pages/$page/thumbnail');
    }
  }
}
