// SPDX-License-Identifier: MPL-2.0

import 'package:m3e/m3e.dart';
import 'package:material_ui/material_ui.dart';

/// One of the main places of the app, such as the library.
@immutable
class Place {
  /// Creates a place with a [label] and an [icon].
  const new({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    this.news,
  });

  /// The name, always visible.
  final String label;

  /// The picture next to the name, outlined.
  final IconData icon;

  /// The filled version of [icon], for the current place.
  final IconData selectedIcon;

  /// What waits there, for a screen reader. Others see a dot on the icon.
  final String? news;
}

/// The frame of the main places: a bar at the bottom of a narrow window, a rail
/// at the side of a wide one (ADR-0031).
///
/// The rail is our own (ADR-0082) and the bar is the plain one from
/// `material_ui`. The ones from `material_3_expressive` 1.2.5 don't tell a
/// screen reader that a place can have the focus, and its rail says that it is
/// a menu (ADR-0035).
class MainNavigation extends StatefulWidget {
  /// Creates a frame around [child], which shows the place at [selected].
  const new({
    required this.places,
    required this.selected,
    required this.onSelected,
    required this.expandLabel,
    required this.collapseLabel,
    required this.child,
    super.key,
  });

  /// At least two places.
  final List<Place> places;

  /// The index of the current place.
  final int selected;

  /// Called with the index of the place that the person chose.
  final ValueChanged<int> onSelected;

  /// The name of the button that shows the labels next to the icons.
  final String expandLabel;

  /// The name of the button that puts them back under the icons.
  final String collapseLabel;

  /// The current place. It needs a [GlobalKey] to keep its state when the
  /// window crosses the breakpoint.
  final Widget child;

  /// Where Material ends the compact size of a window.
  static const breakpoint = 600.0;

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final place = FocusTraversalGroup(
      policy: _LeaveEmptyPlaces(),
      child: widget.child,
    );
    if (MediaQuery.widthOf(context) < MainNavigation.breakpoint) {
      return Scaffold(body: place, bottomNavigationBar: _bar(context));
    }
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      // The rail has the colour of the bar, and the place lies next to it on a
      // surface of its own.
      backgroundColor: colors.surfaceContainer,
      body: Row(
        children: [
          // A group, so that Tab goes through the whole rail before the place.
          FocusTraversalGroup(child: _rail(colors)),
          Expanded(
            child: SafeArea(
              left: false,
              right: false,
              bottom: false,
              child: Material(
                color: colors.surface,
                clipBehavior: Clip.antiAlias,
                borderRadius: const BorderRadiusDirectional.only(
                  topStart: Radius.circular(28),
                ),
                child: place,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _rail(ColorScheme colors) => ExpressiveNavigationRail(
    backgroundColor: colors.surfaceContainer,
    // Material says 44, but then the menu is lower than the way back, which is
    // in the first 64 dp of a screen.
    topSpace: 8,
    expanded: _expanded,
    menu: IconButton(
      tooltip: _expanded ? widget.collapseLabel : widget.expandLabel,
      icon: Icon(_expanded ? Icons.menu_open : Icons.menu),
      onPressed: () => setState(() => _expanded = !_expanded),
    ),
    selectedIndex: widget.selected,
    onDestinationSelected: widget.onSelected,
    destinations: [
      for (final place in widget.places)
        ExpressiveRailDestination(
          icon: place.icon,
          selectedIcon: place.selectedIcon,
          label: place.label,
          news: place.news,
        ),
    ],
  );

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
      selectedIndex: widget.selected,
      onDestinationSelected: widget.onSelected,
      destinations: [
        for (final place in widget.places)
          NavigationDestination(
            icon: _icon(place, place.icon),
            selectedIcon: _icon(place, place.selectedIcon),
            label: place.label,
          ),
      ],
    );
  }

  Widget _icon(Place place, IconData icon) => Semantics(
    // A hint, so that it comes after the name.
    hint: place.news,
    child: Badge(isLabelVisible: place.news != null, child: Icon(icon)),
  );
}

/// Lets Tab leave a place that has nothing to focus, such as an empty library.
/// Flutter would keep the focus inside the navigator of the place.
class _LeaveEmptyPlaces extends ReadingOrderTraversalPolicy {
  @override
  bool next(FocusNode currentNode) =>
      _scopeAround(currentNode)?.nextFocus() ?? super.next(currentNode);

  @override
  bool previous(FocusNode currentNode) =>
      _scopeAround(currentNode)?.previousFocus() ?? super.previous(currentNode);

  FocusScopeNode? _scopeAround(FocusNode node) {
    final scope = node.nearestScope!;
    return scope.traversalDescendants.isEmpty ? scope.enclosingScope : null;
  }
}
