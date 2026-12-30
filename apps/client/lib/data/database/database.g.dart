// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class $WaitingTable extends Waiting with TableInfo<$WaitingTable, WaitingRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WaitingTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _serverMeta = const VerificationMeta('server');
  @override
  late final GeneratedColumn<String> server = GeneratedColumn<String>(
    'server',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _profileMeta = const VerificationMeta(
    'profile',
  );
  @override
  late final GeneratedColumn<String> profile = GeneratedColumn<String>(
    'profile',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _renditionMeta = const VerificationMeta(
    'rendition',
  );
  @override
  late final GeneratedColumn<String> rendition = GeneratedColumn<String>(
    'rendition',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  @override
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    server,
    profile,
    kind,
    rendition,
    body,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'waiting';
  @override
  VerificationContext validateIntegrity(
    Insertable<WaitingRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('server')) {
      context.handle(
        _serverMeta,
        server.isAcceptableOrUnknown(data['server']!, _serverMeta),
      );
    } else if (isInserting) {
      context.missing(_serverMeta);
    }
    if (data.containsKey('profile')) {
      context.handle(
        _profileMeta,
        profile.isAcceptableOrUnknown(data['profile']!, _profileMeta),
      );
    } else if (isInserting) {
      context.missing(_profileMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('rendition')) {
      context.handle(
        _renditionMeta,
        rendition.isAcceptableOrUnknown(data['rendition']!, _renditionMeta),
      );
    } else if (isInserting) {
      context.missing(_renditionMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  WaitingRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WaitingRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      server: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}server'],
      )!,
      profile: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}profile'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      rendition: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}rendition'],
      )!,
      body: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}body'],
      )!,
    );
  }

  @override
  $WaitingTable createAlias(String alias) {
    return $WaitingTable(attachedDatabase, alias);
  }
}

class WaitingRow extends DataClass implements Insertable<WaitingRow> {
  final int id;
  final String server;
  final String profile;
  final String kind;
  final String rendition;

