// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:math';

import 'package:bayun/features/reader/page_image.dart';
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
    required this.canZoomOut,
    required this.hasEdgeColors,
    required this.end,
    required this.onScreen,
    required this.onSize,
    required this.onBroken,
    super.key,
  });

  /// The pages that are on the screen together, counted from 0. The same list
  /// means the same layout.
  final List<List<int>> screens;

  /// Which of the [screens] to show. One more than the last is the [end].
  final int screen;

  /// The image of a page, not larger than a size in real pixels.
  final ImageProvider Function(int page, Size within) imageOf;
  final bool isRightToLeft;

  /// Whether a page can get smaller than the screen.
  final bool canZoomOut;

  /// Whether the space around a page takes the colours of its edges.
  final bool hasEdgeColors;

  /// Stands after the last page.
  final Widget end;

  /// Someone swiped to another one of the [screens], to the [end] or past it.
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

  /// It stops without swinging past the page.
  static final _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 400,
  );

  /// Longer than a page moves. Decoding the next images in a browser can take
  /// the time that the animation needs.
  static const _loadingDelay = Duration(milliseconds: 500);

  /// How many pages load in advance.
  static const _pagesAhead = 3;

  late final _pages = PageController(initialPage: widget.screen);

  /// Where the pages go after a swipe, before the reader says it.
  int? _next;
  Timer? _loading;

  /// 1 fits the page to the screen.
  double _zoom = 1;

  /// How far the zoomed page is from the middle of the screen.
  Offset _offset = Offset.zero;

  double _zoomAtStart = 1;
  Offset _offsetAtStart = Offset.zero;
  Offset _focusAtStart = Offset.zero;
  bool _isSwipe = false;
  Size _size = Size.zero;

  bool get _isAtEnd => widget.screen == widget.screens.length;

  /// From the direction of a finger to the direction of the pages.
  int get _forward => widget.isRightToLeft ? 1 : -1;

  @override
  void didUpdateWidget(FixedPages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.canZoomOut && _zoom < 1) _reset();
    final isSameLayout = identical(widget.screens, oldWidget.screens);
    if (isSameLayout && widget.screen == oldWidget.screen) return;
    _reset();
    final isNear =
        isSameLayout && (widget.screen - oldWidget.screen).abs() == 1;
    if (!isNear) {
      _pages.jumpToPage(widget.screen);
      _loadAhead();
      return;
    }
    if (widget.screen != _next) _slideTo(widget.screen);
    _next = null;
    _loading ??= Timer(_loadingDelay, _loadAhead);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadAhead();
  }

  @override
  void dispose() {
    _loading?.cancel();
    _pages.dispose();
    super.dispose();
  }

  // It has more to offer than its type says.
  ScrollPositionWithSingleContext get _position =>
      _pages.position as ScrollPositionWithSingleContext;

  void _reset() {
    _zoom = 1;
    _offset = Offset.zero;
  }

  /// Goes on as fast as the finger went, so that nobody sees where the finger
  /// ends and the animation begins.
  void _slideTo(int screen, {double speed = 0}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(screen);
      return;
    }
    final position = _position;
    position.beginActivity(
      BallisticScrollActivity(
        position,
        ScrollSpringSimulation(
          _spring,
          position.pixels,
          screen * position.viewportDimension,
          speed,
        ),
        position.context.vsync,
        // The buttons at the end work also while the page still moves.
        false,
      ),
    );
  }

  void _loadAhead() {
    _loading?.cancel();
    _loading = null;
    if (_isAtEnd) return;
    final last = widget.screens[widget.screen].last + _pagesAhead;
    for (final screen in widget.screens.skip(max(0, widget.screen - 1))) {
      if (screen.first > last) break;
      for (final page in screen) {
        loadPage(
          _image(page, isHalf: screen.length > 1),
          context,
          onSize: (size) => widget.onSize(page, size),
          hasEdgeColors: widget.hasEdgeColors,
        );
      }
    }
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
    return widget.imageOf(page, pixels);
  }

  /// Zooms in at [place], or shows the whole page again.
  void toggleZoom(Offset place) {
    if (_isAtEnd) return;
    setState(() {
      if (_zoom != 1) return _reset();
      _zoomTo(_doubleTapZoom, from: _middle(place), to: _middle(place));
    });
  }

  Offset _middle(Offset place) => place - _size.center(Offset.zero);

  /// Zooms so that what was at [from] when it started is now at [to].
  void _zoomTo(double zoom, {required Offset from, required Offset to}) {
    _zoom = zoom.clamp(widget.canZoomOut ? _smallest : 1, _largest);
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
          _position;
      final next = pixels + details.focalPointDelta.dx * _forward;
      _pages.jumpTo(next.clamp(minScrollExtent, maxScrollExtent));
      return;
    }
    if (_isAtEnd) return;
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
    // Nothing moves there, so only a quick swipe counts.
    if (_isAtEnd && moved == 0 && speed > _quickSwipe) {
      return widget.onScreen(widget.screen + 1);
    }
    // A second finger ends the swipe and begins to zoom.
    final isTurn =
        details.pointerCount == 0 &&
        (speed.abs() > _quickSwipe ? speed * moved > 0 : moved.abs() > 0.3);
    final next = widget.screen + (isTurn ? moved.sign.toInt() : 0);
    _slideTo(next, speed: speed);
    if (next == widget.screen) return;
    _next = next;
    widget.onScreen(next);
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
          itemCount: widget.screens.length + 1,
          itemBuilder: (context, index) {
            if (index == widget.screens.length) {
              return Center(child: SingleChildScrollView(child: widget.end));
            }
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
                          child: PageImage(
                            key: ValueKey(page),
                            _image(
                              page,
                              isHalf: screen.length > 1,
                              isZoomed: isCurrent && _zoom > 1,
                            ),
                            alignment: _alignment(screen, page),
                            hasEdgeColors: widget.hasEdgeColors,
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
