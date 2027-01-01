// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:api_client/models.dart';
import 'package:bayun/data/covers.dart';
import 'package:bayun/data/new_chapters.dart';
import 'package:bayun/data/progress.dart';
import 'package:bayun/features/library/library_controllers.dart';
import 'package:bayun/features/library/long_list_view.dart';
import 'package:bayun/features/library/parts.dart';
import 'package:bayun/features/library/texts.dart';
import 'package:bayun/features/library/work_grid.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/new_web_version.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/section_heading.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:bayun/shared/unsent_note.dart';
import 'package:design/design.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// What to read next, and everything that the profile can read.
class LibraryScreen extends ConsumerWidget {
  const new({this.search = '', super.key});

  /// Shows only what has this text in a title. It comes from the address.
  final String search;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final provider = seriesProvider(search);
    final series = ref.watch(provider);
    final next = search.isEmpty ? _shownNext(ref) : const <NextWork>[];
    return SafeArea(
      bottom: false,
      child: LongListView(
        list: shownList(series),
        places: [
          for (final letter in shownList(series)?.places ?? <SeriesLetter>[])
            letterPlace(l10n, letter),
        ],
        beginning: next.isEmpty
            ? null
            : StripPlace(
                label: '',
                icon: Icons.schedule,
                name: l10n.continueReading,
                detail: l10n.comicCount(next.length),
              ),
        label: l10n.goToLetter,
        onWanted: ref.read(provider.notifier).want,
        onRetry: ref.read(provider.notifier).tryAgain,
        onRefresh: () {
          ref
            ..invalidate(provider)
            ..invalidate(singleWorksProvider(search))
            ..invalidate(nextWorksProvider)
            ..invalidate(lookingForNewProvider);
          return settled(ref.read(provider.future));
        },
        slivers: (end, onLayout) => [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: 24, end: end),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TopRow(child: ScreenHeading(l10n.libraryTitle)),
                  const NewWebVersion(),
                  _Search(search),
                ],
              ),
            ),
          ),
          if (next.isNotEmpty) SliverToBoxAdapter(child: _Next(next, end: end)),
          SliverLoad(
            items: series,
            onRetry: () => ref
              ..invalidate(provider)
              ..invalidate(nextWorksProvider),
            builder: (list) => SliverMainAxisGroup(
              slivers: [
                if (list.items.isNotEmpty) ...[
                  SliverToBoxAdapter(child: SectionHeading(l10n.series)),
                  _SeriesGrid(
                    list.items,
                    search: search,
                    end: end,
                    onLayout: (layout) =>
                        onLayout(0, list.items.length, layout),
                  ),
                ],
                SliverWhenNear(
                  child: _SingleWorks(
                    search,
                    isAlone: list.items.isEmpty,
                    end: end,
                  ),
                ),
              ],
            ),
          ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
        ],
      ),
    );
  }
}

/// Puts the text into the address, so that a refresh, the way back and a shared
/// link keep it (ADR-0031).
class _Search extends StatefulWidget {
  const new(this.text);

  final String text;

  @override
  State<_Search> createState() => _SearchState();
}

class _SearchState extends State<_Search> {
  late final _controller = TextEditingController(text: widget.text);
  late String _sent = widget.text;
  Timer? _pause;

  @override
  void didUpdateWidget(_Search oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Someone opened another address. Otherwise it is only the answer to what
    // was typed, and the field can already have more.
    if (widget.text != _sent) _controller.text = _sent = widget.text;
  }

