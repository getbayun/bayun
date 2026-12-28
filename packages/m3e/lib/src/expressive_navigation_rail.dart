// Copyright 2024 The Android Open Source Project
// Copyright 2026 The Bayun contributors
// SPDX-License-Identifier: Apache-2.0
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//
// Changed from the original: a port to Flutter of WideNavigationRail.kt,
// NavigationItem.kt and the NavigationRail*Tokens.kt files of Compose Material
// 3. PROVENANCE.md has the exact versions and the differences.

import 'dart:math';
import 'dart:ui' show SemanticsRole, lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:m3e/src/spring.dart';
import 'package:material_ui/material_ui.dart';

/// One place in an [ExpressiveNavigationRail].
@immutable
class ExpressiveRailDestination {
  /// Creates a destination.
  const new({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.news,
  });

  /// The outlined icon, for a destination that isn't selected.
  final IconData icon;

  /// The filled version of [icon], so that colour isn't the only sign of the
  /// selected destination.
  final IconData selectedIcon;

  /// The name, always visible. Best a single word.
  final String label;

  /// What waits there, for a screen reader. Others see a dot on the icon.
  final String? news;
}

/// The navigation rail of Material 3 Expressive.
///
/// Collapsed, it shows the labels under the icons. Expanded, it is wider and
/// shows them next to the icons, inside the indicator.
///
/// See <https://m3.material.io/components/navigation-rail/overview>.
class ExpressiveNavigationRail extends StatelessWidget {
  /// Creates a rail that shows the destination at [selectedIndex] as current.
  const new({
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.expanded,
    this.menu,
    this.backgroundColor,
    this.topSpace = 44,
    super.key,
  });

  /// From three to seven places, says Material.
  final List<ExpressiveRailDestination> destinations;

  /// The index of the current destination.
  final int selectedIndex;

  /// Called with the index of the destination that the person chose.
  final ValueChanged<int> onDestinationSelected;

  /// Whether the labels are next to the icons.
  final bool expanded;

  /// The button above the destinations that changes [expanded].
  final Widget? menu;

  /// [ColorScheme.surface] by default.
  final Color? backgroundColor;

  /// Above [menu], or above the first destination without it.
  final double topSpace;

  static const _collapsedWidth = 96.0;
  static const _expandedWidth = 220.0;
  static const _maxWidth = 360.0;
  static const _menuSpace = 40.0;

