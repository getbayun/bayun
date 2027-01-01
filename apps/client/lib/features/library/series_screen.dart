// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/new_chapters.dart';
import 'package:bayun/data/page_settings.dart';
import 'package:bayun/features/library/library_controllers.dart';
import 'package:bayun/features/library/long_list.dart';
import 'package:bayun/features/library/long_list_view.dart';
import 'package:bayun/features/library/parts.dart';
import 'package:bayun/features/library/texts.dart';
import 'package:bayun/features/library/work_grid.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/own_mode_buttons.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/section_heading.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:bayun/shared/unsent_note.dart';
import 'package:design/design.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// A series with its volumes and chapters.
class SeriesScreen extends ConsumerWidget {
  const new(this.id, {this.search = '', super.key});

  final String id;

  /// The search of the library behind it.
  final String search;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final provider = worksProvider(id);
    final works = ref.watch(provider);
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const TopRow.back(),
          Expanded(
            child: LongListView(
              list: shownList(works),
              places: rangePlaces(l10n, shownList(works)?.places ?? []),
              label: l10n.goToNumber,
              onWanted: ref.read(provider.notifier).want,
              onRetry: ref.read(provider.notifier).tryAgain,
              onRefresh: () {
                ref
                  ..invalidate(oneSeriesProvider(id))
                  ..invalidate(provider)
                  ..invalidate(lookingForNewProvider);
                return settled(ref.read(provider.future));
              },
              slivers: (end, onLayout) => [
                SliverLoad(
                  items: ref.watch(oneSeriesProvider(id)),
                  onRetry: () => ref
                    ..invalidate(oneSeriesProvider(id))
                    ..invalidate(provider),
                  builder: (series) => SliverMainAxisGroup(
                    slivers: [
                      SliverToBoxAdapter(child: _About(series, end: end)),
                      SliverLoad(
                        items: works,
                        onRetry: () => ref.invalidate(provider),
                        builder: (list) => SliverMainAxisGroup(
                          slivers: [
                            ..._sections(l10n, list, end, onLayout),
                            SliverToBoxAdapter(child: _Mode(id, end: end)),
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

  /// Volumes, then chapters, then the rest, in the order of the server
  /// (ADR-0067).
  List<Widget> _sections(
    AppLocalizations l10n,
    LongList<Work, WorkRange> list,
    double end,
    OnGridLayout onLayout,
  ) {
    final LongList(:places, :starts, :items) = list;
    final firsts = [
      for (final (index, place) in places.indexed)
        if (index == 0 || places[index - 1].numberUnit != place.numberUnit)
          index,
    ];
    return [
      for (final (index, first) in firsts.indexed)
        ..._section(
          name: switch (places[first].numberUnit) {
            NumberUnit.volume => l10n.volumes,
            NumberUnit.chapter => l10n.chapters,
            _ => firsts.length > 1 ? l10n.others : l10n.comics,
          },
          works: items.sublist(
            starts[first],
            index + 1 < firsts.length ? starts[firsts[index + 1]] : null,
          ),
          end: end,
          onLayout: (count, layout) => onLayout(starts[first], count, layout),
        ),
    ];
  }

  List<Widget> _section({
    required String name,
    required List<Work?> works,
    required double end,
    required void Function(int count, CoverGridLayout layout) onLayout,
  }) => [
    SliverToBoxAdapter(child: SectionHeading(name)),
    SliverWorkGrid(
      works,
      end: end,
      addressOf: (work) => Routes.read(work.id, series: id, search: search),
      onLayout: (layout) => onLayout(works.length, layout),
    ),
  ];
}

class _About extends StatelessWidget {
  const new(this.series, {required this.end});

  final SeriesDetails series;

  /// The space after every line.
  final double end;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final SeriesDetails(:firstYear, :lastYear) = series;
    final others = series.otherTitles.map((other) => other.title).toSet();
    return Padding(
      padding: EdgeInsetsDirectional.only(start: 24, end: end),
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
          UnsentNote(series: series.id),
        ],
      ),
    );
  }
}

/// How to read this series, when it differs from its library.
class _Mode extends StatelessWidget {
  const new(this.series, {required this.end});

  final String series;

  /// The space after the buttons.
  final double end;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeading(l10n.readingMode),
        Padding(
          padding: EdgeInsetsDirectional.only(start: 24, end: end),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: OwnModeButtons(
              (place: SettingsPlace.series, id: series),
              label: l10n.readingMode,
              noChoice: l10n.asInLibrary,
            ),
          ),
        ),
      ],
    );
  }
}
