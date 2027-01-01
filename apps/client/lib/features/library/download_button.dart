// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:api_client/models.dart';
import 'package:bayun/data/download_wait.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/features/library/texts.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Downloads a work. Later it says how far that is, and leads to the downloads.
class DownloadButton extends ConsumerWidget {
  const new(this.work, {super.key});

  final Work work;

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    try {
      final downloads = ref.read(downloadRepositoryProvider)!;
      await downloads.add(work.id);
      if (!await downloads.isPaused()) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.downloadsArePaused),
          // With a button it would stay until someone closes it.
          persist: false,
          action: SnackBarAction(
            label: l10n.resumeDownloads,
            onPressed: () => unawaited(downloads.resumeAll()),
          ),
        ),
      );
      // ServerProblem explains errors of every kind.
      // ignore: avoid_catches_without_on_clauses
    } catch (error) {
      final text = serverProblemText(l10n, ServerProblem.of(error));
      messenger.showSnackBar(SnackBar(content: Text(text)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // Only what it shows, so that not every page builds every cover again.
    final mark = ref.watch(
      downloadsProvider.select((downloads) {
        final all = downloads.value ?? const <Download>[];
        for (final one in all) {
          if (one.work.id == work.id) {
            return (one.state, isFirst: one == all.first);
          }
        }
        return null;
      }),
    );
    // Only the first one asks, because the others wait anyway.
    final isStuck =
        mark?.$1 == DownloadState.waiting &&
        mark!.isFirst &&
        ref.watch(downloadWaitProvider) != null;
    final name = workName(l10n, work);
    final (icon, label) = switch (mark) {
      null => (Icons.download_outlined, l10n.download(name)),
      (DownloadState.ready, isFirst: _) => (
        Icons.download_done,
        l10n.downloadIsReady(name),
      ),
      (DownloadState.waiting, isFirst: true) when isStuck => (
        Icons.wifi_off,
        l10n.downloadIsWaiting(name),
      ),
      (DownloadState.waiting, isFirst: true) => (
        Icons.downloading,
        l10n.downloadIsRunning(name),
      ),
      (DownloadState.waiting, isFirst: false) => (
        Icons.schedule,
        l10n.downloadIsWaiting(name),
      ),
      (DownloadState.paused, isFirst: _) => (
        Icons.pause,
        l10n.downloadIsStopped(name),
      ),
      (DownloadState.failed, isFirst: _) => (
        Icons.priority_high,
        l10n.downloadIsStopped(name),
      ),
    };
    return IconButton.filledTonal(
      tooltip: label,
      padding: EdgeInsets.zero,
      // The extra small one of Material 3. It still takes 48 dp for a finger.
      style: IconButton.styleFrom(
        minimumSize: const Size.square(32),
        fixedSize: const Size.square(32),
      ),
      onPressed: () =>
          mark == null ? _add(context, ref) : context.go(Routes.downloads),
      icon: Icon(icon, size: 20),
    );
  }
}
