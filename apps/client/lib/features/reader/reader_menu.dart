// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/page_thumbnails.dart';
import 'package:bayun/features/reader/page_thumbnail.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:design/design.dart';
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
    required this.isSliderLeft,
    required this.onClose,
    required this.onSettings,
    required this.thumbnails,
    required this.onThumbnails,
    required this.isFullScreen,
    required this.onFullScreen,
    required this.onPage,
    required this.jumpedFrom,
    required this.onJump,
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

  /// At which side.
  final bool isSliderLeft;
  final VoidCallback onClose;
  final VoidCallback onSettings;
  final PageThumbnails thumbnails;
  final VoidCallback onThumbnails;

  /// `null` where the browser has no full screen.
  final bool? isFullScreen;
  final VoidCallback onFullScreen;
  final ValueChanged<int> onPage;

  /// Where someone was before a jump, if there is a way back.
  final int? jumpedFrom;

  /// Goes to a page that can be far away.
  final ValueChanged<int> onJump;

  @override
  State<ReaderMenu> createState() => _ReaderMenuState();
}

class _ReaderMenuState extends State<ReaderMenu> {
  /// Where the finger holds the slider. The page changes when it lets go, so
  /// that the pages on the way don't load.
  int? _held;

  /// Between the dots of two pages. With less they become a line.
  static const _dotSpace = 12;

  /// How far from the end of the slider its handle stops: the space for the
  /// ring around it and half of the height of the track.
  static const _handleEnd = 32.0;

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

  Future<void> _askForPage() async {
    final page = await showDialog<int>(
      context: context,
      builder: (context) => _PageDialog(widget.pageCount),
    );
    if (page != null && mounted) widget.onJump(page);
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
            padding: const EdgeInsetsDirectional.fromSTEB(4, 8, 4, 8),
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
                if (widget.isFullScreen case final isOn?)
                  IconButton(
                    onPressed: widget.onFullScreen,
                    icon: Icon(isOn ? Icons.fullscreen_exit : Icons.fullscreen),
                    tooltip: isOn ? l10n.leaveFullScreen : l10n.fullScreen,
                  ),
                if (pageCount > 1)
                  IconButton(
                    onPressed: widget.onThumbnails,
                    icon: const Icon(Icons.grid_view_outlined),
                    tooltip: l10n.thumbnails,
                  ),
                IconButton(
                  onPressed: widget.onSettings,
                  icon: const Icon(Icons.settings_outlined),
                  tooltip: l10n.readerSettings,
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: SafeArea(
            top: false,
            bottom: false,
            child: Row(
              textDirection: widget.isSliderLeft
                  ? TextDirection.ltr
                  : TextDirection.rtl,
              children: [
                if (widget.isStrip && pageCount > 1)
                  Padding(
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
                if (_held case final page?)
                  Expanded(child: _bubble(context, page)),
              ],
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
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      Semantics(
                        hint: l10n.goToPage,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: colorScheme.onSurface,
                            textStyle: textTheme.titleMedium,
                          ),
                          onPressed: pageCount > 1 ? _askForPage : null,
                          child: Text(switch (_held) {
                            null => widget.place,
                            final page => l10n.pageOf(page + 1, pageCount),
                          }),
                        ),
                      ),
                      if (widget.jumpedFrom case final page?)
                        TextButton.icon(
                          onPressed: () => widget.onJump(page),
                          icon: const Icon(Icons.undo),
                          label: Text(l10n.backToPage(page + 1)),
                        ),
                    ],
                  ),
                ),
                if (pageCount > 1 && !widget.isStrip) _slider(context, l10n),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The page under the finger, pointing at the handle. A screen reader hears
  /// the slider.
  Widget _bubble(BuildContext context, int page) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final share = page / (widget.pageCount - 1);
    const space = 8.0;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.all(space),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final length = widget.isStrip
                  ? constraints.maxHeight
                  : constraints.maxWidth;
              // The slider of a strip has the same space around it, but the one
              // at the bottom goes from side to side.
              final end = widget.isStrip ? _handleEnd : _handleEnd - space;
              final isMirrored = !widget.isStrip && widget.isRightToLeft;
              final shape = DropShape(
                place:
                    end + (length - 2 * end) * (isMirrored ? 1 - share : share),
                length: length,
                side: !widget.isStrip
                    ? AxisDirection.down
                    : widget.isSliderLeft
                    ? AxisDirection.left
                    : AxisDirection.right,
                // Of the thumbnail and the space around it.
                radius: 8 + 8,
              );
              return CustomSingleChildLayout(
                delegate: _AtHandle(shape),
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: colorScheme.surfaceContainerHigh,
                    shape: shape,
                    shadows: kElevationToShadow[3],
                  ),
                  child: Padding(
                    padding: shape.dimensions.add(const EdgeInsets.all(8)),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        Flexible(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 180),
                            child: PageThumbnail(
                              widget.thumbnails,
                              page,
                              key: ValueKey(page),
                            ),
                          ),
                        ),
                        Text('${page + 1}', style: textTheme.titleMedium),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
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
              trackShape: _MarkedTrack(switch (widget.jumpedFrom) {
                null => null,
                final page => page / (widget.pageCount - 1),
              }),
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
                widget.onJump(page.round());
              },
            ),
          ),
        ),
      ),
    ),
  );
}

