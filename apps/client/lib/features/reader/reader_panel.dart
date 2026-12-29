// SPDX-License-Identifier: MPL-2.0

import 'package:material_ui/material_ui.dart';

/// Opens a [panel] over the comic: at the side of a wide screen, otherwise at
/// the bottom. The page behind stays bright, because it shows every change of
/// the settings at once.
Future<T?> showReaderPanel<T>(BuildContext context, Widget panel) {
  final Size(:width, :height) = MediaQuery.sizeOf(context);
  if (width <= height) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      barrierColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: panel,
      ),
    );
  }
  // Neither Material package for Flutter that we use has a side sheet. The
  // sizes are from https://m3.material.io/components/side-sheets/specs.
  final theme = Theme.of(context);
  return showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 250),
    transitionBuilder: (context, animation, _, child) => SlideTransition(
      position: animation.drive(
        Tween(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
      ),
      textDirection: Directionality.of(context),
      child: child,
    ),
    pageBuilder: (context, _, _) => Theme(
      data: theme,
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: 400,
            minHeight: double.infinity,
          ),
          child: Material(
            color: theme.colorScheme.surfaceContainerLow,
            clipBehavior: Clip.antiAlias,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadiusDirectional.horizontal(
                start: Radius.circular(28),
              ),
            ),
            child: SafeArea(left: false, child: panel),
          ),
        ),
      ),
    ),
  );
}

/// A title with a button that closes the panel, and what is below.
class ReaderPanel extends StatelessWidget {
  const new({required this.title, required this.child, super.key});

  final String title;

  /// Goes into a column, so it can be flexible.
  final Widget child;

  static const padding = 20.0;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(padding, 12, 8, 4),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                headingLevel: 1,
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
            ),
            const CloseButton(),
          ],
        ),
      ),
      child,
    ],
  );
}
