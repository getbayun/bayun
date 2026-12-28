// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

/// Moves a value to [target] on the default spatial spring of Material 3
/// Expressive, or at once when the system asks for reduced motion.
///
/// The spring goes a little past the target before it settles, so the builder
/// also gets values slightly below 0 or above 1.
class Spring extends StatefulWidget {
  /// Creates a spring that rests at [target] from the start.
  const new({required this.target, required this.builder, super.key});

  /// Where the value goes.
  final double target;

  /// Builds a widget for the current value.
  final Widget Function(BuildContext context, double value) builder;

  @override
  State<Spring> createState() => _SpringState();
}

class _SpringState extends State<Spring> with SingleTickerProviderStateMixin {
  late final AnimationController _value = AnimationController.unbounded(
    value: widget.target,
    vsync: this,
  );

  @override
  void didUpdateWidget(Spring oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.target == oldWidget.target) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _value.value = widget.target;
      return;
    }
    // A change halfway keeps the position and the speed.
    _value.animateWith(
      SpringSimulation(
        Springs.expressiveDefaultSpatial,
        _value.value,
        widget.target,
        _value.velocity,
        snapToEnd: true,
      ),
    );
  }

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _value,
    builder: (context, _) => widget.builder(context, _value.value),
  );
}
