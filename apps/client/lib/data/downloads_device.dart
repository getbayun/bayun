// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:io';
import 'dart:math';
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
import 'package:bayun/data/library.dart';
import 'package:bayun/data/new_chapters.dart';
import 'package:bayun/data/screen_settings.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jni/jni.dart';
import 'package:path_provider/path_provider.dart';
import 'package:purr/purr.dart';
import 'package:shared_preferences/shared_preferences.dart';

DownloadRepository? openDownloads(Ref ref) {
  final downloads = DeviceDownloads(ref);
  ref.onDispose(downloads.close);
  return downloads;
}

/// Names the queue and its tasks for the downloader.
const _group = 'downloads';

/// Names the looks for new chapters.
const _looks = 'new_chapters';

/// Whether the first download has asked for notifications. Android itself
/// doesn't tell that from a refusal.
const _hasAsked = 'downloads_asked_for_notifications';

/// In the private folder of the app.
const _folder = 'downloads';

Future<DownloadQueue> openQueue() async {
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
  final Future<DownloadQueue> _queue = openQueue();
  Future<void>? _prepared;

  /// Ends when every start so far is done.
  Future<void> _started = Future.value();

  @override
  Stream<void> get changes => _changes.stream;

  StreamSubscription<TransferState>? _transfers;

  /// The queue goes through it when this isn't `null` (ADR-0101).
  late final Future<QueueTransfer?> _transfer = () async {
    final transfer = _ref.read(queueTransferProvider);
    final canRun = transfer != null && (await Purr.support()).isSupported;
    return canRun ? transfer : null;
  }();

  void close() {
    unawaited(_transfers?.cancel());
    unawaited(_changes.close());
  }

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
  int? freeBytes() => Platform.isAndroid ? deviceFreeBytes() : null;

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
    final server = connection.server.toString();
    if (!await queue.hasWaiting(server)) {
      if (await _transfer != null) await _endPause(queue);
      return;
    }
    if (await _transfer case final transfer?) {
      return await _startTransfer(transfer);
    }
    // A look that has begun downloads everything that waits.
    final now = DateTime.now();
    for (final group in [_group, _looks]) {
      final tasks = await FileDownloader().allTasks(group: group);
      if (tasks.any((task) => task is LogicalTask && !_isPlanned(task, now))) {
        return;
      }
    }
    await FileDownloader().enqueue(
      LogicalTask(protocol: _group, group: _group, priority: 0),
    );
  }

  Future<void> _startTransfer(QueueTransfer transfer) async {
    final state = await Purr.state();
    // One that Android holds back after it has stopped it can start at once.
    final isHeldBack =
        state?.status == TransferStatus.waiting &&
        state?.reason == StopReason.system;
    if ((state?.isActive ?? false) && !isHeldBack) return;
    // What a person wants now goes before the work in the background.
    await _cancelLooks();
    final settings = await readDownloadSettings(const ScreenSettingsStore());
    await Purr.start(
      transfer.run,
      id: _group,
      notice: const TransferNotice(title: 'Bayun'),
      android: AndroidOptions(channelName: transfer.channelName()),
      isWifiOnly: settings.isWifiOnly,
    );
  }

  /// Takes the notification of a paused transfer away when its comic is gone.
  Future<void> _endPause(DownloadQueue queue) async {
    final state = await Purr.state();
    if (state?.status != TransferStatus.paused) return;
    final id = await SharedPreferencesAsync().getInt(transferPaused);
    if (id != null && await queue.paused(id) != null) return;
    await Purr.stop(_group);
  }

  void _follow(TransferState state) {
    _tell();
    // Something could have come to the queue, or gone on, just when it ended.
    final hasEnded =
        state.status == TransferStatus.finished ||
        state.status == TransferStatus.paused;
    if (hasEnded) unawaited(start());
  }

  /// Those that run. The planned ones stay.
  Future<void> _cancelLooks() async {
    final now = DateTime.now();
    await FileDownloader().cancelTasksWithIds([
      for (final task in await FileDownloader().allTasks(group: _looks))
        if (!_isPlanned(task, now)) task.taskId,
    ]);
  }

  @override
  Future<void> planLook({required bool isOn}) async {
    await (_prepared ??= _prepare());
    final now = DateTime.now();
    await FileDownloader().cancelTasksWithIds([
      for (final task in await FileDownloader().allTasks(group: _looks))
        if (_isPlanned(task, now)) task.taskId,
    ]);
    if (!isOn) return;
    // Nothing can be planned while the app is closed, so a week is planned now.
    for (var i = 1; i <= _looksAhead; i++) {
      await FileDownloader().enqueue(
        LogicalTask(
          protocol: _looks,
          group: _looks,
          options: TaskOptions(earliestStartTime: now.add(_betweenLooks * i)),
        ),
      );
    }
  }

  static bool _isPlanned(Task task, DateTime now) =>
      task.options?.earliestStartTime?.isAfter(now) ?? false;

  @override
  String? get maker {
    if (!Platform.isAndroid) return null;
    final name = _thisDevice(
      (type) => type
          .staticMethodId('maker', '()Ljava/lang/String;')(
            type,
            JString.type,
            [],
          )
          .toDartString(releaseOriginal: true),
    ).toLowerCase();
    return _makers.contains(name) ? name : null;
  }

  @override
  void openSystemSettings() {
    if (!Platform.isAndroid) return;
    _thisDevice<void>(
      (type) =>
          type.staticMethodId('openSettings', '()V')(type, jvoid.type, []),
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
    await _cancelQueue();
    await start();
  }

  @override
  Future<void> clear(String server) async {
    final queue = await _queue;
    // Without its rows nothing can start the queue again meanwhile.
    await queue.clear(server);
    await _cancelQueue();
    // A file that came between the two.
    await queue.sweep();
    _tell();
  }

  Future<void> _change(Future<void> Function(DownloadQueue queue) what) async {
    await what(await _queue);
    _tell();
    await start();
  }

  /// Completes when nothing is being downloaded.
  Future<void> _cancelQueue() async {
    if (await _transfer != null) await Purr.stop(_group);
    await _cancelTasks();
  }

  /// Without a pause. That comes only from the button in the notification.
  Future<void> _cancelTasks() async {
    final tasks = await FileDownloader().allTasks(group: _group);
    final preferences = SharedPreferencesAsync();
    await preferences.setStringList(_cancelled, [
      for (final task in tasks)
        if (task is LogicalTask) task.taskId,
      // Those before may not have ended yet.
      ...?(await preferences.getStringList(_cancelled))?.take(5),
    ]);
    await FileDownloader().cancelTasksWithIds([
      for (final task in tasks) task.taskId,
    ]);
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
      running: const TaskNotification('Bayun', '{progress}'),
      progressBar: true,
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
      protocol: _looks,
      factory: lookHandler,
      registerPlugins: true,
    );
    await FileDownloader().registerLogicalTaskHandler(
      protocol: _group,
      factory: queueHandler,
      registerPlugins: true,
    );
    // After a forced stop the package still counts the task as running, but
    // nothing wakes it. A new one goes on from the files that are here, and at
    // most a few pages come again.
    await _cancelTasks();
    // A look that was stopped that way would hold the queue for good.
    await _cancelLooks();
    final queue = await _queue;
    final server = _ref.read(connectionProvider)?.server.toString();
    // They would start the queue again that a person has paused.
    final isPaused = server != null && await queue.hasPaused(server);
    if (!isPaused) await queue.retryThumbnails();
    // The queue is in our database, so the package doesn't have to keep one.
    await FileDownloader().start(
      doTrackTasks: false,
      doRescheduleKilledTasks: false,
    );
    if (await _transfer != null) {
      _transfers = Purr.states.listen(_follow);
    }
  }
}

