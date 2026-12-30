// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/database/database.steps.dart';
import 'package:drift/drift.dart';

part 'database.g.dart';

/// What the server doesn't know yet, in the order in which it happened.
@DataClassName('WaitingRow')
class Waiting extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get server => text()();
  TextColumn get profile => text()();
  TextColumn get kind => text()();
  TextColumn get rendition => text()();

  /// JSON for the server. Times stay text, because drift would keep only whole
  /// seconds.
  TextColumn get body => text()();
}

/// The comics that a profile has or wants on this device (ADR-0097).
@DataClassName('DownloadRow')
class Downloads extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get server => text()();
  TextColumn get profile => text()();
  TextColumn get rendition => text()();

  /// The folder of its files. Profiles that download the same rendition share
  /// it.
  TextColumn get folder => text()();

  /// The lowest one is downloaded first.
  IntColumn get position => integer()();
  TextColumn get state => text()();

  /// The thumbnails come after the pages and have their own state (ADR-0099).
  TextColumn get thumbnails => text()();

  /// Why it stopped.
  TextColumn get problem => text().nullable()();

  /// What the server said about it, as JSON. The reader needs it without a
  /// network.
  TextColumn get workJson => text()();
  TextColumn get renditionJson => text()();

  /// How much its files take, when it is ready.
  IntColumn get bytes => integer().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {server, profile, rendition},
  ];
}

/// The database of the app on a device (ADR-0098). After a change of a table
/// raise [schemaVersion] and run `dart run drift_dev make-migrations`.
@DriftDatabase(tables: [Waiting, Downloads])
class AppDatabase extends _$AppDatabase {
  new(super.e);

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: stepByStep(
      from1To2: (migrator, schema) => migrator.createTable(schema.downloads),
    ),
  );
}
