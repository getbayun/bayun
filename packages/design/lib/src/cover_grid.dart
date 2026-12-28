// SPDX-License-Identifier: MPL-2.0

import 'dart:math';

import 'package:design/src/cover_tile.dart';
import 'package:material_ui/material_ui.dart';

/// Where the tiles of a [SliverCoverGrid] are.
@immutable
class CoverGridLayout {
  const new _({
    required this.columns,
    required this.rowHeight,
    required this.start,
  });

  /// The layout of a grid of this [width], which begins at [start].
  factory of(BuildContext context, double width, {double start = 0}) {
    final columns = max(2, (width / _widest).ceil());
    return CoverGridLayout._(
      columns: columns,
      rowHeight: CoverTile.heightAt(context, width / columns),
      start: start,
    );
  }

  static const double _widest = 168 + 2 * CoverTile.padding;

  /// How many tiles stand next to each other.
  final int columns;

  /// How high a row is.
  final double rowHeight;

  /// How far the first row is from the beginning of everything that scrolls.
  final double start;

  /// How high [count] tiles are together.
  double heightOf(int count) => (count / columns).ceil() * rowHeight;

  /// Where the row with the tile at [index] begins.
  double offsetOf(int index) => start + index ~/ columns * rowHeight;

  /// The first tile of the row at [offset]. Less than 0 before the grid.
  int indexAt(double offset) =>
      ((offset - start) / rowHeight).floor() * columns;
}

/// A grid of covers with as many columns as fit, at least two.
class SliverCoverGrid extends StatelessWidget {
  /// Creates a grid of [count] tiles from [builder].
  const new({
    required this.count,
    required this.builder,
    this.onLayout,
    super.key,
  });

  /// How many tiles there are.
  final int count;

  /// Builds the tile at an index.
  final IndexedWidgetBuilder builder;

  /// Hears about every change of the layout, while it happens. It must not
  /// rebuild anything.
  final ValueChanged<CoverGridLayout>? onLayout;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final layout = CoverGridLayout.of(
        context,
        constraints.crossAxisExtent,
        start: constraints.precedingScrollExtent,
      );
      onLayout?.call(layout);
      return SliverGrid.builder(
        itemCount: count,
        itemBuilder: builder,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: layout.columns,
          mainAxisExtent: layout.rowHeight,
        ),
      );
    },
  );
}

/// Stands where a [CoverTile] will be. A screen reader doesn't see it.
class CoverPlaceholder extends StatelessWidget {
  /// Creates an empty cover.
  const new({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(CoverTile.padding),
    child: Align(
      alignment: Alignment.topCenter,
      child: AspectRatio(
        aspectRatio: 1 / CoverTile.heightToWidth,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
    ),
  );
}
