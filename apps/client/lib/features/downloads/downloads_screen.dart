// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/download_wait.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/progress.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/load_problem.dart';
import 'package:bayun/shared/number_name.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/section_heading.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:bayun/shared/unsent_note.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Comics on this device: the queue, then what is ready (ADR-0097).
class DownloadsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final downloads = ref.watch(downloadsProvider);
    return SafeArea(
      bottom: false,
      child: Align(
        alignment: AlignmentDirectional.topStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: TopRow(
                  child: Row(
                    children: [
                      Expanded(child: ScreenHeading(l10n.downloadsTitle)),
                      IconButton(
                        tooltip: l10n.downloadSettingsTitle,
                        onPressed: () => context.go(Routes.downloadSettings),
                        icon: const Icon(Icons.tune),
                      ),
                    ],
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 24),
                child: UnsentNote(),
              ),
              ...switch (downloads) {
                AsyncData(value: []) => [_Text(l10n.downloadsEmpty)],
                AsyncData(:final value) => _content(l10n, value, ref),
                AsyncError(:final error) => [
                  LoadProblem(
                    error,
                    onRetry: () => ref.invalidate(downloadsProvider),
                  ),
                ],
                _ => const [],
              },
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _content(
    AppLocalizations l10n,
    List<Download> all,
    WidgetRef ref,
  ) {
    final repository = ref.read(downloadRepositoryProvider)!;
    final queue = [
      for (final one in all)
        if (one.state != DownloadState.ready) one,
    ];
    final ready = <String, List<Download>>{};
    for (final one in all.skip(queue.length)) {
      (ready[_seriesOf(one)] ??= []).add(one);
    }
    final isMoving = all.any((one) => one.isMoving);
    final isPaused = all.any(
      (one) =>
          one.state == DownloadState.paused ||
          one.thumbnails == DownloadState.paused,
    );
    final used = all.fold(0, (sum, one) => sum + (one.bytes ?? 0));
    final first = queue
        .where((one) => one.state == DownloadState.waiting)
        .firstOrNull;
    return [
      if (repository.freeBytes() case final free?)
        _Text(l10n.downloadsSpace(_size(l10n, used), _size(l10n, free))),
      if (isMoving || isPaused)
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton(
              onPressed: isMoving ? repository.pauseAll : repository.resumeAll,
              child: Text(
                isMoving ? l10n.pauseDownloads : l10n.resumeDownloads,
              ),
            ),
          ),
        ),
      if (isMoving) const _Wait(),
      if (queue.isNotEmpty) SectionHeading(l10n.downloadsQueue),
      for (final one in queue)
        _Queued(
          one,
          repository,
          isActive: one == first,
          canBeFirst: one != queue.first,
          key: ValueKey(one.id),
        ),
      if (ready.isNotEmpty) SectionHeading(l10n.downloadsReady),
      for (final MapEntry(:key, :value) in ready.entries)
        _Series(value, repository, key: ValueKey(key)),
    ];
  }
}

class _Text extends StatelessWidget {
  const new(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// Why nothing is being downloaded now, although nobody paused it.
class _Wait extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final wait = ref.watch(downloadWaitProvider);
    if (wait == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.wifi_off),
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(switch (wait) {
                    DownloadWait.network => l10n.downloadsWaitForNetwork,
                    _ => l10n.downloadsWaitForWifi,
                  }),
                ),
              ),
            ],
          ),
          if (wait == DownloadWait.wifiOnly)
            TextButton(
              onPressed: () => context.go(Routes.downloadSettings),
              child: Text(l10n.changeWifiOnly),
            ),
        ],
      ),
    );
  }
}

/// A comic in the queue, with its buttons.
class _Queued extends StatelessWidget {
  const new(
    this.download,
    this.repository, {
    required this.isActive,
    required this.canBeFirst,
    super.key,
  });

  final Download download;
  final DownloadRepository repository;

