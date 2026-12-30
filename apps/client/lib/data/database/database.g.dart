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

class $DownloadsTable extends Downloads
    with TableInfo<$DownloadsTable, DownloadRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DownloadsTable(this.attachedDatabase, [this._alias]);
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
  static const VerificationMeta _folderMeta = const VerificationMeta('folder');
  @override
  late final GeneratedColumn<String> folder = GeneratedColumn<String>(
    'folder',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  @override
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
    'state',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _thumbnailsMeta = const VerificationMeta(
    'thumbnails',
  );
  @override
  late final GeneratedColumn<String> thumbnails = GeneratedColumn<String>(
    'thumbnails',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _problemMeta = const VerificationMeta(
    'problem',
  );
  @override
  late final GeneratedColumn<String> problem = GeneratedColumn<String>(
    'problem',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _workJsonMeta = const VerificationMeta(
    'workJson',
  );
  @override
  late final GeneratedColumn<String> workJson = GeneratedColumn<String>(
    'work_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _renditionJsonMeta = const VerificationMeta(
    'renditionJson',
  );
  @override
  late final GeneratedColumn<String> renditionJson = GeneratedColumn<String>(
    'rendition_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bytesMeta = const VerificationMeta('bytes');
  @override
  late final GeneratedColumn<int> bytes = GeneratedColumn<int>(
    'bytes',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    server,
    profile,
    rendition,
    folder,
    position,
    state,
    thumbnails,
    problem,
    workJson,
    renditionJson,
    bytes,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'downloads';
  @override
  VerificationContext validateIntegrity(
    Insertable<DownloadRow> instance, {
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
    if (data.containsKey('rendition')) {
      context.handle(
        _renditionMeta,
        rendition.isAcceptableOrUnknown(data['rendition']!, _renditionMeta),
      );
    } else if (isInserting) {
      context.missing(_renditionMeta);
    }
    if (data.containsKey('folder')) {
      context.handle(
        _folderMeta,
        folder.isAcceptableOrUnknown(data['folder']!, _folderMeta),
      );
    } else if (isInserting) {
      context.missing(_folderMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('thumbnails')) {
      context.handle(
        _thumbnailsMeta,
        thumbnails.isAcceptableOrUnknown(data['thumbnails']!, _thumbnailsMeta),
      );
    } else if (isInserting) {
      context.missing(_thumbnailsMeta);
    }
    if (data.containsKey('problem')) {
      context.handle(
        _problemMeta,
        problem.isAcceptableOrUnknown(data['problem']!, _problemMeta),
      );
    }
    if (data.containsKey('work_json')) {
      context.handle(
        _workJsonMeta,
        workJson.isAcceptableOrUnknown(data['work_json']!, _workJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_workJsonMeta);
    }
    if (data.containsKey('rendition_json')) {
      context.handle(
        _renditionJsonMeta,
        renditionJson.isAcceptableOrUnknown(
          data['rendition_json']!,
          _renditionJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_renditionJsonMeta);
    }
    if (data.containsKey('bytes')) {
      context.handle(
        _bytesMeta,
        bytes.isAcceptableOrUnknown(data['bytes']!, _bytesMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {server, profile, rendition},
  ];
  @override
  DownloadRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DownloadRow(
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
      rendition: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}rendition'],
      )!,
      folder: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}folder'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      state: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}state'],
      )!,
      thumbnails: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}thumbnails'],
      )!,
      problem: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}problem'],
      ),
      workJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}work_json'],
      )!,
      renditionJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}rendition_json'],
      )!,
      bytes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}bytes'],
      ),
    );
  }

  @override
  $DownloadsTable createAlias(String alias) {
    return $DownloadsTable(attachedDatabase, alias);
  }
}

class DownloadRow extends DataClass implements Insertable<DownloadRow> {
  final int id;
  final String server;
  final String profile;
  final String rendition;

  /// The folder of its files. Profiles that download the same rendition share
  /// it.
  final String folder;

  /// The lowest one is downloaded first.
  final int position;
  final String state;

  /// The thumbnails come after the pages and have their own state (ADR-0099).
  final String thumbnails;

  /// Why it stopped.
  final String? problem;

