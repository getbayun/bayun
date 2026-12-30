// SPDX-License-Identifier: MPL-2.0

import 'package:design/design.dart';
import 'package:material_ui/material_ui.dart';

/// A setting with its name above the buttons, and a [hint] below them.
class Choice<T extends Object> extends StatelessWidget {
  const new({
    required this.label,
    required this.values,
    required this.selected,
    required this.onChanged,
    this.hint,
    super.key,
  });

  final String label;
  final Map<T, String> values;
  final T selected;
  final ValueChanged<T> onChanged;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The buttons say it to a screen reader.
          ExcludeSemantics(child: Text(label, style: textTheme.titleSmall)),
          ConnectedButtons(
            label: label,
            values: values,
            selected: selected,
            onChanged: onChanged,
          ),
          if (hint case final hint?)
            Text(
              hint,
              style: textTheme.bodyMedium!.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}
