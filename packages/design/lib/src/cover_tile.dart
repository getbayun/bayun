// SPDX-License-Identifier: MPL-2.0

import 'dart:math';

import 'package:design/src/palette.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';

/// A cover with its title and a line about it, for grids and rows of covers.
///
/// A red bookmark shows [progress] by its length, so [detail] has to say the
/// same in words (ADR-0030).
class CoverTile extends StatelessWidget {
  /// Creates a tile. Without [onTap] it only shows something.
  const new({
    required this.image,
    required this.title,
    required this.detail,
    this.progress = 0,
    this.onTap,
    super.key,
  });

  /// The cover, or `null` when there is none.
  final ImageProvider? image;

  /// The name, in two lines at most.
  final String title;

  /// What matters about it, such as "4 of 11 read". In two lines at most.
  final String detail;

  /// From 0, which has no bookmark, to 1.
  final double progress;

  /// Opens it.
  final VoidCallback? onTap;

  static const double _space = 8;
  static const int _lines = 2;

  /// Covers of comics are 2:3. Another one keeps its proportions and stands on
  /// the same baseline.
  static const double _heightToWidth = 3 / 2;

  /// How high a tile of this [width] is, also with large text.
  static double heightAt(BuildContext context, double width) {
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    double height(TextStyle style) =>
        (scaler.scale(style.fontSize!) * style.height!).ceilToDouble();
    final lines = height(text.titleSmall!) + height(text.bodySmall!);
    return width * _heightToWidth + 2 * _space + lines * _lines;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Semantics(
        button: onTap != null,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 1 / _heightToWidth,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: _Cover(image: image, progress: progress),
                ),
              ),
              const SizedBox(height: _space),
              Text(
                title,
                maxLines: _lines,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
              Text(
                detail,
                maxLines: _lines,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall!.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const new({required this.image, required this.progress});

  final ImageProvider? image;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final missing = AspectRatio(
      aspectRatio: 1 / CoverTile._heightToWidth,
      child: ColoredBox(
        color: colors.surfaceContainerHighest,
        child: Icon(
          Icons.menu_book_outlined,
          size: 40,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: CustomPaint(
        foregroundPainter: progress > 0
            ? BookmarkPainter(
                progress: progress,
                color: Palette.of(context).bookmark,
              )
            : null,
        child: image == null
            ? missing
            : Image(
                image: image!,
                excludeFromSemantics: true,
                frameBuilder: (context, child, frame, _) =>
                    frame == null ? missing : child,
                errorBuilder: (context, error, _) => missing,
              ),
      ),
    );
  }
}

/// Paints the bookmark that hangs from the top of a cover.
@visibleForTesting
class BookmarkPainter extends CustomPainter {
  /// Creates a painter for a [progress] above 0.
  const new({required this.progress, required this.color});

  /// The share that is read, up to 1.
  final double progress;

  /// The colour of the bookmark.
  final Color color;

  /// A light line around it, so that it stands out on any cover.
  static const _outline = 2.0;

  /// The bookmark on a cover of this [size]. A short one still looks like a
  /// bookmark, so the first pages look alike.
  Rect place(Size size) {
    final width = size.width * 0.14;
    final height = max(size.height * min(progress, 1), width * 1.5);
    return Rect.fromLTWH(size.width - width * 1.8, 0, width, height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final place = this.place(size);
    final path = Path()
      ..moveTo(place.left, -_outline)
      ..lineTo(place.left, place.bottom)
      ..lineTo(place.center.dx, place.bottom - place.width / 2)
      ..lineTo(place.right, place.bottom)
      ..lineTo(place.right, -_outline)
      ..close();
    canvas
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _outline * 2
          ..strokeJoin = StrokeJoin.round
          ..color = Palette.light.surface,
      )
      ..drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(BookmarkPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

/// Rows of [CoverTile]s that fill the width, for a [CustomScrollView]. It
/// builds only those near the screen.
class SliverCoverGrid extends StatelessWidget {
  /// Creates a grid of [count] tiles from [builder].
  const new({required this.count, required this.builder, super.key});

  /// How many tiles there are.
  final int count;

  /// Builds the tile at an index.
  final IndexedWidgetBuilder builder;

  static const _widest = 168.0;
  static const _gap = 16.0;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final space = constraints.crossAxisExtent + _gap;
      final columns = max(2, (space / (_widest + _gap)).ceil());
      return SliverGrid.builder(
        itemCount: count,
        itemBuilder: builder,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: _gap,
          mainAxisSpacing: _gap,
          mainAxisExtent: CoverTile.heightAt(context, space / columns - _gap),
        ),
      );
    },
  );
}

/// One row of [CoverTile]s that scrolls sideways, also with a mouse. A short
/// one, because it builds all of them for screen readers.
class CoverRow extends StatelessWidget {
  /// Creates a row with [padding] at its ends.
  const new({required this.tiles, required this.padding, super.key});

  /// The tiles, from the start.
  final List<CoverTile> tiles;

  /// The space at both ends, which scrolls with the tiles.
  final double padding;

  static const _width = 128.0;
  static const _gap = 16.0;

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    // On the web and on computers Flutter lets only a finger drag a list.
    behavior: ScrollConfiguration.of(context)
        .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: padding),
      child: Row(
        spacing: _gap,
        children: [
          for (final tile in tiles)
            SizedBox(
              width: _width,
              height: CoverTile.heightAt(context, _width),
              child: tile,
            ),
        ],
      ),
    ),
  );
}
