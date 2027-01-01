// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:api_client/models.dart' hide Reading;
import 'package:bayun/data/comics.dart';
import 'package:bayun/data/covers.dart';
import 'package:bayun/data/flavor.dart';
import 'package:bayun/data/full_screen.dart';
import 'package:bayun/data/page_thumbnails.dart';
import 'package:bayun/data/screen_settings.dart';
import 'package:bayun/features/reader/fixed_pages.dart';
import 'package:bayun/features/reader/page_grid.dart';
import 'package:bayun/features/reader/page_layout.dart';
import 'package:bayun/features/reader/page_strip.dart';
import 'package:bayun/features/reader/reader_controller.dart';
import 'package:bayun/features/reader/reader_end.dart';
import 'package:bayun/features/reader/reader_menu.dart';
import 'package:bayun/features/reader/reader_settings.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/load_problem.dart';
import 'package:bayun/shared/number_name.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:design/design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Reads a work. This is the part that every format has (ADR-0090): the menu,
/// the taps, the keys and the progress.
class ReaderScreen extends ConsumerStatefulWidget {
  const new(this.work, {this.series, super.key});

  final String work;

  /// The series it was opened from.
  final String? series;

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen> {
  late final FullScreenController _fullScreen;

  @override
  void initState() {
    super.initState();
    _fullScreen = ref.read(fullScreenProvider.notifier);
  }

  /// Not between two volumes, because then this screen stays.
  @override
  void dispose() {
    _fullScreen.turn(isOn: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final provider = readerProvider(widget.work);
    // The pages wait for both, so that they don't change right after opening.
    final settings = ref.watch(screenSettingsProvider).value;
    final screen = switch (ref.watch(provider)) {
      AsyncData(:final value) when value.isSupported && settings != null =>
        _Reader(
          value,
          settings: settings,
          series: widget.series,
          onPage: ref.read(provider.notifier).goTo,
          onLeave: ref.read(provider.notifier).leave,
        ),
      AsyncData(:final value) when !value.isSupported => _Notice(
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(l10n.problemFormat),
        ),
      ),
      AsyncError(:final error, isLoading: false) => _Notice(
        LoadProblem(
          error,
          onRetry: () => ref.invalidate(provider),
          onDownloads: () => context.go(Routes.downloads),
        ),
      ),
      _ => _Notice(
        Center(child: LoadingIndicator(semanticsLabel: l10n.loading)),
      ),
    };
    // Dark in both themes (ADR-0030).
    return Theme(
      data: bayunTheme(Palette.dark),
      child: AnnotatedRegion(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(body: screen),
      ),
    );
  }
}

void _close(BuildContext context) =>
    context.canPop() ? context.pop() : context.go(Routes.library);

/// Something else than a page, with a way back.
class _Notice extends StatelessWidget {
  const new(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TopRow(
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 12),
            child: BackButton(onPressed: () => _close(context)),
          ),
        ),
        Expanded(child: child),
      ],
    ),
  );
}

class _Reader extends ConsumerStatefulWidget {
  const new(
    this.reading, {
    required this.settings,
    required this.series,
    required this.onPage,
    required this.onLeave,
  });

  final Reading reading;
  final ScreenSettings settings;
  final String? series;
  final void Function(int page, {required int last}) onPage;

  /// The app isn't on the screen any more.
  final VoidCallback onLeave;

  @override
  ConsumerState<_Reader> createState() => _ReaderState();
}

class _ReaderState extends ConsumerState<_Reader> {
  final _focus = FocusScopeNode(debugLabel: 'Reader');
  final _pages = GlobalKey<FixedPagesState>();
  final _strip = GlobalKey<PageStripState>();
  late final AppLifecycleListener _lifecycle;
  bool _hasMenu = true;

  /// The pages that are on the screen together.
  List<List<int>> _screens = const [];

  /// Whether pages are wide, when only their images say it.
  final _wide = <int, bool>{};

  /// Where someone was before a jump. A few turned pages say that it wasn't by
  /// mistake.
  int? _jumpedFrom;
  int _turnsAfterJump = 0;

  /// What stands after the last page is on the screen.
  bool _isAtEnd = false;

  /// Goes to full screen with the next tap or key, once in a comic.
  late bool _wantsFullScreen = widget.settings.isFullScreen;
  static const _turnsToStay = 3;

  /// The pages that show a problem now.
  final _broken = <int>{};

  /// Waits for the second tap of a double one.
  Timer? _secondTap;

  /// Where the mouse is, if there is one.
  Offset? _mouse;

