// SPDX-License-Identifier: MPL-2.0

import 'dart:io';

import 'package:bayun/data/database/database.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';

/// The only one of this isolate. Work in the background has its own and opens
/// the same file.
final appDatabase = AppDatabase(
  LazyDatabase(() async {
    final folder = await getApplicationSupportDirectory();
    return NativeDatabase.createInBackground(
      File('${folder.path}/bayun.sqlite'),
      setup: (database) => database
        ..execute('PRAGMA journal_mode = WAL')
        ..execute('PRAGMA busy_timeout = 5000'),
    );
  }),
);
