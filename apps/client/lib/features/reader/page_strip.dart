// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:math';

import 'package:bayun/features/reader/page_image.dart';
import 'package:material_ui/material_ui.dart';

/// Shows a document of images as one vertical strip without gaps (ADR-0090).
/// It doesn't know where they come from.
///
/// A finger or the wheel scrolls it and two fingers zoom in. Taps belong to the
/// reader around it.
class PageStrip extends StatefulWidget {
  const new({
    required this.count,
    required this.page,
    required this.imageOf,
    required this.ratioOf,
    required this.hasEdgeColors,
    required this.end,
    required this.onPage,
    required this.onEnd,
    required this.onBroken,
    super.key,
  });

  final int count;

  /// The page in the middle of the screen, counted from 0. Another one than the
  /// strip has said makes it jump there.
  final int page;

  /// The image of a page, not larger than a size in real pixels.
  final ImageProvider Function(int page, Size within) imageOf;

  /// The width divided by the height, `null` until the image says it.
  final double? Function(int page) ratioOf;

  /// Whether the space beside a page takes the colours of its edges.
  final bool hasEdgeColors;

  /// Stands after the last page, as high as the screen.
  final Widget end;

  /// Another page came to the middle.
  final ValueChanged<int> onPage;

  /// The [end] came to the middle, or went away from it.
  final void Function({required bool isAtEnd}) onEnd;

  /// A page begins or stops to show a button to try again.
  final void Function(int page, {required bool isBroken}) onBroken;

  @override
  State<PageStrip> createState() => PageStripState();
}

class PageStripState extends State<PageStrip> {
  /// Wider pages make long lines and large letters on a computer. A tablet held
  /// upright still shows a strip as wide as its screen.
  static const _widest = 800.0;
  static const _largest = 5.0;
  static const _doubleTapZoom = 2.5;
  static const _zoomedDetail = 2;

  /// How much of the screen a tap moves. The rest helps to find the place.
  static const _step = 0.85;
  static const _pagesAhead = 5;

  /// Created when the size of the screen is known.
  ScrollController? _controller;

  final _ratios = <int, double>{};
  late final double _guess = widget.ratioOf(0) ?? 2 / 3;

  /// The page at the scroll offset 0. The strip grows from it in both
  /// directions, so a jump doesn't need the heights of the pages before it.
  late int _anchor = widget.page;
  late int _middle = widget.page;
  bool _isAtEnd = false;

  Size _size = Size.zero;
  double _zoom = 1;

  /// How far the zoomed strip is moved. Down the strip that is only needed at
  /// its ends, because scrolling does the rest.
  Offset _offset = Offset.zero;
  double _lastScale = 1;
  Offset _lastFocus = Offset.zero;

  double get _width => min(_size.width, _widest);

  // It has more to offer than its type says.
  ScrollPositionWithSingleContext get _position =>
      _controller!.position as ScrollPositionWithSingleContext;

  double _heightOf(int page) =>
      _width / (_ratios[page] ?? widget.ratioOf(page) ?? _guess);

  /// The scroll offset where [page] begins.
  double _topOf(int page) {
    var top = 0.0;
    for (var i = _anchor; i < page; i++) {
      top += _heightOf(i);
    }
    for (var i = page; i < _anchor; i++) {
      top -= _heightOf(i);
    }
    return top;
  }

  @override
  void didUpdateWidget(PageStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.page != _middle) _moveTo(widget.page);
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  /// Shows [page] from its top.
  void jumpTo(int page) {
    setState(() => _moveTo(page));
    widget.onPage(page);
  }

  void _moveTo(int page) {
    _anchor = _middle = page;
    _isAtEnd = false;
    _zoom = 1;
    _offset = Offset.zero;
    _position
      ..goIdle()
      ..correctPixels(_startOffset);
    _loadAhead();
  }

  /// A short page begins lower, so that it is in the middle, which is the place
  /// that gets saved.
  double get _startOffset => min(0, _heightOf(_anchor) - _size.height / 2 - 1);

  /// Keeps the same part of the strip in the middle of a screen that turned.
  void _resize(Size size) {
    if (size == _size) return;
    final controller = _controller;
    if (controller == null) {
      _size = size;
      _controller = ScrollController(initialScrollOffset: _startOffset)
        ..addListener(_scrolled);
    } else {
      final middle = _position.pixels + _size.height / 2;
      final part = (middle - _topOf(_middle)) / _heightOf(_middle);
      _size = size;
      _anchor = _middle;
      _zoom = 1;
      _offset = Offset.zero;
      _position.correctPixels(part * _heightOf(_anchor) - size.height / 2);
    }
    _loadAhead();
  }

  void _scrolled() {
    final page = _findMiddle();
    if (page != _middle) {
      _middle = page;
      _loadAhead();
      widget.onPage(page);
    }
    final isAtEnd = _position.pixels + _size.height / 2 >= _topOf(widget.count);
    if (isAtEnd == _isAtEnd) return;
    _isAtEnd = isAtEnd;
    widget.onEnd(isAtEnd: isAtEnd);
  }

  int _findMiddle() {
    final ScrollPosition(:pixels, :minScrollExtent, :maxScrollExtent) =
        _position;
    // Short pages at the ends never come to the middle.
    if (pixels >= maxScrollExtent) return widget.count - 1;
    if (pixels <= minScrollExtent) return 0;
    final middle = pixels + _size.height / 2;
    var page = _anchor;
    var top = 0.0;
    while (page > 0 && middle < top) {
      page--;
      top -= _heightOf(page);
    }
    while (page < widget.count - 1 && middle >= top + _heightOf(page)) {
      top += _heightOf(page);
      page++;
    }
    return page;
  }