  Reading get _reading => widget.reading;

  /// Where a turn leads before the next frame shows it. A second key can come
  /// sooner.
  int? _askedPage;
  int get _page => _askedPage ?? _reading.page;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: widget.onLeave);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _layOut();
  }

  @override
  void didUpdateWidget(_Reader oldWidget) {
    super.didUpdateWidget(oldWidget);
    _askedPage = null;
    if (_reading.rendition != oldWidget.reading.rendition) _wide.clear();
    if (widget.settings.isFullScreen != oldWidget.settings.isFullScreen) {
      _wantsFullScreen = widget.settings.isFullScreen;
      // Someone chose it just now, so it doesn't have to wait.
      _startFullScreen();
    }
    _layOut();
  }

  /// Keeps the old list when nothing changed, so that the page stays still.
  void _layOut() {
    final Size(:width, :height) = MediaQuery.sizeOf(context);
    final screens = layOutPages(
      _reading.pageCount,
      isPaired: widget.settings.hasPairs && width > height && !_reading.isStrip,
      isFirstAlone: _reading.settings!.firstPageAlone,
      isWide: (page) => switch (_reading.ratioOf(page)) {
        final ratio? => ratio > 1,
        null => _wide[page] ?? false,
      },
    );
    List<int> starts(List<List<int>> screens) => [
      for (final screen in screens) screen.first,
    ];
    if (!listEquals(starts(screens), starts(_screens))) _screens = screens;
  }

  void _setSize(int page, Size size) {
    if (_reading.ratioOf(page) != null || _wide.containsKey(page)) return;
    _wide[page] = size.width > size.height;
    if (_wide[page]!) setState(_layOut);
  }

  /// Counts what stands after the last page as one more.
  int get _screen => _isAtEnd ? _screens.length : _screenOf(_page);

  int _screenOf(int page) =>
      _screens.indexWhere((screen) => screen.last >= page);

  @override
  void dispose() {
    _secondTap?.cancel();
    _lifecycle.dispose();
    _focus.dispose();
    // The bars of the system come back with the library.
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  void _showMenu({required bool isShown}) {
    if (isShown == _hasMenu) return;
    setState(() => _hasMenu = isShown);
    // The focus was perhaps in the menu.
    if (!isShown) _focus.requestScopeFocus();
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        isShown ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
      ),
    );
  }

  void _startFullScreen() {
    if (!_wantsFullScreen) return;
    _wantsFullScreen = false;
    ref.read(fullScreenProvider.notifier).turn(isOn: true);
  }

  void _toggleFullScreen() {
    _wantsFullScreen = false;
    ref
        .read(fullScreenProvider.notifier)
        .turn(isOn: !ref.read(fullScreenProvider)!);
  }

  void _setBroken(int page, {required bool isBroken}) {
    if (!mounted) return;
    setState(() => isBroken ? _broken.add(page) : _broken.remove(page));
  }

  PlaceInSeries? get _place {
    final series = _reading.work.series;
    return series
            .where((place) => place.seriesId == widget.series)
            .firstOrNull ??
        series.firstOrNull;
  }

  void _setEnd({required bool isAtEnd}) {
    if (isAtEnd != _isAtEnd) setState(() => _isAtEnd = isAtEnd);
  }

  void _openNext() {
    final next = _place?.next;
    if (next == null) return _openSeries();
    final search = GoRouterState.of(context).uri.queryParameters['q'] ?? '';
    context.go(Routes.read(next.id, series: widget.series, search: search));
  }

  void _openSeries() {
    final place = _place;
    if (place == null || widget.series != null) return _close(context);
    context.go(Routes.series(place.seriesId));
  }

  /// Someone reads on, so the menu goes away.
  void _turnTo(int screen) {
    if (screen > _screens.length) return _openNext();
    _showMenu(isShown: false);
    _setEnd(isAtEnd: screen == _screens.length);
    if (_isAtEnd) return;
    final pages = _screens[screen.clamp(0, _screens.length - 1)];
    if (pages.contains(_page)) return;
    if (++_turnsAfterJump >= _turnsToStay) _jumpedFrom = null;
    _askFor(pages.first, last: pages.last);
  }

  void _askFor(int page, {required int last}) {
    _askedPage = page;
    widget.onPage(page, last: last);
  }

  void _goTo(int page) {
    _setEnd(isAtEnd: false);
    _askFor(page, last: _screens[_screenOf(page)].last);
  }

  /// Goes to a page that can be far away, and remembers the way back.
  void _jump(int page) {
    final distance = _screenOf(page) - _screenOf(_reading.page);
    if (distance.abs() > 1) _jumpedFrom ??= _reading.page;
    if (page == _jumpedFrom) _jumpedFrom = null;
    _turnsAfterJump = 0;
    _goTo(page);
  }

  Future<void> _choosePage() async {
    final page = await showPageGrid(
      context,
      thumbnails: ref.read(pageThumbnailsProvider(_reading.opened)),
      pageCount: _reading.pageCount,
      current: _screens[_screenOf(_reading.page)],
      isRightToLeft: _reading.isRightToLeft,
    );
    if (page != null && mounted) _jump(page);
  }

  /// 1 for forward and -1 for back.
  void _turn(int direction) {
    _startFullScreen();
    if (_isAtEnd && direction > 0) return _openNext();
    if (_reading.isStrip) {
      _showMenu(isShown: false);
      return _strip.currentState!.step(direction);
    }
    _turnTo(_screen + direction);
  }

  void _turnToEnd({required bool isStart}) {
    final screen = isStart ? 0 : _screens.length - 1;
    _showMenu(isShown: false);
    _jump(_screens[screen].first);
    // The page can be there already, but not from its top.
    _strip.currentState?.jumpTo(screen);
  }

  /// The side of the screen, -1 for the left and 1 for the right.
  void _turnToSide(int side) => _turn(_reading.isRightToLeft ? -side : side);

  void _tap(TapUpDetails details) {
    final place = details.localPosition;
    final third = context.size!.width / 3;
    // The sides don't wait for a second tap, so that a page turns at once.
    if (place.dx < third) return _turnToSide(-1);
    if (place.dx > 2 * third) return _turnToSide(1);
    _tapMiddle(place);
  }

  /// A browser reports a tap on what a screen reader sees without its place.
  void _tapMiddle(Offset place) {
    _startFullScreen();
    if (_secondTap?.isActive ?? false) {
      _secondTap!.cancel();
      _pages.currentState?.toggleZoom(place);
      _strip.currentState?.toggleZoom(place);
      return;
    }
    _secondTap = Timer(kDoubleTapTimeout, () => _showMenu(isShown: !_hasMenu));
  }

  KeyEventResult _press(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    // A button of the menu needs these two for itself.
    final isFree = _focus.hasPrimaryFocus;
    final action = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => () => _turnToSide(-1),
      LogicalKeyboardKey.arrowRight => () => _turnToSide(1),
      LogicalKeyboardKey.arrowDown ||
      LogicalKeyboardKey.pageDown => () => _turn(1),
      LogicalKeyboardKey.arrowUp ||
      LogicalKeyboardKey.pageUp => () => _turn(-1),
      LogicalKeyboardKey.space when isFree => () => _turn(1),
      LogicalKeyboardKey.home => () => _turnToEnd(isStart: true),
      LogicalKeyboardKey.end => () => _turnToEnd(isStart: false),
      LogicalKeyboardKey.enter when isFree => () => _showMenu(
        isShown: !_hasMenu,
      ),
      LogicalKeyboardKey.escape =>
        _hasMenu ? () => _showMenu(isShown: false) : () => _close(context),
      _ => null,
    };
    if (action == null) return KeyEventResult.ignored;
    // The browser doesn't count Escape as a key that can start it.
    if (event.logicalKey != LogicalKeyboardKey.escape) _startFullScreen();
    action();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final Reading(:work, :rendition, :page, :pageCount) = _reading;
    final screen = _screen;
    final List<int>(:first, :last) = _screens[_screenOf(page)];
    final placeText = _isAtEnd
        ? l10n.theEnd
        : first == last
        ? l10n.pageOf(first + 1, pageCount)
        : l10n.pagesOf(first + 1, last + 1, pageCount);
    final comics = ref.watch(comicRepositoryProvider);
    ImageProvider imageOf(int page, Size within) =>
        comics.page(rendition.id, page, within, copy: _reading.copy);
    // Also without the menu, so that they stay while the comic is open.
    final thumbnails = ref.watch(pageThumbnailsProvider(_reading.opened));
    final place = _place;
    final title = place?.title ?? work.title;
    final detail = place == null
        ? null
        : numberName(l10n, place.number, place.numberUnit) ?? work.title;
    final ScreenSettings(:isAnimated, :background, :canZoomOut, :isSliderLeft) =
        widget.settings;
    final around = bayunTheme(
      background == PageBackground.light ? Palette.light : Palette.dark,
    );
    final hasEdgeColors = background == PageBackground.automatic;
    final isStrip = _reading.isStrip;
    final isBroken = isStrip
        ? _broken.isNotEmpty
        : !_isAtEnd && _screens[screen].any(_broken.contains);
    // A browser would click what a screen reader sees instead of the buttons on
    // the page.
    final hasButtons = isBroken || _isAtEnd;
    final next = place?.next;
    final end = ReaderEnd(
      next: next == null
          ? null
          : numberName(l10n, next.number, next.numberUnit) ?? next.title,
      cover: ref.watch(coversProvider).of(next?.cover),
      onNext: _openNext,
      onSeries: place == null ? null : _openSeries,
      onLibrary: () => _close(context),
    );
    final sides = [
      // A strip moves by a part of a page, so it can always move.
      _side(
        isStrip ? l10n.scrollBack : l10n.previousPage,
        isStrip || screen > 0 ? () => _turn(-1) : null,
      ),
      Expanded(
        // The buttons there can be wider than a third of a phone.
        flex: _isAtEnd ? 8 : 1,
        child: Align(
          alignment: Alignment.topCenter,
          child: Semantics(
            container: true,
            liveRegion: true,
            button: !hasButtons,
            label: placeText,
            hint: hasButtons
                ? null
                : _hasMenu
                ? l10n.hideReaderMenu
                : l10n.showReaderMenu,
            onTap: hasButtons
                ? null
                : () => _tapMiddle(_mouse ?? context.size!.center(Offset.zero)),
            // Not over the buttons there, because a browser would click it.
            child: SizedBox(
              width: double.infinity,
              height: _isAtEnd ? 1 : double.infinity,
            ),
          ),
        ),
      ),
      _side(
        isStrip ? l10n.scrollForward : l10n.nextPage,
        _isAtEnd ? null : () => _turn(1),
      ),
    ];
    return Title(
      title: '${[title, ?detail].join(', ')} · $appName',
      color: Theme.of(context).colorScheme.primary,
      child: FocusScope(
        node: _focus,
        autofocus: true,
        onKeyEvent: _press,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Listener(
              onPointerHover: (event) => _mouse = event.localPosition,
              child: GestureDetector(
                onTapUp: _tap,
                excludeFromSemantics: true,
                child: Theme(
                  data: around,
                  child: Material(
                    color: around.colorScheme.surface,
                    child: MediaQuery(
                      data: MediaQuery.of(
                        context,
                      ).copyWith(disableAnimations: isAnimated ? null : true),
                      child: isStrip
                          ? PageStrip(
                              key: _strip,
                              count: pageCount,
                              page: page,
                              imageOf: imageOf,
                              ratioOf: _reading.ratioOf,
                              hasEdgeColors: hasEdgeColors,
                              end: end,
                              onPage: _turnTo,
                              onEnd: _setEnd,
                              onBroken: _setBroken,
                            )
                          : FixedPages(
                              key: _pages,
                              screens: _screens,
                              screen: screen,
                              imageOf: imageOf,
                              isRightToLeft: _reading.isRightToLeft,
                              canZoomOut: canZoomOut,
                              hasEdgeColors: hasEdgeColors,
                              end: end,
                              onScreen: _turnTo,
                              onSize: _setSize,
                              onBroken: _setBroken,
                            ),
                    ),
                  ),
                ),
              ),
            ),
            // Only for a screen reader. Touches go through to the page.
            Row(
              textDirection: _reading.isRightToLeft
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              children: sides,
            ),
            if (_hasMenu)
              ReaderMenu(
                title: title,
                detail: detail,
                place: placeText,
                page: page,
                pageCount: pageCount,
                isRightToLeft: _reading.isRightToLeft,
                isStrip: isStrip,
                isSliderLeft: isSliderLeft,
                onClose: () => _close(context),
                onSettings: () =>
                    unawaited(showReaderSettings(context, work.id)),
                thumbnails: thumbnails,
                onThumbnails: () => unawaited(_choosePage()),
                isFullScreen: ref.watch(fullScreenProvider),
                onFullScreen: _toggleFullScreen,
                onPage: _goTo,
                jumpedFrom: _jumpedFrom,
                onJump: _jump,
              ),
          ],
        ),
      ),
    );
  }

  Widget _side(String label, VoidCallback? onTap) => Expanded(
    child: onTap == null
        ? const SizedBox.expand()
        : Semantics(
            container: true,
            button: true,
            label: label,
            onTap: onTap,
            child: const SizedBox.expand(),
          ),
  );
}
