// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:math';

import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// Shows a document of images, one or two pages at a time. It doesn't know
/// where they come from (ADR-0090).
///
/// A swipe turns the page and two fingers zoom in. Taps belong to the reader
/// around it.
class FixedPages extends StatefulWidget {
  const new({
    required this.screens,
    required this.screen,
    required this.imageOf,
    required this.isRightToLeft,
    required this.onScreen,
    required this.onSize,
    required this.onBroken,
    super.key,
  });

  /// The pages that are on the screen together, counted from 0. The same list
  /// means the same layout.
  final List<List<int>> screens;

  /// Which of the [screens] to show.
  final int screen;
  final ImageProvider Function(int page) imageOf;
  final bool isRightToLeft;

  /// Someone swiped to another one of the [screens].
  final ValueChanged<int> onScreen;

  /// An image came, so its proportions are known.
  final void Function(int page, Size size) onSize;

  /// A page begins or stops to show a button to try again.
  final void Function(int page, {required bool isBroken}) onBroken;

  @override
  State<FixedPages> createState() => FixedPagesState();
}

class FixedPagesState extends State<FixedPages> {
  static const _smallest = 0.5;
  static const _largest = 5.0;
  static const _doubleTapZoom = 2.5;

  /// How much sharper than the screen a page is decoded for a closer look.
  static const _zoomedDetail = 3;

  /// In logical pixels in a second. A quick swipe turns the page even when it
  /// is short.
  static const _quickSwipe = 300;

  /// How many pages load in advance.
  static const _pagesAhead = 3;

  late final _pages = PageController(initialPage: widget.screen);

  /// 1 fits the page to the screen.
  double _zoom = 1;

  /// How far the zoomed page is from the middle of the screen.
  Offset _offset = Offset.zero;

  double _zoomAtStart = 1;
  Offset _offsetAtStart = Offset.zero;
  Offset _focusAtStart = Offset.zero;
  bool _isSwipe = false;
  Size _size = Size.zero;

  /// From the direction of a finger to the direction of the pages.
  int get _forward => widget.isRightToLeft ? 1 : -1;

