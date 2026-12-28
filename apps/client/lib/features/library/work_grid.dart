// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/covers.dart';
import 'package:bayun/features/library/texts.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:design/design.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Works with their place. They only show it until the app has a reader.
class SliverWorkGrid extends ConsumerWidget {
  const new(this.works, {super.key});

  final List<Work> works;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final covers = ref.watch(coversProvider);
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 24 - CoverTile.padding),
      sliver: SliverCoverGrid(
        count: works.length,
        builder: (context, index) {
          final work = works[index];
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
