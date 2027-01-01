// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';

/// Such as "Senvar, Volume 4".
String workName(AppLocalizations l10n, FullWork work) {
  final place = work.series.firstOrNull;
  return [
    place?.title ?? work.title,
    ?numberName(l10n, place?.number, place?.numberUnit),
  ].join(', ');
}

/// Such as "Volume 4". `null` for a comic without a number.
String? numberName(AppLocalizations l10n, String? number, NumberUnit? unit) =>
    switch ((number, unit)) {
      (null, _) => null,
      (final number?, NumberUnit.volume) => l10n.volume(number),
      (final number?, NumberUnit.chapter) => l10n.chapter(number),
      (final number?, _) => l10n.number(number),
    };
