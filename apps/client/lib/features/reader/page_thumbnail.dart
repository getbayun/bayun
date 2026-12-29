// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:typed_data';

import 'package:bayun/data/page_thumbnails.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:design/design.dart';
import 'package:material_ui/material_ui.dart';

/// A small image of a page, an empty place while it is on its way, or the logo
/// when the server can't make it. The number
/// of the page has to stand next to it. Another [page] needs another key.
class PageThumbnail extends StatefulWidget {
  const new(this.thumbnails, this.page, {super.key});

  final PageThumbnails thumbnails;

  /// Counted from 0.
  final int page;

  @override
  State<PageThumbnail> createState() => _PageThumbnailState();
}

class _PageThumbnailState extends State<PageThumbnail> {
  /// Someone who scrolls or drags past doesn't need it.
  static const _pause = Duration(milliseconds: 150);

  late Uint8List? _file = widget.thumbnails.ready(widget.page);
  late final Timer? _wait =
      _file == null && !widget.thumbnails.isMissing(widget.page)
      ? Timer(_pause, () => unawaited(_load()))
      : null;
  final _gone = Completer<void>();

  @override
  void initState() {
    super.initState();
    // Starts it.
    _wait?.isActive;
  }

  @override
  void dispose() {
    _wait?.cancel();
    _gone.complete();
    super.dispose();
  }

  Future<void> _load() async {
    final file = await widget.thumbnails.load(widget.page, gone: _gone.future);
    if (mounted) setState(() => _file = file);
  }

  @override
  Widget build(BuildContext context) {
    final empty = SizedBox.expand(
      child: ColoredBox(
        // The containers of the theme all have the colour of the panel.
        color: Theme.of(context).colorScheme.surface,
      ),
    );
    return AspectRatio(
      aspectRatio: 1 / CoverTile.heightToWidth,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: widget.thumbnails.isMissing(widget.page)
              ? Stack(
                  children: [
                    empty,
                    const Positioned.fill(child: _None()),
                  ],
                )
              : _file == null
              ? empty
              : Image.memory(
                  _file!,
                  excludeFromSemantics: true,
                  frameBuilder: (context, child, frame, _) =>
                      frame == null ? empty : child,
                  errorBuilder: (context, error, _) => empty,
                ),
        ),
      ),
    );
  }
}

class _None extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final color = colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.all(8),
      // Large text gets smaller, because the place doesn't grow.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          spacing: 8,
          children: [
            CatMark(size: 40, color: color),
            Text(
              AppLocalizations.of(context).noThumbnail,
              style: textTheme.labelMedium!.copyWith(color: color),
            ),
          ],
        ),
      ),
    );
  }
}