/// Puts a bubble next to the handle that its shape points at.
class _AtHandle extends SingleChildLayoutDelegate {
  const new(this.shape);

  final DropShape shape;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    double start(double child) =>
        DropShape.startOf(shape.place, child, shape.length);
    return switch (shape.side) {
      AxisDirection.down => Offset(
        start(childSize.width),
        size.height - childSize.height,
      ),
      AxisDirection.up => Offset(start(childSize.width), 0),
      AxisDirection.left => Offset(0, start(childSize.height)),
      AxisDirection.right => Offset(
        size.width - childSize.width,
        start(childSize.height),
      ),
    };
  }

  @override
  bool shouldRelayout(_AtHandle oldDelegate) => shape != oldDelegate.shape;
}

/// The track of the slider with a line where someone was before a jump.
class _MarkedTrack extends GappedSliderTrackShape {
  const new(this.mark);

  /// From 0 at the start to 1 at the end.
  final double? mark;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
    if (mark == null) return;
    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    // The thumb stays inside the round ends by the same distance.
    final place = (track.width - track.height) * mark! + track.height / 2;
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(
            textDirection == TextDirection.ltr
                ? track.left + place
                : track.right - place,
            track.center.dy,
          ),
          width: 4,
          height: track.height + 12,
        ),
        const Radius.circular(2),
      ),
      Paint()..color = sliderTheme.thumbColor!.withValues(alpha: 0.6),
    );
  }
}

/// Asks for the number of a page and gives it counted from 0.
class _PageDialog extends StatefulWidget {
  const new(this.pageCount);

  final int pageCount;

  @override
  State<_PageDialog> createState() => _PageDialogState();
}

class _PageDialogState extends State<_PageDialog> {
  final _form = GlobalKey<FormState>();
  final _number = TextEditingController();

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  void _go() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(context, int.parse(_number.text) - 1);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.goToPage),
      scrollable: true,
      content: Form(
        key: _form,
        child: TextFormField(
          controller: _number,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: l10n.pageNumber(widget.pageCount),
          ),
          validator: (text) {
            final page = int.tryParse(text ?? '') ?? 0;
            return page < 1 || page > widget.pageCount
                ? l10n.wrongPageNumber(widget.pageCount)
                : null;
          },
          onFieldSubmitted: (_) => _go(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        TextButton(onPressed: _go, child: Text(l10n.goToPageButton)),
      ],
    );
  }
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
