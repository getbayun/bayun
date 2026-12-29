// SPDX-License-Identifier: MPL-2.0

import 'dart:math';

import 'package:bayun/data/page_thumbnails.dart';
import 'package:bayun/features/reader/page_thumbnail.dart';
import 'package:bayun/features/reader/reader_panel.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:design/design.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Shows all pages and gives the chosen one, counted from 0.
Future<int?> showPageGrid(
  BuildContext context, {
  required PageThumbnails thumbnails,
  required int pageCount,
  required List<int> current,
  required bool isRightToLeft,
}) => showReaderPanel(
  context,
  _PageGrid(
    thumbnails: thumbnails,
    pageCount: pageCount,
    current: current,
    isRightToLeft: isRightToLeft,
  ),
);

class _PageGrid extends StatefulWidget {
  const new({
    required this.thumbnails,
    required this.pageCount,
    required this.current,
    required this.isRightToLeft,
  });

  final PageThumbnails thumbnails;
  final int pageCount;

  /// The pages on the screen.
  final List<int> current;
  final bool isRightToLeft;

  @override
  State<_PageGrid> createState() => _PageGridState();
}

class _PageGridState extends State<_PageGrid> {
  static const _widest = 140.0;
  static const _gap = 8.0;
  ScrollController? _scroll;

  /// Whether a mouse or a finger has moved the list. A screen reader also moves
  /// it, and it would lose its place if the focus went elsewhere.
  bool _hasPointer = false;

  /// Known after the grid is laid out.
  late int _columns;
  late double _rowHeight;

  /// How many pages a button over the grid leads to.
  late final int _step = widget.pageCount <= 400 ? 20 : 50;
  late final ValueNotifier<int> _range = ValueNotifier(
    widget.current.first ~/ _step,
  );

  @override
  void dispose() {
    _scroll?.dispose();
    _range.dispose();
    super.dispose();
  }

  /// The range that someone looks at: at the top of the list its first row, at
  /// the end its last one.
  void _findRange() {
    final ScrollPosition(:pixels, :maxScrollExtent, :viewportDimension) =
        _scroll!.position;
    if (maxScrollExtent <= 0) return;
    final share = (pixels / maxScrollExtent).clamp(0, 1);
    final row = (pixels + viewportDimension * share) ~/ _rowHeight;
    _range.value = min(row * _columns, widget.pageCount - 1) ~/ _step;
  }

  void _goTo(int range) {
    final position = _scroll!.position;
    final row = range * _step ~/ _columns;
    _scroll!.jumpTo(min(row * _rowHeight, position.maxScrollExtent));
    // The last ones can be on the screen together.
    _range.value = range;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ReaderPanel(
      title: l10n.thumbnails,
      child: Expanded(
        child: Directionality(
          textDirection: widget.isRightToLeft
              ? TextDirection.rtl
              : TextDirection.ltr,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.pageCount > _step)
                ValueListenableBuilder(
                  valueListenable: _range,
                  builder: (context, range, _) => _Ranges(
                    pageCount: widget.pageCount,
                    step: _step,
                    current: range,
                    movesFocus: _hasPointer,
                    onChosen: _goTo,
                  ),
                ),
              Expanded(
                child: Listener(
                  onPointerDown: (_) => _hasPointer = true,
                  onPointerSignal: (_) => _hasPointer = true,
                  child: LayoutBuilder(builder: _grid),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _grid(BuildContext context, BoxConstraints constraints) {
    final l10n = AppLocalizations.of(context);
    final width = constraints.maxWidth - 2 * ReaderPanel.padding;
    _columns = max(1, ((width + _gap) / (_widest + _gap)).ceil());
    final tile = (width - (_columns - 1) * _gap) / _columns;
    _rowHeight = _Tile.heightAt(context, tile) + _gap;
    final row = widget.current.first ~/ _columns;
    final rows = (widget.pageCount / _columns).ceil();
    _scroll ??= ScrollController(
      // The current page in the middle, unless the list ends there.
      initialScrollOffset:
          ((row + 0.5) * _rowHeight - constraints.maxHeight / 2).clamp(
            0,
            max(0, rows * _rowHeight - constraints.maxHeight),
          ),
    )..addListener(_findRange);
    return GridView.builder(
      controller: _scroll,
      padding: const EdgeInsets.symmetric(horizontal: ReaderPanel.padding),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: _columns,
        crossAxisSpacing: _gap,
        mainAxisExtent: _rowHeight,
      ),
      itemCount: widget.pageCount,
      itemBuilder: (context, page) => _Tile(
        thumbnails: widget.thumbnails,
        page: page,
        label: l10n.pageOf(page + 1, widget.pageCount),
        isCurrent: widget.current.contains(page),
        hasFocus: page == widget.current.first,
      ),
    );
  }
}

/// Buttons that lead to a part of the pages, such as "21–40".
class _Ranges extends StatefulWidget {
  const new({
    required this.pageCount,
    required this.step,
    required this.current,
    required this.movesFocus,
    required this.onChosen,
  });

  final int pageCount;
  final int step;
  final int current;

  /// Whether the focus goes from one button to the next [current] one.
  final bool movesFocus;
  final ValueChanged<int> onChosen;

  @override
  State<_Ranges> createState() => _RangesState();
}

class _RangesState extends State<_Ranges> {
  final _scroll = ScrollController();
  late final List<FocusNode> _focus = [
    for (var page = 0; page < widget.pageCount; page += widget.step)
      FocusNode(),
  ];

  @override
  void initState() {
    super.initState();
    _show(Duration.zero);
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final node in _focus) {
      node.dispose();
    }
    super.dispose();
  }

  /// A usual wheel only scrolls up and down, and there is nothing else to
  /// scroll here.
  void _onWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dx != 0) return;
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (_) => _scroll.position.pointerScroll(event.scrollDelta.dy),
    );
  }

