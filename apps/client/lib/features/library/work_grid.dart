// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/covers.dart';
import 'package:bayun/features/library/texts.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:design/design.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Puts covers in line with the headings, with [end] free after every row.
EdgeInsetsGeometry coverGridPadding(double end) => EdgeInsetsDirectional.only(
  start: 24 - CoverTile.padding,
  end: end - CoverTile.padding,
);

/// Works with their place. They only show it until the app has a reader.
class SliverWorkGrid extends ConsumerWidget {
  const new(this.works, {required this.end, this.onLayout, super.key});

  /// `null` stands for a work that isn't loaded.
  final List<Work?> works;

  /// The space after every row.
  final double end;
  final ValueChanged<CoverGridLayout>? onLayout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final covers = ref.watch(coversProvider);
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
            detail: workText(l10n, work),
            progress: workProgress(work),
          );
        },
      ),
    );
  }
}
