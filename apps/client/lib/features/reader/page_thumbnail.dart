// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:typed_data';

import 'package:bayun/data/page_thumbnails.dart';
import 'package:design/design.dart';
import 'package:material_ui/material_ui.dart';

/// A small image of a page, or an empty place while there is none. The number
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
  late final Timer? _wait = _file == null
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
    if (mounted && file != null) setState(() => _file = file);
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
          child: _file == null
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
