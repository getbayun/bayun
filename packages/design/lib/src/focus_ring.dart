// SPDX-License-Identifier: MPL-2.0

import 'package:design/src/palette.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Draws one clear ring around whatever has the keyboard focus.
///
/// Material only tints a focused control, which is fainter than the 3:1 that
/// ADR-0063 requires. The ring has a dark and a light line, so one of them is
/// visible on every background, including a cover.
///
/// It belongs around the whole app, because it draws in the coordinates of the
/// window.
class FocusRing extends StatefulWidget {
  /// Creates a ring that follows the focus inside [child].
  const new({required this.child, super.key});

  /// The whole app.
  final Widget child;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  final _target = ValueNotifier<Rect?>(null);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_scheduleFrame);
    _followEveryFrame();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_scheduleFrame);
    _target.dispose();
    super.dispose();
  }

  void _scheduleFrame() => SchedulerBinding.instance.scheduleFrame();

  /// A control can move without a change of focus, for example while scrolling.
  /// This doesn't ask for frames, it only looks at those that happen anyway.
  void _followEveryFrame() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _target.value = _focusedRect();
      _followEveryFrame();
    });
  }

  Rect? _focusedRect() {
    final manager = FocusManager.instance;
    final focus = manager.primaryFocus;
    if (manager.highlightMode != FocusHighlightMode.traditional ||
        focus == null ||
        focus is FocusScopeNode) {
      return null;
    }
    // A text field shows its focus with its own, thicker border.
    if (focus.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return null;
    }
    final box = focus.context?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return focus.rect;
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: FocusRingPainter(_target),
    child: widget.child,
  );
}

/// Paints the ring of [FocusRing] around [target].
@visibleForTesting
class FocusRingPainter extends CustomPainter {
  /// Creates a painter that repaints when [target] changes.
  new(this.target) : super(repaint: target);

  /// The focused control in the coordinates of the window.
  final ValueNotifier<Rect?> target;

  static const _width = 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = target.value;
    if (rect == null) return;
    void line(double distance, Color color) => canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.inflate(distance),
        Radius.circular(6 + distance),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _width
        ..color = color,
    );
    line(_width / 2, Palette.light.text);
    line(_width * 3 / 2, Palette.light.surface);
  }

  @override
  bool shouldRepaint(FocusRingPainter oldDelegate) =>
      oldDelegate.target != target;
}
