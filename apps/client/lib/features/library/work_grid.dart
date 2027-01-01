// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/covers.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/progress.dart';
import 'package:bayun/features/library/download_button.dart';
import 'package:bayun/features/library/texts.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/unsent_note.dart';
import 'package:design/design.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Puts covers in line with the headings, with [end] free after every row.
EdgeInsetsGeometry coverGridPadding(double end) => EdgeInsetsDirectional.only(
  start: 24 - CoverTile.padding,
  end: end - CoverTile.padding,
);

/// Works with their place. A tap opens the reader.
class SliverWorkGrid extends ConsumerWidget {
  const new(
    this.works, {
    required this.end,
    required this.addressOf,
    this.onLayout,
    super.key,
  });

  /// `null` stands for a work that isn't loaded.
  final List<Work?> works;

  /// The space after every row.
  final double end;

  /// Where to read a work.
  final String Function(Work work) addressOf;
  final ValueChanged<CoverGridLayout>? onLayout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final covers = ref.watch(coversProvider);
    final unsent = ref.watch(unsentProvider).works;
    final hasDownloads = ref.watch(downloadRepositoryProvider) != null;
    return SliverPadding(
      padding: coverGridPadding(end),
      sliver: SliverCoverGrid(
        count: works.length,
        onLayout: onLayout,
        builder: (context, index) {
          final work = works[index];
          if (work == null) return const CoverPlaceholder();
          return CoverTile(
            image: covers.of(work.cover),
            title: workName(l10n, work),
            detail: workText(l10n, work, unsent: unsent[work.id]),
            detailIcon: unsent.containsKey(work.id)
                ? Icon(unsentIcon, semanticLabel: l10n.notSentYet)
                : null,
            progress: workProgress(work, unsent: unsent[work.id]),
            onTap: () => context.go(addressOf(work)),
            action: hasDownloads ? DownloadButton(work) : null,
          );
        },
      ),
    );
  }
}