  void _loadAhead() {
    final last = min(widget.count - 1, _middle + _pagesAhead);
    for (var page = max(0, _middle - 1); page <= last; page++) {
      loadPage(
        _image(page),
        context,
        onSize: (size) => _setRatio(page, size.width / size.height),
        hasEdgeColors: widget.hasEdgeColors,
      );
    }
  }

  /// Keeps what is on the screen in its place, when a page before it turns out
  /// to be higher or lower.
  void _setRatio(int page, double ratio) {
    if (widget.ratioOf(page) != null || _ratios.containsKey(page)) return;
    final before = _topOf(_middle);
    setState(() => _ratios[page] = ratio);
    _position.correctBy(_topOf(_middle) - before);
  }

  /// Decoded only as wide as someone sees it.
  ImageProvider _image(int page) {
    final pixels = _width * MediaQuery.devicePixelRatioOf(context);
    return widget.imageOf(
      page,
      Size(pixels * (_zoom > 1 ? _zoomedDetail : 1), double.infinity),
    );
  }

  /// Moves by a little less than a screen, 1 for forward and -1 for back.
  void step(int direction) {
    final ScrollPosition(:pixels, :minScrollExtent, :maxScrollExtent) =
        _position;
    final next = (pixels + direction * _step * _size.height / _zoom).clamp(
      minScrollExtent,
      maxScrollExtent,
    );
    if (MediaQuery.disableAnimationsOf(context)) return _position.jumpTo(next);
    unawaited(
      _position.animateTo(
        next,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  /// Zooms in at [place], or shows the whole width again.
  void toggleZoom(Offset place) {
    final focus = place - _size.center(Offset.zero);
    _zoomTo(_zoom == 1 ? _doubleTapZoom : 1, from: focus, to: focus);
  }

  /// Zooms so that what was at [from] is now at [to]. Both are counted from the
  /// middle of the screen.
  void _zoomTo(double zoom, {required Offset from, required Offset to}) {
    final before = _zoom;
    final next = zoom.clamp(1.0, _largest);
    final ScrollPosition(:pixels, :minScrollExtent, :maxScrollExtent) =
        _position;
    final x = to.dx - (from.dx - _offset.dx) * (next / before);
    final y = pixels - _offset.dy / before + from.dy / before - to.dy / next;
    final scroll = y.clamp(minScrollExtent, maxScrollExtent);
    final furthest = _size * ((next - 1) / 2);
    setState(() {
      _zoom = next;
      _offset = Offset(
        x.clamp(-furthest.width, furthest.width),
        ((scroll - y) * next).clamp(-furthest.height, furthest.height),
      );
    });
    if (scroll != pixels) _position.jumpTo(scroll);
  }

  void _startMove(ScaleStartDetails details) {
    // A touch stops the strip that still moves.
    _position.goIdle();
    _lastScale = 1;
    _lastFocus = details.localFocalPoint;
  }

  void _move(ScaleUpdateDetails details) {
    final middle = _size.center(Offset.zero);
    _zoomTo(
      _zoom * details.scale / _lastScale,
      from: _lastFocus - middle,
      to: details.localFocalPoint - middle,
    );
    _lastScale = details.scale;
    _lastFocus = details.localFocalPoint;
  }

  void _endMove(ScaleEndDetails details) {
    if (details.pointerCount > 0) return;
    _position.goBallistic(-details.velocity.pixelsPerSecond.dy / _zoom);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _resize(constraints.biggest);
      return GestureDetector(
        onScaleStart: _startMove,
        onScaleUpdate: _move,
        onScaleEnd: _endMove,
        child: ClipRect(
          child: Transform.translate(
            offset: _offset,
            child: Transform.scale(
              scale: _zoom,
              // The reader has its own buttons for a screen reader.
              child: ScrollConfiguration(
                // The gestures above move it, so that a scroll and two fingers
                // don't fight for the same touch. The wheel still works here.
                behavior: ScrollConfiguration.of(context)
                    .copyWith(dragDevices: {}, scrollbars: false),
                child: CustomScrollView(
                  controller: _controller,
                  center: const ValueKey('forward'),
                  slivers: [
                    _pages(_anchor, (index) => _anchor - 1 - index),
                    _pages(
                      key: const ValueKey('forward'),
                      widget.count - _anchor,
                      (index) => _anchor + index,
                    ),
                    SliverToBoxAdapter(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: _size.height),
                        child: Center(child: widget.end),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _pages(
    int count,
    int Function(int index) pageOf, {
    Key? key,
  }) => SliverVariedExtentList.builder(
    key: key,
    itemCount: count,
    itemExtentBuilder: (index, _) =>
        index < count ? _heightOf(pageOf(index)) : null,
    itemBuilder: (context, index) {
      final page = pageOf(index);
      // As wide as the screen, because the page also paints the space beside
      // it. Its height keeps it as wide as [_width].
      return PageImage(
        key: ValueKey(page),
        _image(page),
        alignment: Alignment.center,
        hasEdgeColors: widget.hasEdgeColors,
        onBroken: ({required isBroken}) =>
            widget.onBroken(page, isBroken: isBroken),
      );
    },
  );
}
