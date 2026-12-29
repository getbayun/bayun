// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/comics.dart';
import 'package:bayun/features/reader/fixed_pages.dart';
import 'package:bayun/features/reader/reader_controller.dart';
import 'package:bayun/features/reader/reader_menu.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:bayun/shared/load_problem.dart';
import 'package:bayun/shared/number_name.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:design/design.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Reads a work. This is the part that every format has (ADR-0090): the menu,
/// the taps, the keys and the progress.
class ReaderScreen extends ConsumerWidget {
  const new(this.work, {this.series, super.key});

  final String work;

  /// The series it was opened from.
  final String? series;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final provider = readerProvider(work);
    final screen = switch (ref.watch(provider)) {
      AsyncData(:final value) when value.isSupported => _Reader(
        value,
        series: series,
        onPage: ref.read(provider.notifier).goTo,
        onLeave: ref.read(provider.notifier).leave,
      ),
      AsyncData() => _Notice(
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(l10n.problemFormat),
        ),
      ),
      AsyncError(:final error, isLoading: false) => _Notice(
        LoadProblem(error, onRetry: () => ref.invalidate(provider)),
      ),
      _ => _Notice(
        Center(child: LoadingIndicator(semanticsLabel: l10n.loading)),
      ),
    };
    // Dark in both themes (ADR-0030).
    return Theme(
      data: bayunTheme(Palette.dark),
      child: Scaffold(body: screen),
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
    required this.series,
    required this.onPage,
    required this.onLeave,
  });

  final Reading reading;
  final String? series;
  final ValueChanged<int> onPage;

  /// The app isn't on the screen any more.
  final VoidCallback onLeave;

  @override
  ConsumerState<_Reader> createState() => _ReaderState();
}

class _ReaderState extends ConsumerState<_Reader> {
  final _focus = FocusScopeNode(debugLabel: 'Reader');
  final _content = GlobalKey<FixedPagesState>();
  late final AppLifecycleListener _lifecycle;
  bool _hasMenu = true;

  /// The pages that show a problem now.
  final _broken = <int>{};

  /// Waits for the second tap of a double one.
  Timer? _secondTap;

  /// Where the mouse is, if there is one.
  Offset? _mouse;

  Reading get _reading => widget.reading;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: widget.onLeave);
  }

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

  void _setBroken(int page, {required bool isBroken}) {
    if (!mounted) return;
    setState(() => isBroken ? _broken.add(page) : _broken.remove(page));
  }

  /// Someone reads on, so the menu goes away.
  void _turnTo(int page) {
    _showMenu(isShown: false);
    widget.onPage(page);
  }

  void _turn(int by) => _turnTo(_reading.page + by);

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
    if (_secondTap?.isActive ?? false) {
      _secondTap!.cancel();
      _content.currentState?.toggleZoom(place);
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
      LogicalKeyboardKey.home => () => _turnTo(0),
      LogicalKeyboardKey.end => () => _turnTo(_reading.pageCount - 1),
      LogicalKeyboardKey.enter when isFree => () => _showMenu(
        isShown: !_hasMenu,
      ),
      LogicalKeyboardKey.escape =>
        _hasMenu ? () => _showMenu(isShown: false) : () => _close(context),
      _ => null,
    };
    if (action == null) return KeyEventResult.ignored;
    action();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final Reading(:work, :rendition, :page, :pageCount) = _reading;
    final comics = ref.watch(comicRepositoryProvider);
    final place =
        work.series
            .where((place) => place.seriesId == widget.series)
            .firstOrNull ??
        work.series.firstOrNull;
    final title = place?.title ?? work.title;
    final detail = place == null
        ? null
        : numberName(l10n, place.number, place.numberUnit) ?? work.title;
    final isBroken = _broken.contains(page);
    final sides = [
      _side(l10n.previousPage, page > 0 ? () => _turn(-1) : null),
      Expanded(
        child: Semantics(
          container: true,
          liveRegion: true,
          button: !isBroken,
          label: l10n.pageOf(page + 1, pageCount),
          hint: isBroken
              ? null
              : _hasMenu
              ? l10n.hideReaderMenu
              : l10n.showReaderMenu,
          // A browser would click this instead of the button on the page.
          onTap: isBroken
              ? null
              : () => _tapMiddle(_mouse ?? context.size!.center(Offset.zero)),
          child: const SizedBox.expand(),
        ),
      ),
      _side(l10n.nextPage, page + 1 < pageCount ? () => _turn(1) : null),
    ];
    return Title(
      title: '${[title, ?detail].join(', ')} · Bayun',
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
                child: FixedPages(
                  key: _content,
                  count: pageCount,
                  page: page,
                  imageOf: (page) => comics.page(rendition.id, page),
                  isRightToLeft: _reading.isRightToLeft,
                  onPage: _turnTo,
                  onBroken: _setBroken,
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
                place: l10n.pageOf(page + 1, pageCount),
                page: page,
                pageCount: pageCount,
                isRightToLeft: _reading.isRightToLeft,
                onClose: () => _close(context),
                onPage: widget.onPage,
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
