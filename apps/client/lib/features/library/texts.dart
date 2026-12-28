// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';

/// Such as "4 of 11 read", or "11 volumes" when nothing is.
String seriesText(
  AppLocalizations l10n, {
  required int count,
  required int read,
  required int volumes,
  required int chapters,
}) {
  if (read > 0) return l10n.seriesRead(read, count);
  if (volumes == count) return l10n.volumeCount(count);
  if (chapters == count) return l10n.chapterCount(count);
  return l10n.comicCount(count);
}

/// Such as "Volume 4". The title when it has no number.
String workName(AppLocalizations l10n, Work work) =>
    switch ((work.number, work.numberUnit)) {
      (null, _) => work.title,
      (final number?, NumberUnit.volume) => l10n.volume(number),
      (final number?, NumberUnit.chapter) => l10n.chapter(number),
      (final number?, _) => l10n.number(number),
    };

/// Such as "Page 12 of 180", "Read", or "180 pages" before the first one.
String workText(AppLocalizations l10n, Work work) => switch (work.progress) {
  null => l10n.pageCount(work.pageCount),
  WorkProgress(isRead: true) => l10n.read,
  WorkProgress(:final position, :final pageCount) => l10n.pageOf(
    position.index + 1,
    pageCount,
  ),
};

/// The length of the bookmark.
double workProgress(Work work) => switch (work.progress) {
  null => 0,
  WorkProgress(isRead: true) => 1,
  // The first page counts as started.
  WorkProgress(:final fraction) => fraction.toDouble().clamp(0.01, 1),
};
