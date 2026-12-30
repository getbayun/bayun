// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:api_client/models.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:bayun/data/comics.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/database/open_database.dart';
import 'package:bayun/data/download_queue.dart';
import 'package:bayun/data/download_settings.dart';
import 'package:bayun/data/download_wait.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/screen_settings.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jni/jni.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

DownloadRepository? openDownloads(Ref ref) {
  final downloads = DeviceDownloads(ref);
  ref.onDispose(downloads.close);
  return downloads;
}

/// Names the queue and its tasks for the downloader.
const _group = 'downloads';

/// Whether the first download has asked for notifications. Android itself
/// doesn't tell that from a refusal.
const _hasAsked = 'downloads_asked_for_notifications';

/// In the private folder of the app.
const _folder = 'downloads';

Future<DownloadQueue> _openQueue() async {
  final support = await getApplicationSupportDirectory();
  return DownloadQueue(appDatabase, Directory('${support.path}/$_folder'));
}

/// One task of the downloader stands for the whole queue. [_QueueHandler] hands
/// out the files, also when the app is closed. Pausing, cancelling and the
/// order are only changes in the database.
class DeviceDownloads implements DownloadRepository {
  new(this._ref);

  final Ref _ref;
  final _changes = StreamController<void>.broadcast();
  final Future<DownloadQueue> _queue = _openQueue();
  Future<void>? _prepared;

  /// Ends when every start so far is done.
  Future<void> _started = Future.value();

  @override
  Stream<void> get changes => _changes.stream;

  void close() => unawaited(_changes.close());

  Connection get _connection => _ref.read(connectionProvider)!;
  String get _server => _connection.server.toString();
  String get _profile => _connection.profileId!;

  @override
  Future<List<Download>> all() async =>
      await (await _queue).all(_server, _profile);

  @override
  Future<bool> hasAny(String server) async =>
      await (await _queue).hasAny(server);

  @override
  Future<DownloadedCopy?> copy(String work) async =>
      await (await _queue).copy(_server, _profile, work);

  @override
  Future<void> remember(FullRendition rendition) async {
    // The reader can close because someone signs out.
    final connection = _ref.read(connectionProvider);
    final profile = connection?.profileId;
    if (profile == null) return;
    final server = connection!.server.toString();
    await (await _queue).remember(server, profile, rendition);
  }

  @override
  int? freeBytes() => Platform.isAndroid ? _freeBytes() : null;

  @override
  Future<void> add(String work) => _change((queue) async {
    await _add(queue, work);
    // Without the permission downloads work, but only the app shows them.
    final permissions = FileDownloader().permissions;
    const notifications = PermissionType.notifications;
    final settings = SharedPreferencesAsync();
    if (await settings.getBool(_hasAsked) != true &&
        await permissions.status(notifications) != PermissionStatus.granted) {
      await settings.setBool(_hasAsked, true);
      unawaited(permissions.request(notifications));
    }
  });

  /// Says which work it was, with its place in the series.
  Future<FullWork> _add(DownloadQueue queue, String id) async {
    final (server, profile) = (_server, _profile);
    final (:work, :rendition) = await _ref
        .read(comicRepositoryProvider)
        .open(id);
    await queue.add(
      server: server,
      profile: profile,
      work: work,
      rendition: rendition,
    );
    return work;
  }

  @override
  Future<void> addNext(FullWork work, int count) async {
    var last = work;
    for (var i = 0; i < count; i++) {
      final next = last.series.firstOrNull?.next;
      if (next == null) return;
      // Each one starts at once, so that a lost connection stops only the rest.
      await _change((queue) async => last = await _add(queue, next.id));
    }
  }

  @override
  Future<void> pauseAll() => _change((queue) => queue.pause(_server, _profile));

  @override
  Future<void> resumeAll() =>
      _change((queue) => queue.resume(_server, _profile));

  @override
  Future<void> pause(int id) =>
      _change((queue) => queue.pause(_server, _profile, id: id));

  @override
  Future<void> resume(int id) =>
      _change((queue) => queue.resume(_server, _profile, id: id));