  /// What the server said about it, as JSON. The reader needs it without a
  /// network.
  final String workJson;
  final String renditionJson;

  /// How much its files take, when it is ready.
  final int? bytes;
  const DownloadRow({
    required this.id,
    required this.server,
    required this.profile,
    required this.rendition,
    required this.folder,
    required this.position,
    required this.state,
    required this.thumbnails,
    this.problem,
    required this.workJson,
    required this.renditionJson,
    this.bytes,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['server'] = Variable<String>(server);
    map['profile'] = Variable<String>(profile);
    map['rendition'] = Variable<String>(rendition);
    map['folder'] = Variable<String>(folder);
    map['position'] = Variable<int>(position);
    map['state'] = Variable<String>(state);
    map['thumbnails'] = Variable<String>(thumbnails);
    if (!nullToAbsent || problem != null) {
      map['problem'] = Variable<String>(problem);
    }
    map['work_json'] = Variable<String>(workJson);
    map['rendition_json'] = Variable<String>(renditionJson);
    if (!nullToAbsent || bytes != null) {
      map['bytes'] = Variable<int>(bytes);
    }
    return map;
  }

  DownloadsCompanion toCompanion(bool nullToAbsent) {
    return DownloadsCompanion(
      id: Value(id),
      server: Value(server),
      profile: Value(profile),
      rendition: Value(rendition),
      folder: Value(folder),
      position: Value(position),
      state: Value(state),
      thumbnails: Value(thumbnails),
      problem: problem == null && nullToAbsent
          ? const Value.absent()
          : Value(problem),
      workJson: Value(workJson),
      renditionJson: Value(renditionJson),
      bytes: bytes == null && nullToAbsent
          ? const Value.absent()
          : Value(bytes),
    );
  }

  factory DownloadRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DownloadRow(
      id: serializer.fromJson<int>(json['id']),
      server: serializer.fromJson<String>(json['server']),
      profile: serializer.fromJson<String>(json['profile']),
      rendition: serializer.fromJson<String>(json['rendition']),
      folder: serializer.fromJson<String>(json['folder']),
      position: serializer.fromJson<int>(json['position']),
      state: serializer.fromJson<String>(json['state']),
      thumbnails: serializer.fromJson<String>(json['thumbnails']),
      problem: serializer.fromJson<String?>(json['problem']),
      workJson: serializer.fromJson<String>(json['workJson']),
      renditionJson: serializer.fromJson<String>(json['renditionJson']),
      bytes: serializer.fromJson<int?>(json['bytes']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'server': serializer.toJson<String>(server),
      'profile': serializer.toJson<String>(profile),
      'rendition': serializer.toJson<String>(rendition),
      'folder': serializer.toJson<String>(folder),
      'position': serializer.toJson<int>(position),
      'state': serializer.toJson<String>(state),
      'thumbnails': serializer.toJson<String>(thumbnails),
      'problem': serializer.toJson<String?>(problem),
      'workJson': serializer.toJson<String>(workJson),
      'renditionJson': serializer.toJson<String>(renditionJson),
      'bytes': serializer.toJson<int?>(bytes),
    };
  }

  DownloadRow copyWith({
    int? id,
    String? server,
    String? profile,
    String? rendition,
    String? folder,
    int? position,
    String? state,
    String? thumbnails,
    Value<String?> problem = const Value.absent(),
    String? workJson,
    String? renditionJson,
    Value<int?> bytes = const Value.absent(),
  }) => DownloadRow(
    id: id ?? this.id,
    server: server ?? this.server,
    profile: profile ?? this.profile,
    rendition: rendition ?? this.rendition,
    folder: folder ?? this.folder,
    position: position ?? this.position,
    state: state ?? this.state,
    thumbnails: thumbnails ?? this.thumbnails,
    problem: problem.present ? problem.value : this.problem,
    workJson: workJson ?? this.workJson,
    renditionJson: renditionJson ?? this.renditionJson,
    bytes: bytes.present ? bytes.value : this.bytes,
  );
  DownloadRow copyWithCompanion(DownloadsCompanion data) {
    return DownloadRow(
      id: data.id.present ? data.id.value : this.id,
      server: data.server.present ? data.server.value : this.server,
      profile: data.profile.present ? data.profile.value : this.profile,
      rendition: data.rendition.present ? data.rendition.value : this.rendition,
      folder: data.folder.present ? data.folder.value : this.folder,
      position: data.position.present ? data.position.value : this.position,
      state: data.state.present ? data.state.value : this.state,
      thumbnails: data.thumbnails.present
          ? data.thumbnails.value
          : this.thumbnails,
      problem: data.problem.present ? data.problem.value : this.problem,
      workJson: data.workJson.present ? data.workJson.value : this.workJson,
      renditionJson: data.renditionJson.present
          ? data.renditionJson.value
          : this.renditionJson,
      bytes: data.bytes.present ? data.bytes.value : this.bytes,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DownloadRow(')
          ..write('id: $id, ')
          ..write('server: $server, ')
          ..write('profile: $profile, ')
          ..write('rendition: $rendition, ')
          ..write('folder: $folder, ')
          ..write('position: $position, ')
          ..write('state: $state, ')
          ..write('thumbnails: $thumbnails, ')
          ..write('problem: $problem, ')
          ..write('workJson: $workJson, ')
          ..write('renditionJson: $renditionJson, ')
          ..write('bytes: $bytes')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    server,
    profile,
    rendition,
    folder,
    position,
    state,
    thumbnails,
    problem,
    workJson,
    renditionJson,
    bytes,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DownloadRow &&
          other.id == this.id &&
          other.server == this.server &&
          other.profile == this.profile &&
          other.rendition == this.rendition &&
          other.folder == this.folder &&
          other.position == this.position &&
          other.state == this.state &&
          other.thumbnails == this.thumbnails &&
          other.problem == this.problem &&
          other.workJson == this.workJson &&
          other.renditionJson == this.renditionJson &&
          other.bytes == this.bytes);
}

class DownloadsCompanion extends UpdateCompanion<DownloadRow> {
  final Value<int> id;
  final Value<String> server;
  final Value<String> profile;
  final Value<String> rendition;
  final Value<String> folder;
  final Value<int> position;
  final Value<String> state;
  final Value<String> thumbnails;
  final Value<String?> problem;
  final Value<String> workJson;
  final Value<String> renditionJson;
  final Value<int?> bytes;
  const DownloadsCompanion({
    this.id = const Value.absent(),
    this.server = const Value.absent(),
    this.profile = const Value.absent(),
    this.rendition = const Value.absent(),
    this.folder = const Value.absent(),
    this.position = const Value.absent(),
    this.state = const Value.absent(),
    this.thumbnails = const Value.absent(),
    this.problem = const Value.absent(),
    this.workJson = const Value.absent(),
    this.renditionJson = const Value.absent(),
    this.bytes = const Value.absent(),
  });
  DownloadsCompanion.insert({
    this.id = const Value.absent(),
    required String server,
    required String profile,
    required String rendition,
    required String folder,
    required int position,
    required String state,
    required String thumbnails,
    this.problem = const Value.absent(),
    required String workJson,
    required String renditionJson,
    this.bytes = const Value.absent(),
  }) : server = Value(server),
       profile = Value(profile),
       rendition = Value(rendition),
       folder = Value(folder),
       position = Value(position),
       state = Value(state),
       thumbnails = Value(thumbnails),
       workJson = Value(workJson),
       renditionJson = Value(renditionJson);
  static Insertable<DownloadRow> custom({
    Expression<int>? id,
    Expression<String>? server,
    Expression<String>? profile,
    Expression<String>? rendition,
    Expression<String>? folder,
    Expression<int>? position,
    Expression<String>? state,
    Expression<String>? thumbnails,
    Expression<String>? problem,
    Expression<String>? workJson,
    Expression<String>? renditionJson,
    Expression<int>? bytes,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (server != null) 'server': server,
      if (profile != null) 'profile': profile,
      if (rendition != null) 'rendition': rendition,
      if (folder != null) 'folder': folder,
      if (position != null) 'position': position,
      if (state != null) 'state': state,
      if (thumbnails != null) 'thumbnails': thumbnails,
      if (problem != null) 'problem': problem,
      if (workJson != null) 'work_json': workJson,
      if (renditionJson != null) 'rendition_json': renditionJson,
      if (bytes != null) 'bytes': bytes,
    });
  }

  DownloadsCompanion copyWith({
    Value<int>? id,
    Value<String>? server,
    Value<String>? profile,
    Value<String>? rendition,
    Value<String>? folder,
    Value<int>? position,
    Value<String>? state,
    Value<String>? thumbnails,
    Value<String?>? problem,
    Value<String>? workJson,
    Value<String>? renditionJson,
    Value<int?>? bytes,
  }) {
    return DownloadsCompanion(
      id: id ?? this.id,
      server: server ?? this.server,
      profile: profile ?? this.profile,
      rendition: rendition ?? this.rendition,
      folder: folder ?? this.folder,
      position: position ?? this.position,
      state: state ?? this.state,
      thumbnails: thumbnails ?? this.thumbnails,
      problem: problem ?? this.problem,
      workJson: workJson ?? this.workJson,
      renditionJson: renditionJson ?? this.renditionJson,
      bytes: bytes ?? this.bytes,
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
    if (rendition.present) {
      map['rendition'] = Variable<String>(rendition.value);
    }
    if (folder.present) {
      map['folder'] = Variable<String>(folder.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (thumbnails.present) {
      map['thumbnails'] = Variable<String>(thumbnails.value);
    }
    if (problem.present) {
      map['problem'] = Variable<String>(problem.value);
    }
    if (workJson.present) {
      map['work_json'] = Variable<String>(workJson.value);
    }
    if (renditionJson.present) {
      map['rendition_json'] = Variable<String>(renditionJson.value);
    }
    if (bytes.present) {
      map['bytes'] = Variable<int>(bytes.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DownloadsCompanion(')
          ..write('id: $id, ')
          ..write('server: $server, ')
          ..write('profile: $profile, ')
          ..write('rendition: $rendition, ')
          ..write('folder: $folder, ')
          ..write('position: $position, ')
          ..write('state: $state, ')
          ..write('thumbnails: $thumbnails, ')
          ..write('problem: $problem, ')
          ..write('workJson: $workJson, ')
          ..write('renditionJson: $renditionJson, ')
          ..write('bytes: $bytes')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $WaitingTable waiting = $WaitingTable(this);
  late final $DownloadsTable downloads = $DownloadsTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [waiting, downloads];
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
typedef $$DownloadsTableCreateCompanionBuilder = DownloadsCompanion Function({
  Value<int> id,
  required String server,
  required String profile,
  required String rendition,
  required String folder,
  required int position,
  required String state,
  required String thumbnails,
  Value<String?> problem,
  required String workJson,
  required String renditionJson,
  Value<int?> bytes,
});
typedef $$DownloadsTableUpdateCompanionBuilder = DownloadsCompanion Function({
  Value<int> id,
  Value<String> server,
  Value<String> profile,
  Value<String> rendition,
  Value<String> folder,
  Value<int> position,
  Value<String> state,
  Value<String> thumbnails,
  Value<String?> problem,
  Value<String> workJson,
  Value<String> renditionJson,
  Value<int?> bytes,
});

class $$DownloadsTableFilterComposer
    extends Composer<_$AppDatabase, $DownloadsTable> {
  $$DownloadsTableFilterComposer({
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

  ColumnFilters<String> get rendition => $composableBuilder(
    column: $table.rendition,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get folder => $composableBuilder(
    column: $table.folder,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get thumbnails => $composableBuilder(
    column: $table.thumbnails,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get problem => $composableBuilder(
    column: $table.problem,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get workJson => $composableBuilder(
    column: $table.workJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get renditionJson => $composableBuilder(
    column: $table.renditionJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get bytes => $composableBuilder(
    column: $table.bytes,
    builder: (column) => ColumnFilters(column),
  );
}

class $$DownloadsTableOrderingComposer
    extends Composer<_$AppDatabase, $DownloadsTable> {
  $$DownloadsTableOrderingComposer({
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

  ColumnOrderings<String> get rendition => $composableBuilder(
    column: $table.rendition,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get folder => $composableBuilder(
    column: $table.folder,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get thumbnails => $composableBuilder(
    column: $table.thumbnails,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get problem => $composableBuilder(
    column: $table.problem,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get workJson => $composableBuilder(
    column: $table.workJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get renditionJson => $composableBuilder(
    column: $table.renditionJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get bytes => $composableBuilder(
    column: $table.bytes,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$DownloadsTableAnnotationComposer
    extends Composer<_$AppDatabase, $DownloadsTable> {
  $$DownloadsTableAnnotationComposer({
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

  GeneratedColumn<String> get rendition =>
      $composableBuilder(column: $table.rendition, builder: (column) => column);

  GeneratedColumn<String> get folder =>
      $composableBuilder(column: $table.folder, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<String> get thumbnails => $composableBuilder(
    column: $table.thumbnails,
    builder: (column) => column,
  );

  GeneratedColumn<String> get problem =>
      $composableBuilder(column: $table.problem, builder: (column) => column);

  GeneratedColumn<String> get workJson =>
      $composableBuilder(column: $table.workJson, builder: (column) => column);

  GeneratedColumn<String> get renditionJson => $composableBuilder(
    column: $table.renditionJson,
    builder: (column) => column,
  );

  GeneratedColumn<int> get bytes =>
      $composableBuilder(column: $table.bytes, builder: (column) => column);
}

class $$DownloadsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $DownloadsTable,
          DownloadRow,
          $$DownloadsTableFilterComposer,
          $$DownloadsTableOrderingComposer,
          $$DownloadsTableAnnotationComposer,
          $$DownloadsTableCreateCompanionBuilder,
          $$DownloadsTableUpdateCompanionBuilder,
          (
            DownloadRow,
            BaseReferences<_$AppDatabase, $DownloadsTable, DownloadRow>,
          ),
          DownloadRow,
          PrefetchHooks Function()
        > {
  $$DownloadsTableTableManager(_$AppDatabase db, $DownloadsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DownloadsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DownloadsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DownloadsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> server = const Value.absent(),
                Value<String> profile = const Value.absent(),
                Value<String> rendition = const Value.absent(),
                Value<String> folder = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<String> thumbnails = const Value.absent(),
                Value<String?> problem = const Value.absent(),
                Value<String> workJson = const Value.absent(),
                Value<String> renditionJson = const Value.absent(),
                Value<int?> bytes = const Value.absent(),
              }) => DownloadsCompanion(
                id: id,
                server: server,
                profile: profile,
                rendition: rendition,
                folder: folder,
                position: position,
                state: state,
                thumbnails: thumbnails,
                problem: problem,
                workJson: workJson,
                renditionJson: renditionJson,
                bytes: bytes,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String server,
                required String profile,
                required String rendition,
                required String folder,
                required int position,
                required String state,
                required String thumbnails,
                Value<String?> problem = const Value.absent(),
                required String workJson,
                required String renditionJson,
                Value<int?> bytes = const Value.absent(),
              }) => DownloadsCompanion.insert(
                id: id,
                server: server,
                profile: profile,
                rendition: rendition,
                folder: folder,
                position: position,
                state: state,
                thumbnails: thumbnails,
                problem: problem,
                workJson: workJson,
                renditionJson: renditionJson,
                bytes: bytes,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DownloadsTable, DownloadRow>(table),
                  BaseReferences<_$AppDatabase, $DownloadsTable, DownloadRow>(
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

typedef $$DownloadsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $DownloadsTable,
      DownloadRow,
      $$DownloadsTableFilterComposer,
      $$DownloadsTableOrderingComposer,
      $$DownloadsTableAnnotationComposer,
      $$DownloadsTableCreateCompanionBuilder,
      $$DownloadsTableUpdateCompanionBuilder,
      (
        DownloadRow,
        BaseReferences<_$AppDatabase, $DownloadsTable, DownloadRow>,
      ),
      DownloadRow,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$WaitingTableTableManager get waiting =>
      $$WaitingTableTableManager(_db, _db.waiting);
  $$DownloadsTableTableManager get downloads =>
      $$DownloadsTableTableManager(_db, _db.downloads);
}