  @override
  Widget build(BuildContext context) {
    final leftToRight = Directionality.of(context) == TextDirection.ltr;
    return Material(
      color: backgroundColor ?? Theme.of(context).colorScheme.surface,
      child: SafeArea(
        left: leftToRight,
        right: !leftToRight,
        child: Shortcuts(
          // In a browser Flutter only scrolls with the arrows.
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(
              TraversalDirection.up,
            ),
            SingleActivator(LogicalKeyboardKey.arrowDown):
                DirectionalFocusIntent(TraversalDirection.down),
          },
          child: SizedBox(
            height: double.infinity,
            child: SingleChildScrollView(
              primary: false,
              padding: EdgeInsets.only(top: topSpace),
              child: Spring(target: expanded ? 1 : 0, builder: _content),
            ),
          ),
        ),
      ),
    );
  }

  /// The rail at [expansion], from 0 (collapsed) to 1 (expanded).
  Widget _content(BuildContext context, double expansion) {
    final localizations = MaterialLocalizations.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: lerpDouble(_collapsedWidth, _expandedWidth, expansion)!,
        maxWidth: _maxWidth,
      ),
      // As wide as the widest label, so that large text isn't cut.
      child: IntrinsicWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (menu != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, _menuSpace),
                child: Align(alignment: _alignment(expansion), child: menu),
              ),
            Semantics(
              role: SemanticsRole.tabBar,
              container: true,
              explicitChildNodes: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, destination) in destinations.indexed)
                    _Destination(
                      destination: destination,
                      expansion: expansion,
                      selected: index == selectedIndex,
                      onTap: () => onDestinationSelected(index),
                      position: localizations.tabLabel(
                        tabIndex: index + 1,
                        tabCount: destinations.length,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// In the middle of a collapsed rail, at the start of an expanded one. At the
/// usual text size both are the same place, so nothing moves sideways.
AlignmentGeometry _alignment(double expansion) =>
    AlignmentDirectional(-expansion.clamp(0, 1).toDouble(), 0);

class _Destination extends StatefulWidget {
  const new({
    required this.destination,
    required this.expansion,
    required this.selected,
    required this.onTap,
    required this.position,
  });

  final ExpressiveRailDestination destination;
  final double expansion;
  final bool selected;
  final VoidCallback onTap;

  /// Such as "Tab 1 of 2".
  final String position;

  @override
  State<_Destination> createState() => _DestinationState();
}

class _DestinationState extends State<_Destination> {
  static const _collapsedHeight = 64.0;
  static const _collapsedGap = 4.0;
  static const _collapsedIndicatorHeight = 32.0;
  static const _expandedHeight = 56.0;
  static const _sideSpace = 20.0;
  static const _indicatorSpace = 16.0;
  static const _iconSize = 24.0;
  static const _labelBelowSpace = 4.0;
  static const _labelBesideSpace = 8.0;

  final GlobalKey _indicator = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final expansion = widget.expansion;
    final colors = Theme.of(context).colorScheme;
    // The label moves halfway, when it is folded and invisible.
    final below = expansion < 0.5;
    return Padding(
      padding: EdgeInsets.only(
        bottom: max(0, lerpDouble(_collapsedGap, 0, expansion)!),
      ),
      child: MergeSemantics(
        child: Semantics(
          role: SemanticsRole.tab,
          selected: widget.selected,
          child: Stack(
            children: [
              Material(
                type: MaterialType.transparency,
                child: _IndicatorInk(
                  indicator: _indicator,
                  onTap: widget.onTap,
                  color: colors.onSecondaryContainer,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: lerpDouble(
                        _collapsedHeight,
                        _expandedHeight,
                        expansion,
                      )!,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: _sideSpace,
                          ),
                          child: Align(
                            alignment: _alignment(expansion),
                            child: _iconInIndicator(
                              colors,
                              below ? null : _label(context, below: false),
                            ),
                          ),
                        ),
                        if (below) _label(context, below: true),
                      ],
                    ),
                  ),
                ),
              ),
              // A browser counts the tabs by itself.
              if (!kIsWeb) Semantics(label: widget.position),
            ],
          ),
        ),
      ),
    );
  }

  Widget _iconInIndicator(ColorScheme colors, Widget? label) => Stack(
    key: _indicator,
    children: [
      Positioned.fill(
        child: Spring(
          target: widget.selected ? 1 : 0,
          // Grows from the middle.
          builder: (context, size) => FractionallySizedBox(
            widthFactor: max(0, size),
            child: Ink(
              decoration: ShapeDecoration(
                shape: const StadiumBorder(),
                color: colors.secondaryContainer.withValues(
                  alpha: size.clamp(0, 1),
                ),
              ),
            ),
          ),
        ),
      ),
      ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: lerpDouble(
            _collapsedIndicatorHeight,
            _expandedHeight,
            widget.expansion,
          )!,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: _indicatorSpace),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                // A hint, so that it comes after the name.
                hint: widget.destination.news,
                child: Badge(
                  isLabelVisible: widget.destination.news != null,
                  child: Icon(
                    widget.selected
                        ? widget.destination.selectedIcon
                        : widget.destination.icon,
                    size: _iconSize,
                    color: widget.selected
                        ? colors.onSecondaryContainer
                        : colors.onSurfaceVariant,
                  ),
                ),
              ),
              if (label != null) Flexible(child: label),
            ],
          ),
        ),
      ),
    ],
  );

  /// The label [below] the icon or beside it, folded towards the icon while the
  /// rail changes.
  Widget _label(BuildContext context, {required bool below}) {
    final ThemeData(colorScheme: colors, :textTheme) = Theme.of(context);
    final unfolded = (2 * widget.expansion - 1).abs();
    return ClipRect(
      child: Align(
        alignment: below
            ? Alignment.topCenter
            : AlignmentDirectional.centerStart,
        heightFactor: below ? unfolded : null,
        widthFactor: below ? null : unfolded,
        child: Opacity(
          opacity: min(1, unfolded),
          alwaysIncludeSemantics: true,
          child: Padding(
            padding: below
                ? const EdgeInsets.fromLTRB(8, _labelBelowSpace, 8, 0)
                : const EdgeInsetsDirectional.fromSTEB(
                    _labelBesideSpace,
                    8,
                    0,
                    8,
                  ),
            child: Text(
              widget.destination.label,
              textAlign: below ? TextAlign.center : TextAlign.start,
              style: (below ? textTheme.labelMedium : textTheme.labelLarge)!
                  .copyWith(
                    color: switch ((widget.selected, below)) {
                      (false, _) => colors.onSurfaceVariant,
                      (true, true) => colors.secondary,
                      (true, false) => colors.onSecondaryContainer,
                    },
                  ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Reacts to a press anywhere on the child, but shows it only on [indicator].
class _IndicatorInk extends InkResponse {
  new({required this.indicator, required Color color, super.onTap, super.child})
    : super(
        containedInkWell: true,
        highlightShape: BoxShape.rectangle,
        customBorder: const StadiumBorder(),
        overlayColor: WidgetStateProperty.resolveWith(
          (states) => color.withValues(
            alpha:
                states.contains(WidgetState.hovered) &&
                    !states.contains(WidgetState.pressed)
                ? 0.08
                : 0.1,
          ),
        ),
      );

  /// The key of a widget inside the child.
  final GlobalKey indicator;

  @override
  RectCallback? getRectCallback(RenderBox referenceBox) => () {
    final box = indicator.currentContext!.findRenderObject()! as RenderBox;
    return MatrixUtils.transformRect(
      box.getTransformTo(referenceBox),
      Offset.zero & box.size,
    );
  };
}
