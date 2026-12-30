// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:api_client/models.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/download_settings.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/library.dart';
import 'package:bayun/data/screen_settings.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the app knew when it last looked for new chapters (ADR-0097).
@immutable
class LastLook {
  const new({
    required this.owner,
    required this.triedAt,
    this.at,
    this.isStopped = false,
    this.counts = const {},
    this.newest = const {},
  });

  factory fromJson(Map<String, Object?> json) => LastLook(
    owner: json['owner']! as String,
    triedAt: DateTime.parse(json['tried_at']! as String),
    at: switch (json['at']) {
      final String at => DateTime.parse(at),
      _ => null,
    },
    isStopped: json['is_stopped']! as bool,
    counts: (json['counts']! as Map<String, Object?>).cast(),
    newest: (json['newest']! as Map<String, Object?>).cast(),
  );

  /// The server and the profile. Another one starts from the beginning.
  final String owner;

  /// When the app last ran for this, also without an answer of the server.
  final DateTime triedAt;

  /// When the server last answered. `null` before the first time.
  final DateTime? at;

  /// Whether nothing ran in the background for two days.
  final bool isStopped;

  /// How many works each series had, by its ID.
  final Map<String, int> counts;

  /// The highest ID of a work in each series that someone reads. The server
  /// numbers the works as they come, so a new one has a higher ID.
  final Map<String, int> newest;

  Map<String, Object?> toJson() => {
    'owner': owner,
    'tried_at': triedAt.toIso8601String(),
    'at': at?.toIso8601String(),
    'is_stopped': isStopped,
    'counts': counts,
    'newest': newest,
  };
}

const _key = 'new_chapters';

/// Without a run for this long, the device probably stops the app.
const _patience = Duration(days: 2);

class NewChapters {
  const new(this._store, this._library);

  final ScreenSettingsStore _store;
  final LibraryRepository _library;

  static Future<LastLook?> read(ScreenSettingsStore store) async {
    try {
      final saved = await store.read(_key);
      if (saved == null || saved.isEmpty) return null;
      return LastLook.fromJson(jsonDecode(saved) as Map<String, Object?>);
      // Then the app starts from the beginning.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return null;
    }
  }

  /// The next look only counts the works, and nothing of now is new to it.
  static Future<void> forget(ScreenSettingsStore store) =>
      store.write(_key, '');

  /// Gives [add] the works that came to the series that [connection]'s profile
  /// reads, and says how many. Only the first [limit] of each series in the
  /// order of reading come. When it fails, they come the next time.
  Future<int> look(
    Connection connection, {
    required Future<void> Function(String work) add,
    required bool isInBackground,
    int limit = DownloadSettings.all,
  }) async {
    final owner = '${connection.server} ${connection.profileId}';
    final saved = await read(_store);
    final before = saved?.owner == owner ? saved : null;
    final now = clock.now().toUtc();
    final isStopped =
        !isInBackground &&
        before != null &&
        (before.isStopped || now.difference(before.triedAt) > _patience);
    Future<void> save({
      DateTime? at,
      Map<String, int>? counts,
      Map<String, int>? newest,
    }) => _store.write(
      _key,
      jsonEncode(
        LastLook(
          owner: owner,
          triedAt: now,
          at: at ?? before?.at,
          isStopped: isStopped,
          counts: counts ?? before?.counts ?? const {},
          newest: newest ?? before?.newest ?? const {},
        ).toJson(),
      ),
    );
    await save();

    final all = <Series>[];
    String? cursor;
    do {
      final part = await _library.series(text: '', limit: 200, cursor: cursor);
      all.addAll(part.items);
      cursor = part.next;
    } while (cursor != null);
    final counts = {for (final one in all) one.id: one.workCount};
    final started = {
      for (final next in await _library.next()) ?next.series?.id,
    };
    final newest = <String, int>{};
    var found = 0;
    for (final one in all) {
      if (one.readCount == 0 && !started.contains(one.id)) continue;
      final works = await _works(one.id);
      final ids = [for (final work in works) _number(work)]..sort();
      final highest = before?.newest[one.id];
      newest[one.id] = max(highest ?? 0, ids.lastOrNull ?? 0);
      // The first time nothing is new.
      if (before?.at == null) continue;
      // Without a highest ID nobody read the series the last time.
      final came = one.workCount - (before!.counts[one.id] ?? one.workCount);
      final latest = ids.skip(max(0, ids.length - max(0, came))).toSet();
      bool isNew(int id) =>
          highest != null ? id > highest : latest.contains(id);
      final unread = works.where(
        (work) => isNew(_number(work)) && !(work.progress?.isRead ?? false),
      );
      final count = limit == DownloadSettings.all ? unread.length : limit;
      for (final work in unread.take(count)) {
        await add(work.id);
        found++;
      }
    }
    await save(at: now, counts: counts, newest: newest);
    return found;
  }

  static int _number(Work work) => int.tryParse(work.id) ?? 0;

  /// In the order of reading.
  Future<List<Work>> _works(String series) async {
    final works = <Work>[];
    String? cursor;
    do {
      final part = await _library.works(
        series: series,
        limit: 200,
        cursor: cursor,
      );
      works.addAll(part.items);
      cursor = part.next;
    } while (cursor != null);
    return works;
  }
}

/// When the app last looked. It reads that again after every look.
final FutureProvider<LastLook?> lastLookProvider =
    FutureProvider.autoDispose<LastLook?>(
      (ref) => NewChapters.read(ref.watch(screenSettingsStoreProvider)),
    );

/// Looks for new chapters when the app opens, and plans the looks in the
/// background.
final lookingForNewProvider = Provider<void>((ref) {
  if (ref.watch(connectionProvider)?.profileId == null) return;
  final downloads = ref.watch(downloadRepositoryProvider);
  final limit = ref.watch(
    downloadSettingsProvider.select((settings) => settings.value?.newChapters),
  );
  if (downloads == null || limit == null) return;
  final store = ref.watch(screenSettingsStoreProvider);
  final library = ref.watch(libraryRepositoryProvider);
  final connection = ref.watch(connectionProvider)!;
  Future<void> look() async {
    if (limit == 0) {
      await downloads.planLook(isOn: false);
      return await NewChapters.forget(store);
    }
    await downloads.planLook(isOn: true);
    try {
      await NewChapters(store, library).look(
        connection,
        add: downloads.add,
        isInBackground: false,
        limit: limit,
      );
    } finally {
      if (ref.mounted) ref.invalidate(lastLookProvider);
    }
  }

  // Without the server the next look comes in the background.
  look().ignore();
});
