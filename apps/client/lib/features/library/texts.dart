// SPDX-License-Identifier: MPL-2.0

import 'dart:math';

import 'package:api_client/models.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/number_name.dart';
import 'package:bayun/shared/unsent_note.dart';
import 'package:design/design.dart';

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
    numberName(l10n, work.number, work.numberUnit) ?? work.title;

/// Such as "Page 12 of 180", "Read", or "180 pages" before the first one.
/// [unsent] is a later page that the server doesn't know.
String workText(AppLocalizations l10n, Work work, {int? unsent}) =>
    unsent != null
    ? placeText(l10n, unsent, work.pageCount)
    : switch (work.progress) {
        null => l10n.pageCount(work.pageCount),
        WorkProgress(isRead: true) => l10n.read,
        WorkProgress(:final position, :final pageCount) => l10n.pageOf(
          position.index + 1,
          pageCount,
        ),
      };

/// The length of the bookmark.
double workProgress(Work work, {int? unsent}) => unsent != null
    ? ((unsent + 1) / max(work.pageCount, 1)).clamp(0.01, 1)
    : switch (work.progress) {
        null => 0,
        WorkProgress(isRead: true) => 1,
        // The first page counts as started.
        WorkProgress(:final fraction) => fraction.toDouble().clamp(0.01, 1),
      };

/// Such as "M, 124 series".
StripPlace letterPlace(AppLocalizations l10n, SeriesLetter place) => StripPlace(
  label: place.letter,
  name: switch (place.letter) {
    '#' => l10n.digitsAndSymbols,
    '…' => l10n.otherScripts,
    final letter => letter,
  },
  detail: l10n.seriesCount(place.seriesCount),
);

/// Such as "Volumes 41–50, 10 volumes".
List<StripPlace> rangePlaces(AppLocalizations l10n, List<WorkRange> places) => [
  for (final (index, place) in places.indexed)
    StripPlace(
      label: place.firstNumber ?? '…',
      name: _rangeName(l10n, place),
      detail: switch (place.numberUnit) {
        NumberUnit.volume => l10n.volumeCount(place.workCount),
        NumberUnit.chapter => l10n.chapterCount(place.workCount),
        _ => l10n.comicCount(place.workCount),
      },
      startsGroup:
          index > 0 && places[index - 1].numberUnit != place.numberUnit,
    ),
];

String _rangeName(AppLocalizations l10n, WorkRange place) {
  final WorkRange(:firstNumber, :lastNumber, :numberUnit) = place;
  if (firstNumber == null || lastNumber == null) return l10n.withoutNumber;
  if (firstNumber == lastNumber) {
    return switch (numberUnit) {
      NumberUnit.volume => l10n.volume(firstNumber),
      NumberUnit.chapter => l10n.chapter(firstNumber),
      _ => l10n.number(firstNumber),
    };
  }
  return switch (numberUnit) {
    NumberUnit.volume => l10n.volumeRange(firstNumber, lastNumber),
    NumberUnit.chapter => l10n.chapterRange(firstNumber, lastNumber),
    _ => l10n.numberRange(firstNumber, lastNumber),
  };
}
