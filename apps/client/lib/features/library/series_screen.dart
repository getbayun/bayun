// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/features/library/library_controllers.dart';
import 'package:bayun/features/library/parts.dart';
import 'package:bayun/features/library/texts.dart';
import 'package:bayun/features/library/work_grid.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/section_heading.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// A series with its volumes and chapters.
class SeriesScreen extends ConsumerWidget {
  const new(this.id, {super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final works = worksProvider(id);
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const TopRow.back(),
          Expanded(
            child: CustomScrollView(
              slivers: [
                SliverLoad(
                  items: ref.watch(oneSeriesProvider(id)),
                  onRetry: () => ref.invalidate(oneSeriesProvider(id)),
                  builder: (series) => SliverMainAxisGroup(
                    slivers: [
                      SliverToBoxAdapter(child: _About(series)),
                      SliverLoad(
                        items: ref.watch(works),
                        onRetry: () => ref.invalidate(works),
                        builder: (loaded) => SliverMainAxisGroup(
                          slivers: [
                            ..._sections(context, series, loaded.items),
                            SliverMore(
                              loaded: loaded,
                              onMore: ref.read(works.notifier).loadMore,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Volumes, then chapters, then the rest. The server sends them in the same
  /// order (ADR-0067).
  List<Widget> _sections(
    BuildContext context,
    SeriesDetails series,
    List<Work> works,
  ) {
    final l10n = AppLocalizations.of(context);
    List<Work> of(NumberUnit unit) =>
        works.where((work) => work.numberUnit == unit).toList();
    final volumes = of(NumberUnit.volume);
    final chapters = of(NumberUnit.chapter);
    final others = works.where(
      (work) =>
          work.numberUnit != NumberUnit.volume &&
          work.numberUnit != NumberUnit.chapter,
    );
    final hasUnits = series.volumeCount + series.chapterCount > 0;
    return [
      for (final (name, some) in [
        (l10n.volumes, volumes),
        (l10n.chapters, chapters),
        (hasUnits ? l10n.others : l10n.comics, others.toList()),
      ])
        if (some.isNotEmpty) ...[
          SliverToBoxAdapter(child: SectionHeading(name)),
          SliverWorkGrid(some),
        ],
    ];
  }
}

class _About extends StatelessWidget {
  const new(this.series);

  final SeriesDetails series;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final SeriesDetails(:firstYear, :lastYear) = series;
    final others = series.otherTitles.map((other) => other.title).toSet();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          ScreenHeading(series.title),
          if (others.isNotEmpty)
            Text(
              others.join(' · '),
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          Text(
            [
              seriesText(
                l10n,
                count: series.workCount,
                read: series.readCount,
                volumes: series.volumeCount,
                chapters: series.chapterCount,
              ),
              if (firstYear != null && firstYear == lastYear)
                '$firstYear'
              else if (firstYear != null)
                '$firstYear–$lastYear',
            ].join(' · '),
          ),
        ],
      ),
    );
  }
}
