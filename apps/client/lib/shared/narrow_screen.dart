// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/flavor.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:material_ui/material_ui.dart';

/// A screen without the main navigation, with a heading and one narrow column.
class NarrowScreen extends StatelessWidget {
  const new({required this.title, required this.children, super.key});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Title(
    title: '$title · $appName',
    color: Theme.of(context).colorScheme.primary,
    child: Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            // Not a list, which forgets fields that scroll out of the screen.
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ScreenHeading(title),
                  const SizedBox(height: 24),
                  ...children,
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
