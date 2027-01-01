// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:io';

import 'package:bayun/data/connection.dart';
import 'package:bayun/data/download_queue.dart';
import 'package:bayun/data/download_settings.dart';
import 'package:bayun/data/downloads_device.dart';
import 'package:bayun/data/queue_worker.dart';
import 'package:bayun/data/screen_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:purr/purr.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the notification says about a download.
@immutable
class QueueNotice {
  const new({
    required this.title,
    required this.text,
    required this.pause,
    required this.cancel,
  });

  final String title;
  final String text;

  /// The names of the buttons.
  final String pause;
  final String cancel;
}

/// Downloads the queue inside a transfer of `purr`, also when the app is
/// closed (ADR-0101). It runs without the app, so it reads everything from the
/// device. [describe] is called before every file.
Future<void> runQueue(QueueNotice Function(CurrentDownload now) describe) =>
    runTransfer((transfer) async {
      final preferences = SharedPreferencesAsync();
      final client = http.Client();
      final temporary = await getTemporaryDirectory();
      final queue = await openQueue();
      final unfinished = Directory('${temporary.path}/downloads');
      final worker = QueueWorker(
        queue: queue,
        client: client,
        unfinished: unfinished,
        connection: const ConnectionStore().read,
        settings: () => readDownloadSettings(const ScreenSettingsStore()),
        freeBytes: deviceFreeBytes,
        onRound: (now) async {
          await preferences.setInt(
            transferRanAt,
            DateTime.now().millisecondsSinceEpoch,
          );
          await transfer.show(_notice(now, describe(now)));
        },
      );
      unawaited(transfer.stopped.then((_) => worker.stop()));
      final presses = transfer.actions.listen(
        (action) =>
            action == _pause ? worker.pauseAll() : worker.cancelCurrent(),
      );
      try {
        final end = await worker.run();
        // Another one can already run after a stop.
        if (end != QueueEnd.stopped) {
          await queue.sweep();
          if (unfinished.existsSync()) await unfinished.delete(recursive: true);
        }
        return switch (end) {
          QueueEnd.finished => const TransferResult.finished(),
          QueueEnd.paused || QueueEnd.stopped => const TransferResult.paused(),
          QueueEnd.disconnected => const TransferResult.failed(),
        };
      } finally {
        await preferences.remove(transferRanAt);
        await presses.cancel();
        client.close();
      }
    });

const _pause = 'pause';
const _cancel = 'cancel';

TransferNotice _notice(CurrentDownload now, QueueNotice notice) =>
    TransferNotice(
      title: notice.title,
      text: notice.text,
      progress: now.count == 0 ? null : now.done / now.count,
      actions: [
        TransferAction(_pause, notice.pause),
        // A comic that can be read already isn't a download to cancel.
        if (!now.isReady) TransferAction(_cancel, notice.cancel),
      ],
      android: AndroidNotice(shortText: '${now.done}/${now.count}'),
    );
