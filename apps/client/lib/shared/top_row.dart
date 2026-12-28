// SPDX-License-Identifier: MPL-2.0

import 'package:material_ui/material_ui.dart';

/// The first row of a screen, as high as an app bar. Its [child] stands level
/// with the menu button of the rail.
class TopRow extends StatelessWidget {
  const new({required this.child, super.key});

  /// Shows the way back. The title goes under it, and can scroll away.
  const new back({super.key})
    : child = const Padding(
        // The arrow is 12 dp inside the button. It starts where the title does.
        padding: EdgeInsetsDirectional.only(start: 12),
        child: BackButton(),
      );

  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 64),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      heightFactor: 1,
      child: child,
    ),
  );
}
