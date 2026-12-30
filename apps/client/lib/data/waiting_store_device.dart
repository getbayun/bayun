// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';
import 'dart:io';

import 'package:bayun/data/database/database.dart';
import 'package:bayun/data/waiting_store.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';

WaitingStore openWaitingStore() => DatabaseWaitingStore(
  AppDatabase(
    LazyDatabase(() async {
      final folder = await getApplicationSupportDirectory();
      return NativeDatabase.createInBackground(
        File('${folder.path}/bayun.sqlite'),
        setup: (database) => database
          ..execute('PRAGMA journal_mode = WAL')
          // Work in the background will open the same file.
          ..execute('PRAGMA busy_timeout = 5000'),
      );
    }),
  ),
);

/// Keeps it in the database of the app, so that it outlives the app.
class DatabaseWaitingStore implements WaitingStore {
  const new(this._database);

  final AppDatabase _database;

  $WaitingTable get _waiting => _database.waiting;

  @override
  Future<void> add(
    WaitingOwner owner,
    WaitingKind kind,
    String rendition,
    Map<String, Object?> body,
  ) => _database.transaction(() async {
    if (kind != WaitingKind.session) {
      await (_database.delete(_waiting)..where(
            (row) =>
                _isOwn(row, owner) &
                row.kind.equals(WaitingKind.place.name) &
                row.rendition.equals(rendition),
          ))
          .go();
    }
    await _database
        .into(_waiting)
        .insert(
          WaitingCompanion.insert(
            server: owner.server,
            profile: owner.profile,
            kind: kind.name,
            rendition: rendition,
            body: jsonEncode(body),
          ),
        );
  });

  @override
  Future<WaitingReport?> next(WaitingOwner owner) => _one(
    _database.select(_waiting)
      ..where((row) => _isOwn(row, owner))
      ..orderBy([(row) => OrderingTerm.asc(row.id)]),
  );

  @override
  Future<WaitingReport?> place(WaitingOwner owner, String rendition) => _one(
    _database.select(_waiting)
      ..where(
        (row) =>
            _isOwn(row, owner) &
            row.kind.equals(WaitingKind.session.name).not() &
            row.rendition.equals(rendition),
      )
      ..orderBy([(row) => OrderingTerm.desc(row.id)]),
  );

  @override
  Future<void> remove(int id) async {
    await (_database.delete(_waiting)..where((row) => row.id.equals(id))).go();
  }

  @override
  Future<bool> hasAny(String server) async {
    final query = _database.select(_waiting)
      ..where((row) => row.server.equals(server))
      ..limit(1);
    return await query.getSingleOrNull() != null;
  }

  @override
  Future<void> clear(String server) async {
    final query = _database.delete(_waiting)
      ..where((row) => row.server.equals(server));
    await query.go();
  }

  @override
  Future<void> close() => _database.close();

  static Expression<bool> _isOwn($WaitingTable row, WaitingOwner owner) =>
      row.server.equals(owner.server) & row.profile.equals(owner.profile);

  static Future<WaitingReport?> _one(
    SimpleSelectStatement<$WaitingTable, WaitingRow> query,
  ) async {
    final row = await (query..limit(1)).getSingleOrNull();
    return row == null
        ? null
        : WaitingReport(
            id: row.id,
            kind: WaitingKind.values.byName(row.kind),
            rendition: row.rendition,
            body: jsonDecode(row.body) as Map<String, Object?>,
          );
  }
}