  @override
  Future<void> moveToFront(int id) => _change((queue) => queue.moveToFront(id));

  @override
  Future<void> remove(int id) => _change((queue) => queue.remove(id));

  @override
  Future<void> start() {
    // One after another, so that two don't both find that nothing runs.
    final before = _started;
    final now = () async {
      await before;
      await _start();
    }();
    _started = now.onError((_, _) {});
    return now;
  }

  Future<void> _start() async {
    await (_prepared ??= _prepare());
    final connection = _ref.read(connectionProvider);
    if (connection == null) return;
    final queue = await _queue;
    if (!await queue.hasWaiting(connection.server.toString())) return;
    final running = await FileDownloader().allTasks(group: _group);
    if (running.any((task) => task is LogicalTask)) return;
    await FileDownloader().enqueue(
      LogicalTask(protocol: _group, group: _group, priority: 0),
    );
  }

  @override
  DeviceNetwork network() {
    // Only Android waits for a network.
    if (!Platform.isAndroid) return DeviceNetwork.wifi;
    final name = _thisDevice(
      (type) => type
          .staticMethodId('network', '()Ljava/lang/String;')(
            type,
            JString.type,
            [],
          )
          .toDartString(releaseOriginal: true),
    );
    return DeviceNetwork.values.byName(name);
  }

  @override
  Future<void> restart() async {
    await FileDownloader().cancelAll(group: _group);
    await start();
  }

  @override
  Future<void> clear(String server) async {
    final queue = await _queue;
    // Without its rows nothing can start the queue again meanwhile.
    await queue.clear(server);
    await FileDownloader().cancelAll(group: _group);
    // A file that came between the two.
    await queue.sweep();
    _tell();
  }

  Future<void> _change(Future<void> Function(DownloadQueue queue) what) async {
    await what(await _queue);
    _tell();
    await start();
  }

  void _tell() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> _prepare() async {
    await FileDownloader().configure(
      globalConfig: (Config.checkAvailableSpace, 500),
    );
    FileDownloader().configureNotificationForGroup(
      _group,
      // Android lets a download run as long as it needs only when it is shown.
      running: const TaskNotification('Bayun', ''),
    );
    FileDownloader().registerCallbacks(
      group: _group,
      taskStatusCallback: (update) {
        _tell();
        // Something could have come to the queue just when it ended.
        if (update.task is LogicalTask && update.status.isFinalState) {
          unawaited(start());
        }
      },
    );
    await FileDownloader().registerLogicalTaskHandler(
      protocol: _group,
      factory: queueHandler,
      registerPlugins: true,
    );
    // After a forced stop the package still counts the task as running, but
    // nothing wakes it. A new one goes on from the files that are here, and at
    // most a few pages come again.
    await FileDownloader().cancelAll(group: _group);
    await (await _queue).retryThumbnails();
    // The queue is in our database, so the package doesn't have to keep one.
    await FileDownloader().start(
      doTrackTasks: false,
      doRescheduleKilledTasks: false,
    );
  }
}

@pragma('vm:entry-point')
LogicalTaskHandler queueHandler() => _QueueHandler();

/// Runs without the app, so it reads everything from the device each time.
class _QueueHandler extends LogicalTaskHandler {
  @override
  Future<LogicalTaskResponse> onStart(LogicalTaskContext context) =>
      _next(context);

  @override
  Future<LogicalTaskResponse> onSubTaskStatusUpdate(
    LogicalTaskContext context,
    TaskStatusUpdate update,
  ) async {
    if (!update.status.isFinalState) return const LogicalTaskResponse();
    final problem = problemOf(update);
    if (problem != null) {
      await (await _openQueue()).failed(
        update.task.metaData,
        update.task.taskId,
        problem,
        answer: update.responseBody ?? update.exception?.description,
      );
    }
    return await _next(context, ended: update.task.taskId);
  }

