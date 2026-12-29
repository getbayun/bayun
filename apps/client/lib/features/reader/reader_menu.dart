// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The bars over a page: the way back, what it is, the place and the slider.
class ReaderMenu extends StatefulWidget {
  const new({
    required this.title,
    required this.detail,
    required this.place,
    required this.page,
    required this.pageCount,
    required this.isRightToLeft,
    required this.isStrip,
    required this.onClose,
    required this.onPage,
    super.key,
  });

  final String title;

  /// Such as "Volume 4".
  final String? detail;

  /// The place in words. Other formats have no numbers of pages.
  final String place;

  /// Counted from 0.
  final int page;
  final int pageCount;
  final bool isRightToLeft;

  /// The slider of a strip stands at the side, because the pages go down.
  final bool isStrip;
  final VoidCallback onClose;
  final ValueChanged<int> onPage;

  @override
  State<ReaderMenu> createState() => _ReaderMenuState();
}

class _ReaderMenuState extends State<ReaderMenu> {
  /// Where the finger holds the slider. The page changes when it lets go, so
  /// that the pages on the way don't load.
  int? _held;

  /// Between the dots of two pages. With less they become a line.
  static const _dotSpace = 12;

  /// The slider knows only the arrow up as more, but down leads forward.
  late final _verticalFocus = FocusNode(onKeyEvent: _press);

  @override
  void dispose() {
    _verticalFocus.dispose();
    super.dispose();
  }

  KeyEventResult _press(FocusNode node, KeyEvent event) {
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => 0,
    };
    if (step == 0 || event is KeyUpEvent) return KeyEventResult.ignored;
    widget.onPage((widget.page + step).clamp(0, widget.pageCount - 1));
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final ReaderMenu(:title, :detail, :pageCount) = widget;
    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _Bar(
          isTop: true,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4, 8, 16, 8),
            child: Row(
              spacing: 4,
              children: [
                IconButton(
                  onPressed: widget.onClose,
                  icon: const BackButtonIcon(),
                  tooltip: l10n.closeReader,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        headingLevel: 1,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium,
                        ),
                      ),
                      if (detail != null)
                        Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium!.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (widget.isStrip && pageCount > 1)
          Expanded(
            // shortcut: always at the right edge, until the settings of the
            // reader let someone choose the left one.
            child: Align(
              alignment: Alignment.centerRight,
              child: SafeArea(
                top: false,
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Material(
                    color: colorScheme.surfaceContainer,
                    shape: const StadiumBorder(),
                    child: SizedBox(
                      width: 48,
                      child: RotatedBox(
                        quarterTurns: 1,
                        child: _slider(context, l10n),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        _Bar(
          isTop: false,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                  child: Text(switch (_held) {
                    null => widget.place,
                    final page => l10n.pageOf(page + 1, pageCount),
                  }, style: textTheme.titleMedium),
                ),
                if (pageCount > 1 && !widget.isStrip) _slider(context, l10n),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _slider(BuildContext context, AppLocalizations l10n) => Directionality(
    // It starts where the comic starts.
    textDirection: widget.isRightToLeft ? TextDirection.rtl : TextDirection.ltr,
    child: MergeSemantics(
      child: Semantics(
        label: l10n.pages,
        child: LayoutBuilder(
          builder: (context, constraints) => SliderTheme(
            data: SliderTheme.of(context).copyWith(
              tickMarkShape: constraints.maxWidth / widget.pageCount < _dotSpace
                  ? SliderTickMarkShape.noTickMark
                  : null,
            ),
            child: Slider(
              focusNode: widget.isStrip ? _verticalFocus : null,
              value: (_held ?? widget.page).toDouble(),
              max: widget.pageCount - 1,
              divisions: widget.pageCount - 1,
              semanticFormatterCallback: (page) =>
                  l10n.pageOf(page.round() + 1, widget.pageCount),
              onChangeStart: (page) => setState(() => _held = page.round()),
              onChanged: (page) {
                // A key moves it without holding it.
                if (_held == null) return widget.onPage(page.round());
                setState(() => _held = page.round());
              },
              onChangeEnd: (page) {
                setState(() => _held = null);
                widget.onPage(page.round());
              },
            ),
          ),
        ),
      ),
    ),
  );
}

class _Bar extends StatelessWidget {
  const new({required this.isTop, required this.child});

  final bool isTop;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    // Lighter than the background, because the bars lie over the page.
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: SafeArea(
      top: isTop,
      bottom: !isTop,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: 64,
          minWidth: double.infinity,
        ),
        child: child,
      ),
    ),
  );
}
