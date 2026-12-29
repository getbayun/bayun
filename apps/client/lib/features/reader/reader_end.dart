// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// Stands after the last page and leads to the next work (ADR-0090).
class ReaderEnd extends StatelessWidget {
  const new({
    required this.next,
    required this.cover,
    required this.onNext,
    required this.onSeries,
    required this.onLibrary,
    super.key,
  });

  /// The name of the next work, or `null` when there is none.
  final String? next;
  final ImageProvider? cover;
  final VoidCallback onNext;

  /// `null` for a work without a series.
  final VoidCallback? onSeries;
  final VoidCallback onLibrary;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ThemeData(:textTheme, :colorScheme) = Theme.of(context);
    final (backLabel, onBack) = switch (onSeries) {
      final onSeries? => (l10n.backToSeries, onSeries),
      null => (l10n.backToLibrary, onLibrary),
    };
    // A phone on its side has no room for all of it in a column.
    final isLow = MediaQuery.sizeOf(context).height < 480;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Flex(
        direction: isLow ? Axis.horizontal : Axis.vertical,
        mainAxisSize: MainAxisSize.min,
        spacing: 24,
        children: [
          if (cover case final cover?)
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image(
                image: cover,
                width: 160,
                height: 240,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Text(
                  l10n.theEnd,
                  style: textTheme.bodyLarge!.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                if (next case final next?) ...[
                  Text(
                    l10n.nextWork(next),
                    textAlign: TextAlign.center,
                    style: textTheme.headlineMedium,
                  ),
                  FilledButton(onPressed: onNext, child: Text(l10n.readNext)),
                  TextButton(onPressed: onBack, child: Text(backLabel)),
                ] else
                  FilledButton(onPressed: onBack, child: Text(backLabel)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