  /// JSON for the server. Times stay text, because drift would keep only whole
  /// seconds.
  final String body;
  const WaitingRow({
    required this.id,
    required this.server,
    required this.profile,
    required this.kind,
    required this.rendition,
    required this.body,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['server'] = Variable<String>(server);
    map['profile'] = Variable<String>(profile);
    map['kind'] = Variable<String>(kind);
    map['rendition'] = Variable<String>(rendition);
    map['body'] = Variable<String>(body);
    return map;
  }

  WaitingCompanion toCompanion(bool nullToAbsent) {
    return WaitingCompanion(
      id: Value(id),
      server: Value(server),
      profile: Value(profile),
      kind: Value(kind),
      rendition: Value(rendition),
      body: Value(body),
    );
  }

  factory WaitingRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WaitingRow(
      id: serializer.fromJson<int>(json['id']),
      server: serializer.fromJson<String>(json['server']),
      profile: serializer.fromJson<String>(json['profile']),
      kind: serializer.fromJson<String>(json['kind']),
      rendition: serializer.fromJson<String>(json['rendition']),
      body: serializer.fromJson<String>(json['body']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'server': serializer.toJson<String>(server),
      'profile': serializer.toJson<String>(profile),
      'kind': serializer.toJson<String>(kind),
      'rendition': serializer.toJson<String>(rendition),
      'body': serializer.toJson<String>(body),
    };
  }

  WaitingRow copyWith({
    int? id,
    String? server,
    String? profile,
    String? kind,
    String? rendition,
    String? body,
  }) => WaitingRow(
    id: id ?? this.id,
    server: server ?? this.server,
    profile: profile ?? this.profile,
    kind: kind ?? this.kind,
    rendition: rendition ?? this.rendition,
    body: body ?? this.body,
  );
  WaitingRow copyWithCompanion(WaitingCompanion data) {
    return WaitingRow(
      id: data.id.present ? data.id.value : this.id,
      server: data.server.present ? data.server.value : this.server,
      profile: data.profile.present ? data.profile.value : this.profile,
      kind: data.kind.present ? data.kind.value : this.kind,
      rendition: data.rendition.present ? data.rendition.value : this.rendition,
      body: data.body.present ? data.body.value : this.body,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WaitingRow(')
          ..write('id: $id, ')
          ..write('server: $server, ')
          ..write('profile: $profile, ')
          ..write('kind: $kind, ')
          ..write('rendition: $rendition, ')
          ..write('body: $body')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, server, profile, kind, rendition, body);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WaitingRow &&
          other.id == this.id &&
          other.server == this.server &&
          other.profile == this.profile &&
          other.kind == this.kind &&
          other.rendition == this.rendition &&
          other.body == this.body);
}

class WaitingCompanion extends UpdateCompanion<WaitingRow> {
  final Value<int> id;
  final Value<String> server;
  final Value<String> profile;
  final Value<String> kind;
  final Value<String> rendition;
  final Value<String> body;
  const WaitingCompanion({
    this.id = const Value.absent(),
    this.server = const Value.absent(),
    this.profile = const Value.absent(),
    this.kind = const Value.absent(),
    this.rendition = const Value.absent(),
    this.body = const Value.absent(),
  });
  WaitingCompanion.insert({
    this.id = const Value.absent(),
    required String server,
    required String profile,
    required String kind,
    required String rendition,
    required String body,
  }) : server = Value(server),
       profile = Value(profile),
       kind = Value(kind),
       rendition = Value(rendition),
       body = Value(body);
  static Insertable<WaitingRow> custom({
    Expression<int>? id,
    Expression<String>? server,
    Expression<String>? profile,
    Expression<String>? kind,
    Expression<String>? rendition,
    Expression<String>? body,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (server != null) 'server': server,
      if (profile != null) 'profile': profile,
      if (kind != null) 'kind': kind,
      if (rendition != null) 'rendition': rendition,
      if (body != null) 'body': body,
    });
  }

  WaitingCompanion copyWith({
    Value<int>? id,
    Value<String>? server,
    Value<String>? profile,
    Value<String>? kind,
    Value<String>? rendition,
    Value<String>? body,
  }) {
    return WaitingCompanion(
      id: id ?? this.id,
      server: server ?? this.server,
      profile: profile ?? this.profile,
      kind: kind ?? this.kind,
      rendition: rendition ?? this.rendition,
      body: body ?? this.body,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (server.present) {
      map['server'] = Variable<String>(server.value);
    }
    if (profile.present) {
      map['profile'] = Variable<String>(profile.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (rendition.present) {
      map['rendition'] = Variable<String>(rendition.value);
    }
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WaitingCompanion(')
          ..write('id: $id, ')
          ..write('server: $server, ')
          ..write('profile: $profile, ')
          ..write('kind: $kind, ')
          ..write('rendition: $rendition, ')
          ..write('body: $body')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $WaitingTable waiting = $WaitingTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [waiting];
}

typedef $$WaitingTableCreateCompanionBuilder = WaitingCompanion Function({
  Value<int> id,
  required String server,
  required String profile,
  required String kind,
  required String rendition,
  required String body,
});
typedef $$WaitingTableUpdateCompanionBuilder = WaitingCompanion Function({
  Value<int> id,
  Value<String> server,
  Value<String> profile,
  Value<String> kind,
  Value<String> rendition,
  Value<String> body,
});

class $$WaitingTableFilterComposer
    extends Composer<_$AppDatabase, $WaitingTable> {
  $$WaitingTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get server => $composableBuilder(
    column: $table.server,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get profile => $composableBuilder(
    column: $table.profile,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get rendition => $composableBuilder(
    column: $table.rendition,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnFilters(column),
  );
}

class $$WaitingTableOrderingComposer
    extends Composer<_$AppDatabase, $WaitingTable> {
  $$WaitingTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get server => $composableBuilder(
    column: $table.server,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get profile => $composableBuilder(
    column: $table.profile,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get rendition => $composableBuilder(
    column: $table.rendition,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$WaitingTableAnnotationComposer
    extends Composer<_$AppDatabase, $WaitingTable> {
  $$WaitingTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get server =>
      $composableBuilder(column: $table.server, builder: (column) => column);

  GeneratedColumn<String> get profile =>
      $composableBuilder(column: $table.profile, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get rendition =>
      $composableBuilder(column: $table.rendition, builder: (column) => column);

  GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);
}

class $$WaitingTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $WaitingTable,
          WaitingRow,
          $$WaitingTableFilterComposer,
          $$WaitingTableOrderingComposer,
          $$WaitingTableAnnotationComposer,
          $$WaitingTableCreateCompanionBuilder,
          $$WaitingTableUpdateCompanionBuilder,
          (
            WaitingRow,
            BaseReferences<_$AppDatabase, $WaitingTable, WaitingRow>,
          ),
          WaitingRow,
          PrefetchHooks Function()
        > {
  $$WaitingTableTableManager(_$AppDatabase db, $WaitingTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WaitingTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WaitingTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WaitingTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> server = const Value.absent(),
                Value<String> profile = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String> rendition = const Value.absent(),
                Value<String> body = const Value.absent(),
              }) => WaitingCompanion(
                id: id,
                server: server,
                profile: profile,
                kind: kind,
                rendition: rendition,
                body: body,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String server,
                required String profile,
                required String kind,
                required String rendition,
                required String body,
              }) => WaitingCompanion.insert(
                id: id,
                server: server,
                profile: profile,
                kind: kind,
                rendition: rendition,
                body: body,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$WaitingTable, WaitingRow>(table),
                  BaseReferences<_$AppDatabase, $WaitingTable, WaitingRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$WaitingTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $WaitingTable,
      WaitingRow,
      $$WaitingTableFilterComposer,
      $$WaitingTableOrderingComposer,
      $$WaitingTableAnnotationComposer,
      $$WaitingTableCreateCompanionBuilder,
      $$WaitingTableUpdateCompanionBuilder,
      (WaitingRow, BaseReferences<_$AppDatabase, $WaitingTable, WaitingRow>),
      WaitingRow,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$WaitingTableTableManager get waiting =>
      $$WaitingTableTableManager(_db, _db.waiting);
}
