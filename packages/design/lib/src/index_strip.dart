// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:math';

import 'package:design/src/drop_shape.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A place that an [IndexStrip] leads to.
@immutable
class StripPlace {
  /// Creates a place.
  const new({
    required this.label,
    required this.name,
    required this.detail,
    this.icon,
    this.startsGroup = false,
  });

  /// What the strip shows, such as "M" or "41".
  final String label;

  /// Shown instead of the [label].
  final IconData? icon;

  /// The whole name, such as "Volumes 41–50".
  final String name;

  /// How much is there, such as "10 volumes".
  final String detail;

  /// Whether a line separates it from the places before it.
  final bool startsGroup;
}

/// A strip of letters or numbers along a long list, which leads to its places
/// (ADR-0089).
///
/// Dragging and touching choose a place, and a bubble shaped like a drop points
/// at it and says which one it is. For a keyboard and a screen reader the whole
/// strip is one slider. Material has no such component, so its bubble has the
/// colours of the one of a Material slider.
class IndexStrip extends StatefulWidget {
  /// Creates a strip. It fills the height it gets and is [width] wide, but its
  /// bubble covers what is before it.
  const new({
    required this.places,
    required this.current,
    required this.onChanged,
    required this.label,
    this.onDone,
    super.key,
  });

  /// The places in the order of the list. There is at least one.
  final List<StripPlace> places;

  /// The place where the list is.
  final int current;

  /// Asks the list to go to a place.
  final ValueChanged<int> onChanged;

  /// What the strip does, for a screen reader.
  final String label;

  /// Someone pressed Enter on the strip and wants to go on in the list.
  final VoidCallback? onDone;

  /// How wide it is, which is also the width of its target.
  static const double width = 48;

  @override
  State<IndexStrip> createState() => _IndexStripState();
}

class _IndexStripState extends State<IndexStrip> {
  static const _bubbleTime = Duration(milliseconds: 900);

  final _focus = FocusNode();
  Timer? _hiding;
  bool _isBubbleShown = false;
  bool _isDragged = false;