  @override
  void didUpdateWidget(_Ranges oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.current != oldWidget.current) {
      // Otherwise it would leave the screen with the old button.
      if (widget.movesFocus && _focus.any((node) => node.hasFocus)) {
        _focus[widget.current].requestFocus();
      }
      _show(
        MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
      );
    }
  }

  /// Brings the chosen button to the middle of the row.
  void _show(Duration duration) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chosen = mounted ? _focus[widget.current].context : null;
      if (chosen == null) return;
      Scrollable.ensureVisible(chosen, alignment: 0.5, duration: duration);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final _Ranges(:pageCount, :step, :current, :onChosen) = widget;
    return Listener(
      onPointerSignal: _onWheel,
      child: ScrollConfiguration(
        // On the web and on computers Flutter lets only a finger drag a list.
        behavior: ScrollConfiguration.of(context)
            .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(
            ReaderPanel.padding,
            0,
            ReaderPanel.padding,
            8,
          ),
          child: Row(
            spacing: 8,
            children: [
              for (var range = 0; range * step < pageCount; range++)
                _chip(
                  l10n,
                  first: range * step + 1,
                  last: min((range + 1) * step, pageCount),
                  isCurrent: range == current,
                  focusNode: _focus[range],
                  onChosen: () => onChosen(range),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(
    AppLocalizations l10n, {
    required int first,
    required int last,
    required bool isCurrent,
    required FocusNode focusNode,
    required VoidCallback onChosen,
  }) => ChoiceChip(
    label: Text(
      first == last ? '$first' : '$first–$last',
      semanticsLabel: l10n.pageRange(first, last),
      // Numbers go from left to right also in manga.
      textDirection: TextDirection.ltr,
    ),
    selected: isCurrent,
    focusNode: focusNode,
    // Without it the buttons don't change their width while the list moves.
    showCheckmark: false,
    onSelected: (_) => onChosen(),
  );
}

class _Tile extends StatelessWidget {
  const new({
    required this.thumbnails,
    required this.page,
    required this.label,
    required this.isCurrent,
    required this.hasFocus,
  });

  final PageThumbnails thumbnails;
  final int page;

  /// For a screen reader.
  final String label;
  final bool isCurrent;

  /// Whether the keyboard starts here.
  final bool hasFocus;

  static const _padding = 6.0;
  static const _space = 4.0;

  static double heightAt(BuildContext context, double width) {
    final style = Theme.of(context).textTheme.labelLarge!;
    final scaler = MediaQuery.textScalerOf(context);
    final text = scaler.scale(style.fontSize!) * style.height!;
    final image = (width - 2 * _padding) * CoverTile.heightToWidth;
    return image + _space + text.ceilToDouble() + 2 * _padding;
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final shape = BorderRadius.circular(12);
    return Align(
      alignment: Alignment.topCenter,
      child: Semantics(
        button: true,
        selected: isCurrent,
        label: label,
        child: InkWell(
          autofocus: hasFocus,
          borderRadius: shape,
          onTap: () => Navigator.pop(context, page),
          child: Container(
            foregroundDecoration: isCurrent
                ? BoxDecoration(
                    border: Border.all(color: colorScheme.primary, width: 3),
                    borderRadius: shape,
                  )
                : null,
            padding: const EdgeInsets.all(_padding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PageThumbnail(thumbnails, page),
                const SizedBox(height: _space),
                ExcludeSemantics(
                  child: Text('${page + 1}', style: textTheme.labelLarge),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
