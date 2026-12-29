// Copyright 2022 The Android Open Source Project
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
// Changed from the original: the sizes and shapes of ButtonGroup.kt and
// ConnectedButtonGroupSmallTokens.kt of Compose Material 3 on the radio buttons
// of Flutter. PROVENANCE.md has the exact version and README.md the
// differences.

import 'package:material_ui/material_ui.dart';

/// Connected buttons of Material 3 Expressive, to choose one of a few values.
///
/// For a keyboard and a screen reader they are radio buttons: Tab goes to the
/// group and the arrows choose. Buttons are equally wide, and when a label
/// doesn't fit they stand below each other.
class ConnectedButtons<T extends Object> extends StatefulWidget {
  /// Creates a group. Nothing is chosen when [selected] is `null`.
  const new({
    required this.label,
    required this.values,
    required this.selected,
    required this.onChanged,
    super.key,
  });

  /// What someone chooses, for a screen reader.
  final String label;

  /// The names of the values, in their order.
  final Map<T, String> values;

  /// The chosen value.
  final T? selected;

  /// Asks for another value.
  final ValueChanged<T> onChanged;

  @override
  State<ConnectedButtons<T>> createState() => _ConnectedButtonsState<T>();
}

class _ConnectedButtonsState<T extends Object>
    extends State<ConnectedButtons<T>> {
  static const _betweenSpace = 2.0;

  final _focus = <T, FocusNode>{};

  @override
  void dispose() {
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  /// Whether every label fits in one line of a button of this [width].
  bool _fits(BuildContext context, double width) {
    final style = Theme.of(context).textTheme.labelLarge;
    return widget.values.values.every((label) {
      final text = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final textWidth = text.width;
      text.dispose();
      return textWidth.ceil() + 2 * _Button.sidePadding <= width;
    });
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: widget.label,
    child: RadioGroup<T>(
      groupValue: widget.selected,
      onChanged: (value) {
        if (value != null) widget.onChanged(value);
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final count = widget.values.length;
          final width =
              (constraints.maxWidth - (count - 1) * _betweenSpace) / count;
          final isRow = _fits(context, width);
          final buttons = [
            for (final (index, MapEntry(:key, :value))
                in widget.values.entries.indexed)
              _Button<T>(
                value: key,
                label: value,
                isRow: isRow,
                isFirst: index == 0,
                isLast: index == count - 1,
                focusNode: _focus.putIfAbsent(key, FocusNode.new),
              ),
          ];
          return isRow
              ? Row(
                  spacing: _betweenSpace,
                  children: [
                    for (final button in buttons) Expanded(child: button),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: _betweenSpace,
                  children: buttons,
                );
        },
      ),
    ),
  );
}

class _Button<T extends Object> extends StatelessWidget {
  const new({
    required this.value,
    required this.label,
    required this.isRow,
    required this.isFirst,
    required this.isLast,
    required this.focusNode,
  });

  final T value;
  final String label;
  final bool isRow;
  final bool isFirst;
  final bool isLast;
  final FocusNode focusNode;

  static const sidePadding = 12.0;

  /// The smallest target of Material. Buttons below each other are as high, so
  /// that they lie close together.
  static const _target = 48.0;
  double get _height => isRow ? 40 : _target;
  static const _innerCorner = 8.0;
  static const _pressedInnerCorner = 4.0;

  BorderRadiusDirectional _corners({
    required bool isSelected,
    required bool isPressed,
  }) {
    final outer = Radius.circular(_height / 2);
    final inner = isPressed
        ? const Radius.circular(_pressedInnerCorner)
        : isSelected
        ? outer
        : const Radius.circular(_innerCorner);
    final start = isFirst ? outer : inner;
    final end = isLast ? outer : inner;
    return isRow
        ? BorderRadiusDirectional.horizontal(start: start, end: end)
        : BorderRadiusDirectional.vertical(top: start, bottom: end);
  }

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: RawRadio<T>(
      value: value,
      groupRegistry: RadioGroup.maybeOf<T>(context),
      enabled: true,
      toggleable: false,
      autofocus: false,
      focusNode: focusNode,
      mouseCursor: const WidgetStatePropertyAll(SystemMouseCursors.click),
      builder: (context, state) {
        final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
        final isSelected = state.states.contains(WidgetState.selected);
        final isPressed = state.downPosition != null;
        final (background, foreground) = isSelected
            ? (colorScheme.primary, colorScheme.onPrimary)
            : (
                colorScheme.secondaryContainer,
                colorScheme.onSecondaryContainer,
              );
        final layer = isPressed || state.states.contains(WidgetState.focused)
            ? 0.1
            : state.states.contains(WidgetState.hovered)
            ? 0.08
            : 0.0;
        final duration = MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200);
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _target),
          child: Center(
            heightFactor: 1,
            child: AnimatedContainer(
              duration: duration,
              curve: Curves.easeOutCubic,
              width: double.infinity,
              constraints: BoxConstraints(minHeight: _height),
              padding: const EdgeInsets.symmetric(
                horizontal: sidePadding,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: Color.alphaBlend(
                  foreground.withValues(alpha: layer),
                  background,
                ),
                borderRadius: _corners(
                  isSelected: isSelected,
                  isPressed: isPressed,
                ),
              ),
              child: Center(
                heightFactor: 1,
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: textTheme.labelLarge!.copyWith(color: foreground),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}
