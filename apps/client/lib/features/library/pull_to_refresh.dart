// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// Loads [child] again when someone pulls it down. `RefreshIndicator` has only
/// the older circle, so this shows the loading indicator of M3 Expressive.
class PullToRefresh extends StatefulWidget {
  const new({required this.onRefresh, required this.child, super.key});

  final Future<void> Function() onRefresh;
  final Widget child;

  @override
  State<PullToRefresh> createState() => _PullToRefreshState();
}

class _PullToRefreshState extends State<PullToRefresh> {
  RefreshIndicatorStatus? _status;

  @override
  Widget build(BuildContext context) {
    final isLoading = _status == .snap || _status == .refresh;
    return Stack(
      children: [
        RefreshIndicator.noSpinner(
          onRefresh: widget.onRefresh,
          onStatusChange: (status) => setState(() => _status = status),
          child: widget.child,
        ),
        Positioned(
          top: 16,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: AnimatedSwitcher(
                duration: Durations.short4,
                transitionBuilder: (child, animation) =>
                    ScaleTransition(scale: animation, child: child),
                // It comes when letting go is enough.
                child: isLoading || _status == .armed
                    ? LoadingIndicator.contained(
                        value: isLoading ? null : 1,
                        semanticsLabel: AppLocalizations.of(context).loading,
                      )
                    : null,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
