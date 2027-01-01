// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:ui';

import 'package:bayun/data/download_queue.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/queue_transfer.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/number_name.dart';
import 'package:flutter/widgets.dart';

/// The queue in the background, with the texts of the app.
const QueueTransfer queueTransfer = (
  run: downloadInBackground,
  channelName: _channelName,
  taps: tappedNotices,
);

String _channelName() => _l10n().downloadsTitle;

/// Called by the system, without the app.
@pragma('vm:entry-point')
void downloadInBackground() =>
    unawaited(runQueue((now) => describeDownload(_l10n(), now)));

/// What the notification says while [now] is being downloaded.
@visibleForTesting
QueueNotice describeDownload(AppLocalizations l10n, CurrentDownload now) {
  final text = now.isReady
      ? l10n.thumbnailsDownloaded(now.done, now.count)
      : l10n.pagesDownloaded(now.done, now.count);
  return QueueNotice(
    title: workName(l10n, now.work),
    text: text,
    pausedText: '${l10n.downloadPaused} · $text',
    pause: l10n.pauseDownloads,
    cancel: l10n.cancel,
    link: Uri(path: Routes.downloads),
  );
}

/// There is no screen, so no widget knows the language.
AppLocalizations _l10n() => lookupAppLocalizations(
  basicLocaleListResolution(
    PlatformDispatcher.instance.locales,
    AppLocalizations.supportedLocales,
  ),
);
