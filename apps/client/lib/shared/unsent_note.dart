// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/page_settings.dart';
import 'package:bayun/data/progress.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

const IconData unsentIcon = Icons.cloud_upload_outlined;

/// Such as "Page 12 of 180". [page] is counted from 0.
String placeText(AppLocalizations l10n, int page, int pageCount) =>
    page + 1 >= pageCount ? l10n.read : l10n.pageOf(page + 1, pageCount);

/// Says that something waits on the device for the server (ADR-0098). Nothing
/// when everything is sent.
class UnsentNote extends ConsumerWidget {
  const new({this.series, super.key});

  /// The ID of the only series that matters. `null` for everything.
  final String? series;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final unsent = ref.watch(unsentProvider);
    final (hasProgress, hasSettings) = switch (series) {
      null => (unsent.hasProgress, unsent.settings.isNotEmpty),
      final id => (
        unsent.series.contains(id),
        unsent.settings.contains((place: SettingsPlace.series, id: id)),
      ),
    };
    if (!hasProgress && !hasSettings) return const SizedBox.shrink();
    return Card.filled(
      margin: const EdgeInsets.symmetric(vertical: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            const Icon(unsentIcon),
            Expanded(
              child: Text(
                hasProgress ? l10n.unsentProgress : l10n.unsentSettings,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The page of a volume that the server doesn't know yet, with the icon.
class UnsentPlace extends StatelessWidget {
  const new({required this.page, required this.pageCount, super.key});

  /// Counted from 0. `null` when only a session waits.
  final int? page;
  final int pageCount;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      spacing: 6,
      children: [
        Icon(
          unsentIcon,
          size: 16,
          semanticLabel: page == null ? null : l10n.notSentYet,
        ),
        Flexible(
          child: Text(switch (page) {
            null => l10n.notSentYet,
            final page => placeText(l10n, page, pageCount),
          }),
        ),
      ],
    );
  }
}
