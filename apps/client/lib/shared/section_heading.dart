// SPDX-License-Identifier: MPL-2.0

import 'package:material_ui/material_ui.dart';

/// The name of a part of a screen. A screen reader can jump to it.
class SectionHeading extends StatelessWidget {
  const new(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
    child: Semantics(
      headingLevel: 2,
      child: Text(text, style: Theme.of(context).textTheme.titleLarge),
    ),
  );
}
