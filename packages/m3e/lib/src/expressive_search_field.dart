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
// Changed from the original: the sizes and colours of SearchBarTokens.kt of
// Compose Material 3 on a text field of Flutter. PROVENANCE.md has the exact
// version and README.md the differences.

import 'dart:ui' show SemanticsInputType;

import 'package:material_ui/material_ui.dart';

/// The search bar of Material 3 Expressive, for a list on the same screen.
///
/// `SearchBar` from `material_ui` and `M3ESearchBar` from
/// `material_3_expressive` can't turn autofill off. In a browser that leaves a
/// hidden button without a name, which a screen reader finds. So this is a text
/// field with the sizes and colours of the search bar.
class ExpressiveSearchField extends StatefulWidget {
  /// Creates a field that shows the text of [controller].
  const new({
    required this.controller,
    required this.label,
    required this.clearLabel,
    required this.onChanged,
    super.key,
  });

  /// Holds the text.
  final TextEditingController controller;

  /// What it searches, shown until someone types.
  final String label;

  /// The name of the button that deletes the text.
  final String clearLabel;

  /// Called with every change of the text by a person.
  final ValueChanged<String> onChanged;

  @override
  State<ExpressiveSearchField> createState() => _ExpressiveSearchFieldState();
}

class _ExpressiveSearchFieldState extends State<ExpressiveSearchField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _clear() {
    widget.controller.clear();
    widget.onChanged('');
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const shape = BorderRadius.all(Radius.circular(28));
    const plain = OutlineInputBorder(
      borderRadius: shape,
      borderSide: BorderSide.none,
    );
    return ValueListenableBuilder(
      valueListenable: widget.controller,
      builder: (context, value, _) => Semantics(
        container: true,
        inputType: SemanticsInputType.search,
        // The hint is its name until someone types.
        label: value.text.isEmpty ? null : widget.label,
        child: TextField(
          controller: widget.controller,
          focusNode: _focus,
          onChanged: widget.onChanged,
          // Otherwise the keyboard comes back with this screen.
          onTapOutside: (_) => _focus.unfocus(),
          autofillHints: null,
          textInputAction: TextInputAction.search,
          style: theme.textTheme.bodyLarge,
          decoration: InputDecoration(
            hintText: widget.label,
            hintStyle: theme.textTheme.bodyLarge!.copyWith(
              color: colors.onSurfaceVariant,
            ),
            filled: true,
            fillColor: colors.surfaceContainerHigh,
            contentPadding: const EdgeInsets.symmetric(vertical: 16),
            constraints: const BoxConstraints(minHeight: 56),
            enabledBorder: plain,
            focusedBorder: plain.copyWith(
              borderSide: BorderSide(color: colors.primary, width: 2),
            ),
            prefixIcon: Icon(Icons.search, color: colors.onSurface),
            prefixIconConstraints: const BoxConstraints(minWidth: 56),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: widget.clearLabel,
                    icon: const Icon(Icons.close),
                    onPressed: _clear,
                  ),
            suffixIconConstraints: const BoxConstraints(minWidth: 56),
          ),
        ),
      ),
    );
  }
}