  /// Whether it is being downloaded now.
  final bool isActive;
  final bool canBeFirst;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final Download(:id, :state, :problem, :pagesReady) = download;
    final pageCount = download.rendition.pages.length;
    final name = _fullName(l10n, download);
    final theme = Theme.of(context);
    final problemText = switch (problem) {
      null => null,
      DownloadProblem.noSpace => l10n.downloadNoSpace,
      DownloadProblem.signedOut => l10n.downloadSignedOut,
      DownloadProblem.notFound => l10n.downloadNotFound,
      DownloadProblem.unreachable => l10n.downloadUnreachable,
      DownloadProblem.unknown => l10n.downloadFailed,
    };
    return _Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(name, style: theme.textTheme.titleMedium),
            Text(
              [
                if (state == DownloadState.paused) l10n.downloadPaused,
                if (state == DownloadState.waiting && !isActive)
                  l10n.downloadWaits,
                if (isActive || pagesReady > 0)
                  l10n.pagesDownloaded(pagesReady, pageCount),
              ].join(' · '),
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (problemText != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  problemText,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            if (isActive)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 12, end: 8),
                // The text above says the same.
                child: ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: pageCount == 0 ? 0 : pagesReady / pageCount,
                    // The look of the current Material 3.
                    // ignore: deprecated_member_use
                    year2023: false,
                  ),
                ),
              ),
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                switch (state) {
                  DownloadState.waiting => IconButton(
                    tooltip: l10n.pauseDownload(name),
                    onPressed: () => repository.pause(id),
                    icon: const Icon(Icons.pause),
                  ),
                  DownloadState.failed => IconButton(
                    tooltip: l10n.retryDownload(name),
                    onPressed: () => repository.resume(id),
                    icon: const Icon(Icons.refresh),
                  ),
                  _ => IconButton(
                    tooltip: l10n.resumeDownload(name),
                    onPressed: () => repository.resume(id),
                    icon: const Icon(Icons.play_arrow),
                  ),
                },
                if (canBeFirst)
                  IconButton(
                    tooltip: l10n.downloadFirst(name),
                    onPressed: () => repository.moveToFront(id),
                    icon: const Icon(Icons.vertical_align_top),
                  ),
                IconButton(
                  tooltip: l10n.cancelDownload(name),
                  onPressed: () => repository.remove(id),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The ready comics of a series. Its volumes appear after a tap.
class _Series extends ConsumerWidget {
  const new(this.downloads, this.repository, {super.key});

  final List<Download> downloads;
  final DownloadRepository repository;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final unsent = ref.watch(unsentProvider).works;
    final bytes = downloads.fold(0, (sum, one) => sum + (one.bytes ?? 0));
    return _Card(
      child: ExpansionTile(
        shape: const Border(),
        leading: SizedBox(
          width: 40,
          height: 56,
          child: switch (downloads.first.cover) {
            final cover? => Image(image: cover, excludeFromSemantics: true),
            null => const Icon(Icons.menu_book_outlined),
          },
        ),
        title: Text(_seriesOf(downloads.first)),
        subtitle: Text(
          [
            '${l10n.comicCount(downloads.length)} · ${_size(l10n, bytes)}',
            ?_thumbnails(l10n, downloads),
          ].join('\n'),
        ),
        children: [
          for (final one in downloads)
            ListTile(
              title: Text(_name(l10n, one) ?? one.work.title),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      _size(l10n, one.bytes ?? 0),
                      ?_thumbnails(l10n, [one]),
                    ].join('\n'),
                  ),
                  if (unsent.containsKey(one.work.id))
                    UnsentPlace(
                      page: unsent[one.work.id],
                      pageCount: one.rendition.pages.length,
                    ),
                ],
              ),
              onTap: () => context.go(Routes.readDownload(one.work.id)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (one.thumbnails == DownloadState.failed)
                    IconButton(
                      tooltip: l10n.retryThumbnails(_fullName(l10n, one)),
                      onPressed: () => repository.resume(one.id),
                      icon: const Icon(Icons.refresh),
                    ),
                  IconButton(
                    tooltip: l10n.deleteDownload(_fullName(l10n, one)),
                    onPressed: () => unawaited(_delete(context, one)),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _delete(BuildContext context, Download download) async {
    final l10n = AppLocalizations.of(context);
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteDownloadTitle),
        content: Text(l10n.deleteDownloadText(_fullName(l10n, download))),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (isSure ?? false) await repository.remove(download.id);
  }
}

class _Card extends StatelessWidget {
  const new({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Card.filled(
    margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

String _seriesOf(Download download) =>
    download.work.series.firstOrNull?.title ?? download.work.title;

/// Such as "Volume 4". `null` without a number.
String? _name(AppLocalizations l10n, Download download) {
  final place = download.work.series.firstOrNull;
  return numberName(l10n, place?.number, place?.numberUnit);
}

/// Such as "Senvar, Volume 4".
String _fullName(AppLocalizations l10n, Download download) =>
    [_seriesOf(download), ?_name(l10n, download)].join(', ');

/// How many thumbnails are here. `null` when all of them are.
String? _thumbnails(AppLocalizations l10n, List<Download> downloads) {
  if (downloads.every((one) => one.thumbnails == DownloadState.ready)) {
    return null;
  }
  final count = l10n.thumbnailsDownloaded(
    downloads.fold(0, (sum, one) => sum + one.thumbnailsReady),
    downloads.fold(0, (sum, one) => sum + one.rendition.pages.length),
  );
  final hasStopped = !downloads.any((one) => one.isMoving);
  return hasStopped ? '$count, ${l10n.thumbnailsStopped}' : count;
}

/// Such as "96 MB" or "2.4 GB".
String _size(AppLocalizations l10n, int bytes) {
  final isLarge = bytes >= 1e9;
  final number = NumberFormat.decimalPatternDigits(
    locale: l10n.localeName,
    decimalDigits: isLarge ? 1 : 0,
  ).format(bytes / (isLarge ? 1e9 : 1e6));
  return '$number ${isLarge ? 'GB' : 'MB'}';
}
