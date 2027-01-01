// SPDX-License-Identifier: MPL-2.0

import 'package:background_downloader/background_downloader.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/downloads_device.dart';
import 'package:bayun/data/progress.dart';
import 'package:bayun/data/waiting_store.dart';
import 'package:bayun/data/waiting_store_device.dart';

/// Names the tasks for the downloader.
const _group = 'progress';

/// The first one starts as soon as there is any network, and the next ones are
/// for a VPN that needs longer. A VPN without a network can count as one, and
/// then the first one is used up at once. The others are for a server that answers only
/// at home.
const _tries = <Duration>[
  Duration.zero,
  Duration(minutes: 1),
  Duration(minutes: 5),
  Duration(minutes: 20),
  Duration(hours: 1),
  Duration(hours: 6),
  Duration(hours: 12),
  Duration(days: 1),
  Duration(days: 2),
  Duration(days: 4),
  Duration(days: 7),
];

/// Asks the system to run [sendInBackground] also when the app is closed.
/// Every call replaces what was planned before.
Future<void> planSending({required bool isOn}) {
  final before = _planning;
  return _planning = () async {
    await before.catchError((_) {});
    await _plan(isOn: isOn);
  }();
}

/// Ends when nothing is being planned. Two at once would both stay.
Future<void> _planning = Future.value();

Future<void> _plan({required bool isOn}) async {
  final downloader = FileDownloader();
  // They go last, because the app can end at any moment.
  final old = [
    for (final task in await downloader.allTasks(group: _group)) task.taskId,
  ];
  if (isOn) await _enqueue(downloader);
  await downloader.cancelTasksWithIds(old);
}

Future<void> _enqueue(FileDownloader downloader) async {
  final now = DateTime.now();
  for (final after in _tries) {
    await downloader.enqueue(
      DataTask(
        // Nothing asks for it, because [sendInBackground] ends the task.
        url: 'http://localhost',
        group: _group,
        updates: Updates.none,
        options: TaskOptions(
          beforeTaskStart: sendInBackground,
          earliestStartTime: after == Duration.zero ? null : now.add(after),
        ),
      ),
    );
  }
}

/// Runs without the app. When nothing waits any more, it only looks into the
/// database.
@pragma('vm:entry-point')
Future<TaskStatusUpdate?> sendInBackground(Task task) async {
  attachPlugins();
  await sendWaiting(
    await const ConnectionStore().read(),
    overrides: [
      // As a value it stays open for the next task, which can come at once.
      waitingStoreProvider.overrideWithValue(openWaitingStore()),
    ],
  );
  return TaskStatusUpdate(task, TaskStatus.complete);
}