@pragma('vm:entry-point')
LogicalTaskHandler queueHandler() => _QueueHandler();

@pragma('vm:entry-point')
LogicalTaskHandler lookHandler() => _LookHandler();

const _betweenLooks = Duration(hours: 6);
const _looksAhead = 28;

/// When [_QueueHandler] last handed out files. Another one leaves them to it.
const _queueRanAt = 'downloads_ran_at';

/// When a transfer last asked for a file (ADR-0101).
const transferRanAt = 'downloads_transfer_ran_at';

/// The comic in the notification of a paused transfer.
const transferPaused = 'downloads_transfer_paused';

/// The queue tasks that the app itself cancelled last, to start new ones.
const _cancelled = 'downloads_cancelled';

/// Runs without the app, so it reads everything from the device each time.
class _QueueHandler extends LogicalTaskHandler {
  /// The first one, so that Android counts it as asked for by a person.
  int get _priority => 0;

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
      await (await openQueue()).failed(
        update.task.metaData,
        update.task.taskId,
        problem,
        answer: update.responseBody ?? update.exception?.description,
      );
    }
    return await _next(context, ended: update.task.taskId);
  }

  /// The button in the notification, which our text calls "Pause".
  @override
  Future<LogicalTaskResponse> onCancel(LogicalTaskContext context) async {
    final cancelled = await SharedPreferencesAsync().getStringList(_cancelled);
    final server = (await const ConnectionStore().read())?.server.toString();
    if (server != null &&
        !(cancelled?.contains(context.task.taskId) ?? false)) {
      await (await openQueue()).pauseServer(server);
    }
    return await super.onCancel(context);
  }

  Future<LogicalTaskResponse> _next(
    LogicalTaskContext context, {
    String? ended,
  }) async {
    final active = {...context.activeSubTaskIds}..remove(ended);
    final preferences = SharedPreferencesAsync();
    await preferences.setInt(_queueRanAt, _now());
    final settings = await readDownloadSettings(const ScreenSettingsStore());
    final queue = await openQueue();
    final server = (await const ConnectionStore().read())?.server.toString();
    final parts = server == null
        ? const <DownloadPart>[]
        : await queue.next(
            server,
            active: active,
            count: settings.atOnce - active.length,
          );
    if (parts.isEmpty && active.isEmpty) {
      await preferences.remove(_queueRanAt);
      await queue.sweep();
      return LogicalTaskResponse.complete(context.task);
    }
    // Pages only. The thumbnails come after them and are small.
    if (ended?.contains('.page-') ?? false) {
      context.state['done'] = (context.state['done'] as int? ?? 0) + 1;
    }
    final done = context.state['done'] as int? ?? 0;
    final left = await queue.pagesLeft(server!);
    return LogicalTaskResponse(
      // With 1 the package takes the whole queue for finished.
      progress: done + left == 0 ? null : min(done / (done + left), 0.99),
      tasksToEnqueue: [
        for (final part in parts)
          LogicalSubTaskRequest(
            _task(
              server,
              part,
              settings,
              // With priority 0 Android wants a notification from every file
              // within 10 seconds, or it says that the app doesn't respond.
              // After many quick pages the package is late with them, and a
              // thumbnail can take longer than that.
              priority: part.name.startsWith('small-') ? 5 : _priority,
            ),
          ),
      ],
    );
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch;
}

