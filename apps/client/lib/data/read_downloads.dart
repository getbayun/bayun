// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/download_settings.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/progress.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The IDs of the works that someone reads now.
final openWorksProvider = Provider<Set<String>>((ref) => {});

/// Deletes copies after reading, when the settings say so. The server knows
/// the progress by then.
final deletingReadProvider = Provider<void>((ref) {
  final downloads = ref.watch(downloadRepositoryProvider);
  if (downloads == null) return;
  Future<void> delete(ClosedWork closed) async {
    final settings = await ref.read(downloadSettingsProvider.future);
    if (settings.deleteAfter == 0 || !closed.isFinished) return;
    final read = readDownloads(
      await downloads.all(),
      closed.work,
      from: settings.deleteAfter,
    );
    for (final one in read) {
      if (ref.read(openWorksProvider).contains(one.work.id)) continue;
      await downloads.remove(one.id);
    }
  }

  ref.listen(
    closedWorkProvider,
    (_, closed) => delete(closed!)
        .onError(
          (error, stack) => FlutterError.reportError(
            FlutterErrorDetails(exception: error!, stack: stack),
          ),
        )
        .ignore(),
  );
});

/// The read ones of [all] that are [from] or more places back in the series,
/// where 1 is the [finished] work itself. Only what is on this device counts,
/// so a gap means that more of them stay.
List<Download> readDownloads(
  List<Download> all,
  FullWork finished, {
  required int from,
}) {
  bool isRead(Download one) =>
      one.state == DownloadState.ready && one.rendition.progress.isRead;

  final place = finished.series.firstOrNull;
  final number = _numberOf(place);
  final before = <(double, Download)>[
    if (number != null)
      for (final one in all)
        if (one.work.id != finished.id)
          for (final other in one.work.series)
            if (other.seriesId == place!.seriesId &&
                other.numberUnit == place.numberUnit)
              if (_numberOf(other) case final earlier? when earlier < number)
                (earlier, one),
  ]..sort((a, b) => b.$1.compareTo(a.$1));
  return [
    if (from == 1) ...all.where((one) => one.work.id == finished.id),
    // The finished one has the first place, also when it isn't here.
    ...before.skip(from == 1 ? 0 : from - 2).map((one) => one.$2),
  ].where(isRead).toList();
}

double? _numberOf(PlaceInSeries? place) => double.tryParse(place?.number ?? '');
