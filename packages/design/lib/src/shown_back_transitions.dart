// SPDX-License-Identifier: MPL-2.0

import 'package:material_ui/material_ui.dart';

/// The transitions of Android, without the back gesture on covered screens.
///
/// Flutter gives the gesture to the top screen of every navigator, also of one
/// under the reader or in a place that isn't shown. One gesture would close
/// them all.
///
/// During the gesture Flutter paints no background behind a screen. Those
/// without a [Scaffold] would mix with the screen below, so they get one here.
class ShownBackTransitionsBuilder extends PredictiveBackPageTransitionsBuilder {
  /// Creates the transitions.
  const new();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => Builder(
    builder: (context) {
      final navigator = Navigator.of(context).context;
      final isShown =
          TickerMode.valuesOf(context).enabled &&
          (ModalRoute.isCurrentOf(navigator) ?? true);
      return isShown
          ? super.buildTransitions(
              route,
              context,
              animation,
              secondaryAnimation,
              ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: child,
              ),
            )
          : const FadeForwardsPageTransitionsBuilder().buildTransitions(
              route,
              context,
              animation,
              secondaryAnimation,
              child,
            );
    },
  );
}