  @override
  void dispose() {
    _hiding?.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _choose(int index) {
    final chosen = index.clamp(0, widget.places.length - 1);
    if (chosen != widget.current) {
      if (_isDragged) unawaited(HapticFeedback.selectionClick());
      widget.onChanged(chosen);
    }
    _hiding?.cancel();
    if (!_isDragged) _hideSoon();
    if (!_isBubbleShown) setState(() => _isBubbleShown = true);
  }

  void _hideSoon() => _hiding = Timer(
    _bubbleTime,
    () => setState(() => _isBubbleShown = false),
  );

  void _drag(Offset position) {
    _isDragged = true;
    final height = context.size!.height;
    _choose((position.dy / height * widget.places.length).floor());
  }

  void _stopDragging() {
    if (!_isDragged) return;
    _isDragged = false;
    _hiding?.cancel();
    _hideSoon();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      widget.onDone?.call();
      return KeyEventResult.handled;
    }
    final current = widget.current;
    final next = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown ||
      LogicalKeyboardKey.arrowRight => current + 1,
      LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.arrowLeft => current - 1,
      LogicalKeyboardKey.pageDown => current + 5,
      LogicalKeyboardKey.pageUp => current - 5,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => widget.places.length - 1,
      _ => null,
    };
    if (next == null) return KeyEventResult.ignored;
    _choose(next);
    return KeyEventResult.handled;
  }

  String _describe(int index) {
    final place = widget.places[index];
    return '${place.name}, ${place.detail}';
  }

  @override
  Widget build(BuildContext context) {
    final StripPlace(:name, :detail) = widget.places[widget.current];
    final hasNext = widget.current < widget.places.length - 1;
    return SizedBox(
      width: IndexStrip.width,
      child: Semantics(
        container: true,
        slider: true,
        enabled: true,
        label: widget.label,
        value: _describe(widget.current),
        increasedValue: hasNext ? _describe(widget.current + 1) : null,
        decreasedValue: widget.current > 0
            ? _describe(widget.current - 1)
            : null,
        onIncrease: hasNext ? () => _choose(widget.current + 1) : null,
        onDecrease: widget.current > 0
            ? () => _choose(widget.current - 1)
            : null,
        child: Focus(
          focusNode: _focus,
          onKeyEvent: _onKey,
          child: ExcludeSemantics(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragDown: (details) => _drag(details.localPosition),
              onVerticalDragUpdate: (details) => _drag(details.localPosition),
              onVerticalDragEnd: (_) => _stopDragging(),
              onVerticalDragCancel: _stopDragging,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final height = constraints.maxHeight;
                  final share = height / widget.places.length;
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: _Labels(widget.places, widget.current, share),
                      ),
                      Positioned.fill(
                        child: CustomSingleChildLayout(
                          delegate: _BesidePlace(
                            (widget.current + 0.5) * share,
                            Directionality.of(context),
                          ),
                          child: _Bubble(
                            name: name,
                            detail: detail,
                            isShown: _isBubbleShown,
                            shape: DropShape(
                              place: (widget.current + 0.5) * share,
                              length: height,
                              side: switch (Directionality.of(context)) {
                                TextDirection.ltr => AxisDirection.right,
                                TextDirection.rtl => AxisDirection.left,
                              },
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Labels extends StatelessWidget {
  const new(this.places, this.current, this.share);

  final List<StripPlace> places;
  final int current;

  /// The height for one place.
  final double share;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelMedium!;
    final line = MediaQuery.textScalerOf(context).scale(style.fontSize!) * 1.5;
    // When not all labels fit, the ones between them are dots.
    final step = max(1, (line / share).ceil());
    return Column(
      children: [
        for (final (index, place) in places.indexed)
          SizedBox(
            height: share,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: place.startsGroup
                    ? Border(top: BorderSide(color: colors.outlineVariant))
                    : null,
              ),
              child: OverflowBox(
                minHeight: 0,
                maxHeight: line,
                child: index == current
                    ? _Label(
                        place,
                        style.copyWith(color: colors.onPrimary),
                        background: colors.primary,
                      )
                    : index % step == 0 && (index - current).abs() >= step / 2
                    ? _Label(
                        place,
                        style.copyWith(color: colors.onSurfaceVariant),
                      )
                    : _Dot(colors.onSurfaceVariant),
              ),
            ),
          ),
      ],
    );
  }
}

class _Label extends StatelessWidget {
  const new(this.place, this.style, {this.background});

  final StripPlace place;
  final TextStyle style;
  final Color? background;

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      constraints: const BoxConstraints(minWidth: 26),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: ShapeDecoration(
        color: background,
        shape: const StadiumBorder(),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: place.icon == null
            ? Text(place.label, maxLines: 1, style: style)
            : Icon(place.icon, size: 16, color: style.color),
      ),
    ),
  );
}

class _Dot extends StatelessWidget {
  const new(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox.square(
      dimension: 4,
      child: DecoratedBox(
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    ),
  );
}

class _Bubble extends StatelessWidget {
  const new({
    required this.name,
    required this.detail,
    required this.isShown,
    required this.shape,
  });

  final String name;
  final String detail;
  final bool isShown;
  final ShapeBorder shape;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onInverseSurface;
    // It may be as wide as the list, but not wider.
    final widest = MediaQuery.sizeOf(context).width - IndexStrip.width - 48;
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: isShown ? 1 : 0,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 150),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: min(widest, 360)),
          // Not a Material, because that one changes its shape with a delay.
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: theme.colorScheme.inverseSurface,
              shape: shape,
            ),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                24,
                12,
                24 + DropShape.tip,
                12,
              ),
              child: Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    name,
                    style: theme.textTheme.titleLarge!.copyWith(color: color),
                  ),
                  Text(
                    detail,
                    style: theme.textTheme.bodyMedium!.copyWith(color: color),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Puts the bubble before the strip, at the height of the chosen place.
class _BesidePlace extends SingleChildLayoutDelegate {
  const new(this.place, this.direction);

  final double place;
  final TextDirection direction;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      const BoxConstraints();

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    direction == TextDirection.ltr ? -childSize.width : size.width,
    DropShape.startOf(place, childSize.height, size.height),
  );

  @override
  bool shouldRelayout(_BesidePlace oldDelegate) =>
      place != oldDelegate.place || direction != oldDelegate.direction;
}
