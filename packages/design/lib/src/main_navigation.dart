// SPDX-License-Identifier: MPL-2.0

import 'package:material_ui/material_ui.dart';

/// One of the main places of the app, such as the library.
@immutable
class Place {
  /// Creates a place with a [label] and an [icon].
  const new({required this.label, required this.icon});

  /// The name, always visible.
  final String label;

  /// The picture next to the name.
  final IconData icon;
}

/// The frame of the main places: a bar at the bottom of a narrow window, a rail
/// at the side of a wide one (ADR-0031).
///
/// These are the plain ones from `material_ui`. The ones from
/// `material_3_expressive` 1.2.5 don't tell a screen reader that a place can
/// have the focus, and its rail says that it is a menu (ADR-0035).
class MainNavigation extends StatelessWidget {
  /// Creates a frame around [child], which shows the place at [selected].
  const new({
    required this.places,
    required this.selected,
    required this.onSelected,
    required this.child,
    super.key,
  });

  /// At least two places.
  final List<Place> places;

  /// The index of the current place.
  final int selected;

  /// Called with the index of the place that the person chose.
  final ValueChanged<int> onSelected;

  /// The current place. It needs a [GlobalKey] to keep its state when the
  /// window crosses the breakpoint.
  final Widget child;

  /// Where Material ends the compact size of a window.
  static const breakpoint = 600.0;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.widthOf(context) < breakpoint) {
      return Scaffold(body: child, bottomNavigationBar: _bar(context));
    }
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            labelType: NavigationRailLabelType.all,
            scrollable: true,
            selectedIndex: selected,
            onDestinationSelected: onSelected,
            destinations: [
              for (final place in places)
                NavigationRailDestination(
                  icon: Icon(place.icon),
                  label: Text(place.label),
                ),
            ],
          ),
          Expanded(child: child),
        ],
      ),
    );
  }

  Widget _bar(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium!;
    final size = style.fontSize!;
    final wanted = MediaQuery.textScalerOf(context).scale(size);
    // The bar from Material enlarges its labels to 130% at most. The rest has
    // to be in the style, and the bar has to grow with it (ADR-0063).
    // shortcut: a label has one line. Four places at 200% on the narrowest
    // phones need a second one, so look again when Downloads and Shelf appear.
    const limit = 1.3;
    final missing = wanted > size * limit ? wanted / (size * limit) : 1.0;
    return NavigationBar(
      height: 80 + (wanted - size) * style.height!,
      labelTextStyle: WidgetStatePropertyAll(
        style.copyWith(fontSize: size * missing),
      ),
      selectedIndex: selected,
      onDestinationSelected: onSelected,
      destinations: [
        for (final place in places)
          NavigationDestination(icon: Icon(place.icon), label: place.label),
      ],
    );
  }
}
