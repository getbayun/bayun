// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:api_client/models.dart';
import 'package:bayun/data/covers.dart';
import 'package:bayun/features/library/library_controllers.dart';
import 'package:bayun/features/library/parts.dart';
import 'package:bayun/features/library/texts.dart';
import 'package:bayun/features/library/work_grid.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/section_heading.dart';
import 'package:bayun/shared/top_row.dart';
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
    final series = ref.watch(seriesProvider(search));
    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            sliver: SliverList.list(
              children: [
                TopRow(child: ScreenHeading(l10n.libraryTitle)),
                _Search(search),
              ],
            ),
          ),
          if (search.isEmpty) const SliverToBoxAdapter(child: _Next()),
          SliverLoad(
            items: series,
            onRetry: () => ref.invalidate(seriesProvider(search)),
            builder: (loaded) => SliverMainAxisGroup(
              slivers: [
                if (loaded.items.isNotEmpty) ...[
                  SliverToBoxAdapter(child: SectionHeading(l10n.series)),
                  _SeriesGrid(loaded.items, search: search),
                ],
                SliverMore(
                  loaded: loaded,
                  onMore: ref.read(seriesProvider(search).notifier).loadMore,
                ),
              ],
            ),
          ),
          // Series can come in many parts, and these stand after the last one.
          if (series case AsyncData(value: Loaded(:final items, next: null)))
            _SingleWorks(search, isAlone: items.isEmpty),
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

  void _searchSoon(String text) {
    _pause?.cancel();
    _pause = Timer(const Duration(milliseconds: 300), () {
      // This screen stays under a series and beside the settings. Someone who
      // went there meanwhile doesn't want to come back.
      final router = GoRouter.of(context);
      if (router.state.uri.path != Routes.library) {
        _controller.text = _sent;
        return;
      }
      _sent = text.trim();
      // Without a step in the history of the browser for every letter.
      Router.neglect(context, () => router.go(Routes.search(_sent)));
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

/// The started and the next works. It isn't here without them, and a problem
/// shows under the list of series.
class _Next extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final next = ref.watch(nextWorksProvider);
    if (next is! AsyncData<List<NextWork>> || next.value.isEmpty) {
      return const SizedBox.shrink();
    }
    final covers = ref.watch(coversProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeading(l10n.continueReading),
        CoverRow(
          padding: 24 - CoverTile.padding,
          tiles: [
            for (final NextWork(:work, :series) in next.value)
              CoverTile(
                image: covers.of(work.cover),
                title: series?.title ?? work.title,
                detail: [
                  if (series != null) workName(l10n, work),
                  if (work.progress == null)
                    l10n.nextToRead
                  else
                    workText(l10n, work),
                ].join('\n'),
                progress: workProgress(work),
                // The reader will open from here, once the app has it.
                onTap: series == null
                    ? null
                    : () => context.go(Routes.series(series.id)),
              ),
          ],
        ),
      ],
    );
  }
}

class _SeriesGrid extends ConsumerWidget {
  const new(this.series, {required this.search});

  final List<Series> series;
  final String search;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final covers = ref.watch(coversProvider);
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 24 - CoverTile.padding),
      sliver: SliverCoverGrid(
        count: series.length,
        builder: (context, index) {
          final one = series[index];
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
  const new(this.search, {required this.isAlone});

  final String search;

  /// Whether there are no series before it.
  final bool isAlone;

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
            SliverWorkGrid(loaded.items),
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
