// SPDX-License-Identifier: MPL-2.0

import 'dart:math';

import 'package:bayun/data/page_thumbnails.dart';
import 'package:bayun/features/reader/page_thumbnail.dart';
import 'package:bayun/features/reader/reader_panel.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:design/design.dart';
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

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ReaderPanel(
      title: l10n.thumbnails,
      child: Expanded(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth - 2 * ReaderPanel.padding;
            final columns = max(1, ((width + _gap) / (_widest + _gap)).ceil());
            final tile = (width - (columns - 1) * _gap) / columns;
            final height = _Tile.heightAt(context, tile) + _gap;
            final row = widget.current.first ~/ columns;
            final rows = (widget.pageCount / columns).ceil();
            _scroll ??= ScrollController(
              // The current page in the middle, unless the list ends there.
              initialScrollOffset:
                  ((row + 0.5) * height - constraints.maxHeight / 2).clamp(
                    0,
                    max(0, rows * height - constraints.maxHeight),
                  ),
            );
            return Directionality(
              textDirection: widget.isRightToLeft
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              child: GridView.builder(
                controller: _scroll,
                padding: const EdgeInsets.symmetric(
                  horizontal: ReaderPanel.padding,
                ),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: _gap,
                  mainAxisExtent: height,
                ),
                itemCount: widget.pageCount,
                itemBuilder: (context, page) => _Tile(
                  thumbnails: widget.thumbnails,
                  page: page,
                  label: l10n.pageOf(page + 1, widget.pageCount),
                  isCurrent: widget.current.contains(page),
                  hasFocus: page == widget.current.first,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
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