  @override
  void didUpdateWidget(FixedPages oldWidget) {
    super.didUpdateWidget(oldWidget);
    final isSameLayout = identical(widget.screens, oldWidget.screens);
    if (isSameLayout && widget.screen == oldWidget.screen) return;
    _reset();
    _show(
      isNear: isSameLayout && (widget.screen - oldWidget.screen).abs() == 1,
    );
    _loadAhead();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadAhead();
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _reset() {
    _zoom = 1;
    _offset = Offset.zero;
  }

  void _show({required bool isNear}) {
    if (!isNear || MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(widget.screen);
      return;
    }
    _pages.animateToPage(
      widget.screen,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  void _loadAhead() {
    final last = widget.screens[widget.screen].last + _pagesAhead;
    for (final screen in widget.screens.skip(max(0, widget.screen - 1))) {
      if (screen.first > last) break;
      for (final page in screen) {
        final image = _image(page, isHalf: screen.length > 1);
        // The page itself says when it can't be shown, so nobody waits here.
        // ignore: discarded_futures
        precacheImage(image, context, onError: (_, _) {});
        _measure(page, image);
      }
    }
  }

  void _measure(int page, ImageProvider image) {
    final stream = image.resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      final size = Size(info.image.width / 1, info.image.height / 1);
      info.dispose();
      stream.removeListener(listener);
      // It can come at once, while widgets are being built.
      scheduleMicrotask(() {
        if (mounted) widget.onSize(page, size);
      });
    }, onError: (_, _) => stream.removeListener(listener));
    stream.addListener(listener);
  }

  /// Decoded only as large as someone sees it, because a whole page can take
  /// tens of megabytes of memory.
  ImageProvider _image(
    int page, {
    required bool isHalf,
    bool isZoomed = false,
  }) {
    final screen = MediaQuery.sizeOf(context);
    final pixels =
        Size(isHalf ? screen.width / 2 : screen.width, screen.height) *
        MediaQuery.devicePixelRatioOf(context) *
        (isZoomed ? _zoomedDetail : 1).toDouble();
    return ResizeImage(
      widget.imageOf(page),
      width: max(1, pixels.width.ceil()),
      height: max(1, pixels.height.ceil()),
      policy: ResizeImagePolicy.fit,
    );
  }

  /// Zooms in at [place], or shows the whole page again.
  void toggleZoom(Offset place) => setState(() {
    if (_zoom != 1) return _reset();
    _zoomTo(_doubleTapZoom, from: _middle(place), to: _middle(place));
  });

  Offset _middle(Offset place) => place - _size.center(Offset.zero);

  /// Zooms so that what was at [from] when it started is now at [to].
  void _zoomTo(double zoom, {required Offset from, required Offset to}) {
    _zoom = zoom.clamp(_smallest, _largest);
    final offset = to - (from - _offsetAtStart) * (_zoom / _zoomAtStart);
    final furthest = _size * (max(0, _zoom - 1) / 2);
    _offset = Offset(
      offset.dx.clamp(-furthest.width, furthest.width),
      offset.dy.clamp(-furthest.height, furthest.height),
    );
  }

  void _startMove(ScaleStartDetails details) {
    _zoomAtStart = _zoom;
    _offsetAtStart = _offset;
    _focusAtStart = _middle(details.localFocalPoint);
    _isSwipe = details.pointerCount == 1 && _zoom <= 1;
  }

  void _move(ScaleUpdateDetails details) {
    if (_isSwipe) {
      final ScrollPosition(:pixels, :minScrollExtent, :maxScrollExtent) =
          _pages.position;
      final next = pixels + details.focalPointDelta.dx * _forward;
      _pages.jumpTo(next.clamp(minScrollExtent, maxScrollExtent));
      return;
    }
    setState(
      () => _zoomTo(
        _zoomAtStart * details.scale,
        from: _focusAtStart,
        to: _middle(details.localFocalPoint),
      ),
    );
  }

  void _endMove(ScaleEndDetails details) {
    if (!_isSwipe) {
      // Fingers rarely come back to exactly the whole page.
      if ((_zoom - 1).abs() < 0.05) setState(_reset);
      return;
    }
    final speed = details.velocity.pixelsPerSecond.dx * _forward;
    final moved = _pages.page! - widget.screen;
    // A second finger ends the swipe and begins to zoom.
    final isTurn =
        details.pointerCount == 0 &&
        (speed.abs() > _quickSwipe ? speed * moved > 0 : moved.abs() > 0.3);
    final next = widget.screen + (isTurn ? moved.sign.toInt() : 0);
    if (next != widget.screen) return widget.onScreen(next);
    _show(isNear: true);
  }

  /// The pages of a pair touch in the middle.
  Alignment _alignment(List<int> screen, int page) {
    if (screen.length == 1) return Alignment.center;
    final isLeft = (page == screen.first) != widget.isRightToLeft;
    return isLeft ? Alignment.centerRight : Alignment.centerLeft;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _size = constraints.biggest;
      return GestureDetector(
        onScaleStart: _startMove,
        onScaleUpdate: _move,
        onScaleEnd: _endMove,
        child: PageView.builder(
          controller: _pages,
          reverse: widget.isRightToLeft,
          // The gestures above move it, so that a swipe and two fingers don't
          // fight for the same touch. Snapping would pull the page back under
          // a finger that moves slowly.
          physics: const NeverScrollableScrollPhysics(),
          pageSnapping: false,
          itemCount: widget.screens.length,
          itemBuilder: (context, index) {
            final screen = widget.screens[index];
            final isCurrent = index == widget.screen;
            return ClipRect(
              child: Transform.translate(
                offset: isCurrent ? _offset : Offset.zero,
                child: Transform.scale(
                  scale: isCurrent ? _zoom : 1,
                  child: Row(
                    textDirection: widget.isRightToLeft
                        ? TextDirection.rtl
                        : TextDirection.ltr,
                    children: [
                      for (final page in screen)
                        Expanded(
                          child: _Page(
                            key: ValueKey(page),
                            _image(
                              page,
                              isHalf: screen.length > 1,
                              isZoomed: isCurrent && _zoom > 1,
                            ),
                            alignment: _alignment(screen, page),
                            onBroken: ({required isBroken}) =>
                                widget.onBroken(page, isBroken: isBroken),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    },
  );
}

class _Page extends StatefulWidget {
  const new(
    this.image, {
    required this.alignment,
    required this.onBroken,
    super.key,
  });

  final ImageProvider image;
  final Alignment alignment;
  final void Function({required bool isBroken}) onBroken;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  int _attempt = 0;

  Future<void> _tryAgain() async {
    await widget.image.evict();
    if (mounted) setState(() => _attempt++);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Image(
      key: ValueKey(_attempt),
      image: widget.image,
      fit: BoxFit.contain,
      alignment: widget.alignment,
      width: double.infinity,
      height: double.infinity,
      // Shows the page until the sharper one comes.
      gaplessPlayback: true,
      // Nobody can describe it, and the reader says which page it is.
      excludeFromSemantics: true,
      frameBuilder: (context, child, frame, _) => frame == null
          ? Center(child: LoadingIndicator(semanticsLabel: l10n.loading))
          : child,
      errorBuilder: (context, _, _) => _Broken(
        onRetry: () => unawaited(_tryAgain()),
        onBroken: widget.onBroken,
      ),
    );
  }
}

class _Broken extends StatefulWidget {
  const new({required this.onRetry, required this.onBroken});

  final VoidCallback onRetry;
  final void Function({required bool isBroken}) onBroken;

  @override
  State<_Broken> createState() => _BrokenState();
}

class _BrokenState extends State<_Broken> {
  @override
  void initState() {
    super.initState();
    _say(isBroken: true);
  }

  @override
  void dispose() {
    _say(isBroken: false);
    super.dispose();
  }

  /// The reader can't change while its widgets are being built.
  void _say({required bool isBroken}) {
    final onBroken = widget.onBroken;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => onBroken(isBroken: isBroken),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          Text(l10n.problemPage),
          FilledButton(onPressed: widget.onRetry, child: Text(l10n.retry)),
        ],
      ),
    );
  }
}
