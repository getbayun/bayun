// SPDX-License-Identifier: MPL-2.0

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

/// The database of the app on a device (ADR-0098). After a change of a table
/// raise [schemaVersion] and run `dart run drift_dev make-migrations`.
@DriftDatabase(tables: [Waiting])
class AppDatabase extends _$AppDatabase {
  new(super.e);

  @override
  int get schemaVersion => 1;
}
