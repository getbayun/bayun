// SPDX-License-Identifier: MPL-2.0

import 'package:material_ui/material_ui.dart';

/// The main heading of a screen. A screen reader can jump to it.
class ScreenHeading extends StatelessWidget {
  const new(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    headingLevel: 1,
    child: Text(text, style: Theme.of(context).textTheme.headlineMedium),
  );
}