  Future<LogicalTaskResponse> _next(
    LogicalTaskContext context, {
    String? ended,
  }) async {
    final active = {...context.activeSubTaskIds}..remove(ended);
    final settings = await readDownloadSettings(const ScreenSettingsStore());
    final queue = await _openQueue();
    final server = (await const ConnectionStore().read())?.server.toString();
    final parts = server == null
        ? const <DownloadPart>[]
        : await queue.next(
            server,
            active: active,
            count: settings.atOnce - active.length,
          );
    if (parts.isEmpty && active.isEmpty) {
      await queue.sweep();
      return LogicalTaskResponse.complete(context.task);
    }
    return LogicalTaskResponse(
      tasksToEnqueue: [
        for (final part in parts)
          LogicalSubTaskRequest(_task(server!, part, settings)),
      ],
    );
  }

  static DownloadTask _task(
    String server,
    DownloadPart part,
    DownloadSettings settings,
  ) => DownloadTask(
    taskId: part.id,
    url: '${part.address}',
    filename: part.name,
    directory: '$_folder/${part.folder}',
    baseDirectory: BaseDirectory.applicationSupport,
    group: _group,
    headers: {'X-Profile-Id': part.profile, ...ComicRepository.formats},
    // Which server the token has to belong to.
    metaData: server,
    requiresWiFi: settings.isWifiOnly,
    // The first priority, so that Android counts it as asked for by a person.
    priority: 0,
    retries: 2,
    options: TaskOptions(onTaskStart: addToken),
  );
}

/// What went wrong. `null` when nothing did, or when someone cancelled it.
@visibleForTesting
DownloadProblem? problemOf(TaskStatusUpdate update) => switch (update.status) {
  TaskStatus.notFound => DownloadProblem.notFound,
  TaskStatus.failed => switch (update.exception) {
    TaskFileSystemException(:final description)
        when description.startsWith('Insufficient space') =>
      DownloadProblem.noSpace,
    // Without a problem from Bayun, a proxy can be asking for a password.
    TaskHttpException(httpResponseCode: 401)
        when update.responseBody?.contains('/problems/') ?? false =>
      DownloadProblem.signedOut,
    TaskHttpException(httpResponseCode: 502 || 503 || 504) ||
    TaskConnectionException() ||
    // On Android also a connection that broke.
    TaskFileSystemException() => DownloadProblem.unreachable,
    _ => DownloadProblem.unknown,
  },
  _ => null,
};

/// Adds the token just before a download, so that the downloader never saves
/// it with the queue (ADR-0097).
@pragma('vm:entry-point')
Future<Task?> addToken(Task task) async {
  _attachPlugins();
  final connection = await const ConnectionStore().read();
  final token = connection?.token;
  // The device can be connected to another server by now, which must not get
  // here. Without the token the server refuses.
  if (token == null || connection!.server.toString() != task.metaData) {
    return null;
  }
  return task.copyWith(
    headers: {...task.headers, 'Authorization': 'Bearer $token'},
  );
}

/// Free space on the storage with the private folder of the app.
int _freeBytes() => using((arena) {
  final type = JClass.forName('android/os/StatFs')..releasedBy(arena);
  final path = '/data'.toJString()..releasedBy(arena);
  final storage = type.constructorId('(Ljava/lang/String;)V')(type, [path])
    ..releasedBy(arena);
  return type.instanceMethodId('getAvailableBytes', '()J')(
    storage,
    jlong.type,
    [],
  );
});

/// Calls `ThisDevice` in `BayunApplication.kt`.
T _thisDevice<T>(T Function(JClass type) call) {
  final type = JClass.forName('com/getbayun/app/ThisDevice');
  try {
    return call(type);
  } finally {
    type.release();
  }
}

/// In `BayunApplication.kt`.
@visibleForTesting
const backgroundPlugins = 'com/getbayun/app/BackgroundPlugins';

/// The downloader calls [addToken] in an engine without plugins, but the token
/// is in one of them.
void _attachPlugins() {
  if (!Platform.isAndroid) return;
  final bridge = JClass.forName(backgroundPlugins);
  final attach = bridge.staticMethodId('attach', '(J)V');
  attach(bridge, jvoid.type, [PlatformDispatcher.instance.engineId]);
  bridge.release();
}
