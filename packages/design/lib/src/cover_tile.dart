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
    this.detailIcon,
    this.progress = 0,
    this.onTap,
    this.action,
    super.key,
  });

  /// The cover, or `null` when there is none.
  final ImageProvider? image;

  /// The name, in two lines at most.
  final String title;

  /// What matters about it, such as "4 of 11 read". In two lines at most.
  final String detail;

  /// Stands before the last line of [detail], as high as its letters.
  final Icon? detailIcon;

  /// From 0, which has no bookmark, to 1.
  final double progress;

  /// Opens it.
  final VoidCallback? onTap;

  /// A small button on the lower corner of the cover, with its own name for a
  /// screen reader.
  final Widget? action;

  /// The space around the cover and the text, inside the highlight. To stand in
  /// line with a heading, a tile has to start this much before it.
  static const double padding = 8;

  static const double _space = 8;
  static const int _lines = 2;

  /// Covers of comics are 2:3. Another one keeps its proportions and stands on
  /// the same baseline.
  static const double heightToWidth = 3 / 2;

  /// How high a tile of this [width] is, also with large text.
  static double heightAt(BuildContext context, double width) =>
      coverHeightAt(width) + textHeight(context);

  /// How high the cover of a tile of this [width] is.
  static double coverHeightAt(double width) =>
      (width - 2 * padding) * heightToWidth;

  /// What a tile needs below and around its cover.
  static double textHeight(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    double height(TextStyle style) =>
        (scaler.scale(style.fontSize!) * style.height!).ceilToDouble();
    final lines = height(text.titleSmall!) + height(text.bodySmall!);
    return 2 * padding + _space + lines * _lines;
  }

  /// From the top of a line of the title to the line its letters stand on.
  static double _titleBaseline(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(text: 'A', style: Theme.of(context).textTheme.titleSmall),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final baseline = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    painter.dispose();
    return baseline;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final coverHeight = coverHeightAt(constraints.maxWidth);
      // The titles of a row stand on one line. The highlight wraps only what is
      // there, so a lower cover leaves no empty space inside it.
      final tile = Baseline(
        baseline: padding + coverHeight + _space + _titleBaseline(context),
        baselineType: TextBaseline.alphabetic,
        child: _content(context, coverHeight),
      );
      if (action == null) return tile;
      return Stack(
        fit: StackFit.passthrough,
        children: [
          tile,
          PositionedDirectional(
            // The bookmark is on the other side.
            start: padding,
            top: padding + coverHeight - kMinInteractiveDimension,
            child: action!,
          ),
        ],
      );
    },
  );

  InlineSpan _detail(ThemeData theme) {
    final icon = detailIcon;
    if (icon == null) return TextSpan(text: detail);
    final last = detail.lastIndexOf('\n') + 1;
    return TextSpan(
      children: [
        TextSpan(text: detail.substring(0, last)),
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: IconTheme.merge(
            data: IconThemeData(
              size: 14,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            child: icon,
          ),
        ),
        TextSpan(text: ' ${detail.substring(last)}'),
      ],
    );
  }

  Widget _content(BuildContext context, double coverHeight) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Semantics(
        button: onTap != null,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(padding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: coverHeight),
                  child: Center(
                    heightFactor: 1,
                    // It has no baseline, so the one of the title counts and
                    // not the one of an icon.
                    child: RotatedBox(
                      quarterTurns: 0,
                      child: _Cover(image: image, progress: progress),
                    ),
                  ),
                ),
                const SizedBox(height: _space),
                Text(
                  title,
                  maxLines: _lines,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                Text.rich(
                  _detail(theme),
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
      aspectRatio: 1 / CoverTile.heightToWidth,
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

/// One row of [CoverTile]s that scrolls sideways, also with a mouse. A short
/// one, because it builds all of them for screen readers.
///
/// When not all tiles fit, the last one on the screen is cut in half, so that
/// people see that there are more. A mouse also gets arrows.
class CoverRow extends StatefulWidget {
  /// Creates a row with [padding] at its ends.
  const new({required this.tiles, required this.padding, super.key});

  /// The tiles, from the start.
  final List<CoverTile> tiles;

  /// The space at both ends, which scrolls with the tiles.
  final double padding;

  static const double _width = 128 + 2 * CoverTile.padding;

  /// The width nearest to [_width] that shows a half of the last tile.
  static double _widthFor(double width, double padding, int count) {
    if (2 * padding + count * _width <= width) return _width;
    final space = width - padding;
    return space / (max(1, (space / _width - 0.5).round()) + 0.5);
  }

  @override
  State<CoverRow> createState() => _CoverRowState();
}

class _CoverRowState extends State<CoverRow> {
  final _scroll = ScrollController();
  bool _hasMouse = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Moves by the tiles that are wholly on the screen.
  void _move(int direction, double width) {
    final ScrollPosition(:pixels, :viewportDimension, :maxScrollExtent) =
        _scroll.position;
    final step = max(1, viewportDimension ~/ width) * width;
    final next = (pixels + direction * step).clamp(0.0, maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) return _scroll.jumpTo(next);
    _scroll.animateTo(
      next,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOutCubicEmphasized,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final CoverRow(:tiles, :padding) = widget;
      final width = CoverRow._widthFor(
        constraints.maxWidth,
        padding,
        tiles.length,
      );
      return MouseRegion(
        onEnter: (_) => setState(() => _hasMouse = true),
        onExit: (_) => setState(() => _hasMouse = false),
        child: Stack(
          children: [
            NotificationListener<ScrollMetricsNotification>(
              // Another width or other tiles can need other arrows.
              onNotification: (_) {
                if (_hasMouse) setState(() {});
                return false;
              },
              child: ScrollConfiguration(
                // On the web and on computers Flutter lets only a finger drag a
                // list.
                behavior: ScrollConfiguration.of(context)
                    .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
                child: SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: padding),
                  child: Row(
                    children: [
                      for (final tile in tiles)
                        SizedBox(
                          width: width,
                          height: CoverTile.heightAt(context, width),
                          child: tile,
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (_hasMouse) ...[_arrow(-1, width), _arrow(1, width)],
          ],
        ),
      );
    },
  );

  Widget _arrow(int direction, double width) => PositionedDirectional(
    start: direction < 0 ? 8 : null,
    end: direction > 0 ? 8 : null,
    top: 0,
    height: CoverTile.coverHeightAt(width) + 2 * CoverTile.padding,
    child: Center(
      child: ListenableBuilder(
        listenable: _scroll,
        builder: (context, child) => Visibility(
          visible: direction < 0
              ? _scroll.position.extentBefore > 0
              : _scroll.position.extentAfter > 0,
          child: child!,
        ),
        // A keyboard and a screen reader go from tile to tile.
        child: ExcludeSemantics(
          child: ExcludeFocus(
            child: IconButton.filledTonal(
              onPressed: () => _move(direction, width),
              icon: Icon(
                direction < 0 ? Icons.chevron_left : Icons.chevron_right,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
