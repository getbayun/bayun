// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/database/database.dart';
import 'package:drift/drift.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';
import 'generated/schema_v1.dart' as v1;
import 'generated/schema_v2.dart' as v2;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final verifier = SchemaVerifier(GeneratedHelper());

  const versions = GeneratedHelper.versions;
  for (final (i, from) in versions.indexed) {
    for (final to in versions.skip(i + 1)) {
      test('the tables of version $from become those of $to', () async {
        final schema = await verifier.schemaAt(from);
        final database = AppDatabase(schema.newConnection());
        await verifier.migrateAndValidate(database, to);
        await database.close();
      });
    }
  }

  test('what waits for the server stays after the update to 2', () async {
    await verifier.testWithDataIntegrity(
      oldVersion: 1,
      newVersion: 2,
      createOld: v1.DatabaseAtV1.new,
      createNew: v2.DatabaseAtV2.new,
      openTestedDatabase: AppDatabase.new,
      createItems: (batch, old) => batch.insert(
        old.waiting,
        const v1.WaitingData(
          id: 5,
          server: 'https://bayun.example.org',
          profile: '1',
          kind: 'place',
          rendition: '12',
          body: '{}',
        ),
      ),
      validateItems: (database) async {
        final waiting = await database.select(database.waiting).getSingle();
        expect(waiting.id, 5);
        expect(waiting.rendition, '12');
      },
    );
  });
}