DownloadTask _task(
  String server,
  DownloadPart part,
  DownloadSettings settings, {
  required int priority,
}) => DownloadTask(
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
  priority: priority,
  retries: 2,
  options: TaskOptions(onTaskStart: addToken),
);

/// Looks for new chapters, also when the app is closed, and then downloads
/// what waits (ADR-0097).
class _LookHandler extends _QueueHandler {
  /// Android starts every look that is overdue at once, for example after the
  /// device was off. Two would download the same files and stop each other.
  static bool _isLooking = false;

  /// Android accepts the first one only from an app on the screen.
  @override
  int get _priority => 5;

  @override
  Future<LogicalTaskResponse> onStart(LogicalTaskContext context) async {
    if (_isLooking) return LogicalTaskResponse.complete(context.task);
    _isLooking = true;
    try {
      await _look(await const ConnectionStore().read());
      if (await _queueRuns()) return LogicalTaskResponse.complete(context.task);
      return await super.onStart(context);
    } finally {
      _isLooking = false;
    }
  }

  /// Nobody sees a look, so only the app cancels it.
  @override
  Future<LogicalTaskResponse> onCancel(LogicalTaskContext context) async =>
      const LogicalTaskResponse(
        cancelAllSubTasks: true,
        status: TaskStatus.canceled,
      );

  /// A transfer that someone has started takes over what is left.
  @override
  Future<LogicalTaskResponse> onSubTaskStatusUpdate(
    LogicalTaskContext context,
    TaskStatusUpdate update,
  ) async => await _ranLately(transferRanAt)
      ? const LogicalTaskResponse(
          cancelAllSubTasks: true,
          status: TaskStatus.complete,
        )
      : await super.onSubTaskStatusUpdate(context, update);

  Future<bool> _queueRuns() async =>
      await _ranLately(_queueRanAt) || await _ranLately(transferRanAt);

  Future<bool> _ranLately(String key) async {
    final ranAt = await SharedPreferencesAsync().getInt(key) ?? 0;
    final ago = DateTime.now().millisecondsSinceEpoch - ranAt;
    // Without a file for this long it was stopped.
    return ago < const Duration(minutes: 10).inMilliseconds;
  }

  Future<void> _look(Connection? connection) async {
    const store = ScreenSettingsStore();
    final profile = connection?.profileId;
    if (profile == null) return;
    final limit = (await readDownloadSettings(store)).newChapters;
    if (limit == 0) return;
    final container = ProviderContainer(
      overrides: [savedConnectionProvider.overrideWithValue(connection)],
    );
    try {
      final queue = await openQueue();
      final comics = container.read(comicRepositoryProvider);
      await NewChapters(store, container.read(libraryRepositoryProvider)).look(
        connection!,
        isInBackground: true,
        limit: limit,
        add: (id) async {
          final (:work, :rendition) = await comics.open(id);
          await queue.add(
            server: connection.server.toString(),
            profile: profile,
            work: work,
            rendition: rendition,
          );
        },
      );
      // Whatever it was, the next look tries again.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
    } finally {
      container.dispose();
    }
  }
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
  attachPlugins();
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
int deviceFreeBytes() => using((arena) {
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

/// The pages of dontkillmyapp.com that were there on 2026-12-30.
const _makers = {
  'asus',
  'blackview',
  'google',
  'htc',
  'huawei',
  'lenovo',
  'meizu',
  'motorola',
  'nokia',
  'oneplus',
  'oppo',
  'realme',
  'samsung',
  'sony',
  'tecno',
  'unihertz',
  'vivo',
  'wiko',
  'xiaomi',
};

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

/// The downloader calls [addToken] and the code that sends progress in an
/// engine without plugins, but both need some of them.
void attachPlugins() {
  if (!Platform.isAndroid) return;
  final bridge = JClass.forName(backgroundPlugins);
  final attach = bridge.staticMethodId('attach', '(J)V');
  attach(bridge, jvoid.type, [PlatformDispatcher.instance.engineId]);
  bridge.release();
}