  @override
  void dispose() {
    _pause?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// Whether no other screen covers this one. The address of the router can be
  /// that of a series that was closed right before a change of the place.
  bool get _isShown =>
      TickerMode.valuesOf(context).enabled &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      (ModalRoute.of(Navigator.of(context).context)?.isCurrent ?? true);

  void _searchSoon(String text) {
    _pause?.cancel();
    _pause = Timer(const Duration(milliseconds: 300), () {
      // This screen stays under a series and beside the settings. Someone who
      // went there meanwhile doesn't want to come back.
      if (!_isShown) {
        _controller.text = _sent;
        return;
      }
      _sent = text.trim();
      // Without a step in the history of the browser for every letter.
      Router.neglect(context, () => context.go(Routes.search(_sent)));
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ExpressiveSearchField(
          controller: _controller,
          label: l10n.searchLibrary,
          clearLabel: l10n.clearSearch,
          onChanged: _searchSoon,
        ),
      ),
    );
  }
}

/// Nothing while it loads for another profile. A problem shows under the list
/// of series.
List<NextWork> _shownNext(WidgetRef ref) =>
    switch (ref.watch(nextWorksProvider)) {
      AsyncData(:final value) => value,
      _ => const [],
    };

/// The started and the next works.
class _Next extends ConsumerWidget {
  const new(this.works, {required this.end});

  final List<NextWork> works;

  /// The space at the end, up to the row of covers.
  final double end;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final covers = ref.watch(coversProvider);
    final unsent = ref.watch(unsentProvider).works;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeading(l10n.continueReading),
        Padding(
          // Ends where the covers below end, when the strip of letters stands
          // there. Otherwise the row goes to the edge.
          padding: EdgeInsetsDirectional.only(end: end > 24 ? end : 0),
          child: CoverRow(
            padding: 24 - CoverTile.padding,
            tiles: [
              for (final NextWork(:work, :series) in works)
                CoverTile(
                  image: covers.of(work.cover),
                  title: series?.title ?? work.title,
                  detail: [
                    if (series != null) workName(l10n, work),
                    if (work.progress == null && unsent[work.id] == null)
                      l10n.nextToRead
                    else
                      workText(l10n, work, unsent: unsent[work.id]),
                  ].join('\n'),
                  detailIcon: unsent.containsKey(work.id)
                      ? Icon(unsentIcon, semanticLabel: l10n.notSentYet)
                      : null,
                  progress: workProgress(work, unsent: unsent[work.id]),
                  onTap: () => context.go(Routes.read(work.id)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SeriesGrid extends ConsumerWidget {
  const new(
    this.series, {
    required this.search,
    required this.end,
    required this.onLayout,
  });

  final List<Series?> series;
  final String search;

  /// The space after every row.
  final double end;
  final ValueChanged<CoverGridLayout> onLayout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final covers = ref.watch(coversProvider);
    return SliverPadding(
      padding: coverGridPadding(end),
      sliver: SliverCoverGrid(
        count: series.length,
        onLayout: onLayout,
        builder: (context, index) {
          final one = series[index];
          if (one == null) return const CoverPlaceholder();
          return CoverTile(
            image: covers.of(one.cover),
            title: one.title,
            detail: seriesText(
              l10n,
              count: one.workCount,
              read: one.readCount,
              volumes: one.volumeCount,
              chapters: one.chapterCount,
            ),
            progress: one.readCount / one.workCount,
            onTap: () => context.go(Routes.series(one.id, search: search)),
          );
        },
      ),
    );
  }
}

class _SingleWorks extends ConsumerWidget {
  const new(this.search, {required this.isAlone, required this.end});

  final String search;

  /// Whether there are no series before it.
  final bool isAlone;

  /// The space after every row.
  final double end;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final provider = singleWorksProvider(search);
    return SliverLoad(
      items: ref.watch(provider),
      onRetry: () => ref.invalidate(provider),
      builder: (loaded) => SliverMainAxisGroup(
        slivers: [
          if (loaded.items.isNotEmpty) ...[
            SliverToBoxAdapter(child: SectionHeading(l10n.singleComics)),
            SliverWorkGrid(
              loaded.items,
              end: end,
              addressOf: (work) => Routes.read(work.id, search: search),
            ),
          ] else if (isAlone)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    search.isEmpty
                        ? l10n.libraryEmpty
                        : l10n.nothingFound(search),
                  ),
                ),
              ),
            ),
          SliverMore(
            loaded: loaded,
            onMore: ref.read(provider.notifier).loadMore,
          ),
        ],
      ),
    );
  }
}
