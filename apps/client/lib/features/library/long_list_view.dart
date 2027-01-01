// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:math';

import 'package:bayun/features/library/long_list.dart';
import 'package:bayun/features/library/pull_to_refresh.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/load_problem.dart';
import 'package:design/design.dart';
import 'package:flutter/semantics.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Tells a [LongListView] where a grid with some of its items is.
typedef OnGridLayout = void Function(
  int first,
  int count,
  CoverGridLayout grid,
);

/// Scrolls through a [LongList] with a strip of its places, when it is long
/// enough to need one (ADR-0089).
class LongListView extends StatefulWidget {
  const new({
    required this.list,
    required this.places,
    required this.label,
    required this.onWanted,
    required this.onRetry,
    required this.onRefresh,
    required this.slivers,
    this.beginning,
    super.key,
  });

  /// `null` until it is loaded.
  final LongList<Object, Object>? list;

  /// The places of the list for the strip.
  final List<StripPlace> places;

  /// What stands before the list, if the strip leads there too.
  final StripPlace? beginning;

  /// What the strip does, for a screen reader.
  final String label;

  /// Asks for the items between two indexes.
  final Future<void> Function(int first, int last) onWanted;

  /// Tries again after an error.
  final VoidCallback onRetry;

  /// Loads everything again after someone pulls it down.
  final Future<void> Function() onRefresh;

  /// Builds everything that scrolls. `end` is the space to leave at the end of
  /// every row, and every grid with items of the list has to report its layout.
  final List<Widget> Function(double end, OnGridLayout onLayout) slivers;

  @override
  State<LongListView> createState() => _LongListViewState();
}

typedef _Grid = ({int first, int count, CoverGridLayout layout});

class _LongListViewState extends State<LongListView> {
  /// Before the first place of the list.
  static const _beginning = -1;

  /// The space at both sides of a screen.
  static const _margin = 24.0;

  /// A list is long when it has more than this many screens.
  static const _screens = 3;

  /// How long the list has to stand still before it loads what it shows.
  static const _pause = Duration(milliseconds: 120);

  final _scroll = ScrollController();
  final _content = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _grids = <int, _Grid>{};

  /// The place of the list on the screen, or [_beginning].
  final _current = ValueNotifier<int>(0);
  Timer? _loading;

  /// The item at the top of the screen.
  int _first = 0;

