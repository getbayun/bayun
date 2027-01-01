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
import 'package:http/io_client.dart';
import 'package:path_provider/path_provider.dart';
import 'package:purr/purr.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the notification says about a download.
@immutable
class QueueNotice {
  const new({
    required this.title,
    required this.text,
    required this.pausedText,
    required this.pause,
    required this.cancel,
    required this.link,
  });

  final String title;
  final String text;

  /// In place of [text] after Pause.
  final String pausedText;

  /// The names of the buttons.
  final String pause;
  final String cancel;

  /// What a tap opens in the app.
  final Uri link;
}

/// Downloads the queue inside a transfer of `purr`, also when the app is
/// closed (ADR-0101). It runs without the app, so it reads everything from the
/// device. [describe] is called before every file.
Future<void> runQueue(QueueNotice Function(CurrentDownload now) describe) =>
    runTransfer((transfer) async {
      final preferences = SharedPreferencesAsync();
      final temporary = await getTemporaryDirectory();
      final queue = await openQueue();
      final unfinished = Directory('${temporary.path}/downloads');
      CurrentDownload? last;
      final worker = QueueWorker(
        queue: queue,
        newClient: _newClient,
        unfinished: unfinished,
        connection: const ConnectionStore().read,
        settings: () => readDownloadSettings(const ScreenSettingsStore()),
        freeBytes: deviceFreeBytes,
        onRound: (now) async {
          last = now;
          await preferences.setInt(
            transferRanAt,
            DateTime.now().millisecondsSinceEpoch,
          );
          await transfer.show(_notice(now, describe(now)));
        },
      );
      final changes = transfer.networkChanges.listen(
        (_) => worker.changeNetwork(),
      );
      unawaited(transfer.stopped.then((_) => worker.stop()));
      final presses = transfer.actions.listen(
        (action) =>
            action == _pause ? worker.pauseAll() : worker.cancelCurrent(),
      );
      try {
        final end = await worker.run();
        if ((end, last) case (QueueEnd.paused, final last?)) {
          await preferences.setInt(transferPaused, last.id);
        }
        // Another one can already run after a stop.
        if (end != QueueEnd.stopped) {
          await queue.sweep();
          if (unfinished.existsSync()) await unfinished.delete(recursive: true);
        }
        return switch (end) {
          QueueEnd.finished => const TransferResult.finished(),
          // It isn't done, so the notification stays.
          QueueEnd.paused => TransferResult.paused(switch (last) {
            final last? => _pausedNotice(describe(last)),
            _ => null,
          }),
          QueueEnd.stopped => const TransferResult.paused(),
          QueueEnd.disconnected => const TransferResult.failed(),
        };
      } finally {
        await preferences.remove(transferRanAt);
        await presses.cancel();
        await changes.cancel();
        worker.close();
      }
    });

/// What the notifications that someone taps should open.
Stream<Uri> tappedNotices() => Purr.taps;

/// Without a limit, a server that can't be reached takes up to two minutes to
/// say so.
http.Client _newClient() =>
    IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 15));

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
      link: notice.link,
      android: AndroidNotice(shortText: '${now.done}/${now.count}'),
    );

TransferNotice _pausedNotice(QueueNotice notice) => TransferNotice(
  title: notice.title,
  text: notice.pausedText,
  link: notice.link,
);