  /// Where the last jump ended. The strip stays at the chosen place until
  /// someone scrolls, also when the place begins in the middle of a row.
  double? _jumpedTo;
  double? _width;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(LongListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.list?.starts, oldWidget.list?.starts)) {
      _grids.clear();
      _jumpedTo = null;
      _current.value = 0;
    }
  }

  @override
  void dispose() {
    _loading?.cancel();
    _scroll.dispose();
    _content.dispose();
    _current.dispose();
    super.dispose();
  }

  void _lookAfterLayout() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_scroll.hasClients) return;
    _look();
    _load();
  });

  void _onScroll() {
    if (_scroll.offset != _jumpedTo) _jumpedTo = null;
    _look();
    _loading?.cancel();
    // What only flies past doesn't have to load.
    if (_jumpedTo != null ||
        _scroll.position.recommendDeferredLoading(context)) {
      _loading = Timer(_pause, _load);
    } else {
      _load();
    }
  }

  /// The items between two offsets, or `null` when there are none.
  (int, int)? _between(double top, double bottom) {
    int? from;
    int? to;
    for (final (:first, :count, :layout) in _grids.values) {
      if (layout.start + layout.heightOf(count) <= top ||
          layout.start >= bottom) {
        continue;
      }
      final start = first + max<int>(0, layout.indexAt(top));
      final end =
          first + min<int>(count, layout.indexAt(bottom) + layout.columns);
      from = min(from ?? start, start);
      to = max(to ?? 0, end - 1);
    }
    return from == null ? null : (from, to!);
  }

  /// Finds the current place.
  void _look() {
    final starts = widget.list?.starts;
    if (_jumpedTo != null || starts == null || starts.isEmpty) return;
    final ScrollPosition(:pixels, :viewportDimension, :maxScrollExtent) =
        _scroll.position;
    final start = _grids[0]?.layout.offsetOf(0) ?? 0;
    if (widget.beginning != null && pixels < start / 2) {
      _first = 0;
      _current.value = _beginning;
      return;
    }
    // A row that is mostly gone doesn't count.
    final row = _grids.values.firstOrNull?.layout.rowHeight ?? 0;
    final seen = _between(pixels + row * 0.4, pixels + viewportDimension);
    if (seen == null) return;
    final (first, last) = seen;
    _first = pixels <= 0 ? 0 : first;
    final isAtEnd = maxScrollExtent > 0 && pixels >= maxScrollExtent;
    final index = isAtEnd ? last : first;
    _current.value = starts.lastIndexWhere((start) => start <= index);
  }

  /// Asks for what is on the screen and one screen around it.
  void _load() {
    final ScrollPosition(:pixels, :viewportDimension) = _scroll.position;
    // First what someone looks at.
    for (final around in [0.0, viewportDimension]) {
      final seen = _between(
        pixels - around,
        pixels + viewportDimension + around,
      );
      if (seen case (final first, final last)) {
        unawaited(widget.onWanted(first, last));
      }
    }
  }

  void _goToPlace(int place) {
    _first = place == _beginning ? 0 : widget.list!.starts[place];
    // The first place of the list isn't at the top when something is before it.
    _goToFirst(isTop: place == _beginning || widget.beginning == null);
    _current.value = place;
  }

  /// Puts the row with the first item at the top.
  void _goToFirst({bool isTop = true}) {
    final grid = _grids.values
        .where((grid) => grid.first <= _first)
        .reduce((one, next) => next.first > one.first ? next : one);
    final offset = _first == 0 && isTop
        ? 0.0
        : min(
            grid.layout.offsetOf(_first - grid.first),
            _scroll.position.maxScrollExtent,
          );
    _jumpedTo = offset;
    _scroll.jumpTo(offset);
  }

  /// Another width moves everything, for example after a tablet was turned.
  void _keepPlace(double width) {
    final hasChanged = _width != null && _width != width;
    _width = width;
    if (!hasChanged || _first == 0) return;
    final first = _first;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _grids.isEmpty) return;
      _first = first;
      _goToFirst();
    });
  }

  /// Leads the keyboard from the strip to the first tile on the screen.
  void _focusFirst() {
    final top = (context.findRenderObject()! as RenderBox)
        .localToGlobal(Offset.zero)
        .dy;
    final tiles =
        _content.traversalDescendants
            .where((node) => node.rect.top >= top - 1)
            .toList()
          ..sort((one, next) => one.rect.top.compareTo(next.rect.top));
    if (tiles.isEmpty) return;
    tiles
        .where((node) => node.rect.top == tiles.first.rect.top)
        .reduce((one, next) => next.rect.left < one.rect.left ? next : one)
        .requestFocus();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final BoxConstraints(maxWidth: width, maxHeight: height) = constraints;
      _keepPlace(width);
      _lookAfterLayout();
      final layout = CoverGridLayout.of(
        context,
        width - _margin - IndexStrip.width,
      );
      final count = widget.list?.items.length ?? 0;
      final hasStrip =
          widget.places.length > 1 &&
          layout.heightOf(count) > height * _screens;
      return FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Stack(
          children: [
            _scrollView(hasStrip: hasStrip),
            if (hasStrip)
              PositionedDirectional(end: 0, top: 8, bottom: 8, child: _strip()),
            if (widget.list?.error case final error?)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _Problem(error, onRetry: widget.onRetry),
              ),
          ],
        ),
      );
    },
  );

  Widget _scrollView({required bool hasStrip}) => FocusTraversalOrder(
    order: const NumericFocusOrder(2),
    child: FocusTraversalGroup(
      child: Focus(
        focusNode: _content,
        child: Semantics(
          sortKey: const OrdinalSortKey(2),
          child: ScrollConfiguration(
            // The strip stands where a scroll bar would.
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: !hasStrip),
            child: PullToRefresh(
              onRefresh: widget.onRefresh,
              child: CustomScrollView(
                controller: _scroll,
                // A short list can be pulled down too.
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: widget.slivers(
                  hasStrip ? IndexStrip.width : _margin,
                  (first, count, layout) => _grids[first] = (
                    first: first,
                    count: count,
                    layout: layout,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// Comes before the list for a keyboard and a screen reader, or they would
  /// reach it only after thousands of tiles.
  Widget _strip() => FocusTraversalOrder(
    order: const NumericFocusOrder(1),
    child: Semantics(
      sortKey: const OrdinalSortKey(1),
      child: ValueListenableBuilder(
        valueListenable: _current,
        builder: (context, current, _) {
          final before = widget.beginning == null ? 0 : 1;
          final places = [?widget.beginning, ...widget.places];
          return IndexStrip(
            places: places,
            current: (current + before).clamp(0, places.length - 1),
            onChanged: (place) => _goToPlace(place - before),
            onDone: _focusFirst,
            label: widget.label,
          );
        },
      ),
    ),
  );
}

class _Problem extends StatelessWidget {
  const new(this.error, {required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: LoadProblem(
        error,
        onRetry: onRetry,
        onDownloads: () => context.go(Routes.downloads),
      ),
    ),
  );
}
