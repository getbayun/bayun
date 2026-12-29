// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/features/reader/edge_colors.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// Loads a page before someone sees it, and says how large its image is.
void loadPage(
  ImageProvider image,
  BuildContext context, {
  required ValueChanged<Size> onSize,
  required bool hasEdgeColors,
}) {
  // The page itself says when it can't be shown, so nobody waits here.
  unawaited(precacheImage(image, context, onError: (_, _) {}));
  final stream = image.resolve(createLocalImageConfiguration(context));
  late final ImageStreamListener listener;
  listener = ImageStreamListener((info, _) {
    final size = Size(info.image.width / 1, info.image.height / 1);
    if (hasEdgeColors) unawaited(EdgeColors.find(image, info.image.clone()));
    info.dispose();
    stream.removeListener(listener);
    // It can come at once, while widgets are being built.
    scheduleMicrotask(() {
      if (context.mounted) onSize(size);
    });
  }, onError: (_, _) => stream.removeListener(listener));
  stream.addListener(listener);
}

/// One page, or a way to try again when it can't be shown.
class PageImage extends StatefulWidget {
  const new(
    this.image, {
    required this.alignment,
    required this.hasEdgeColors,
    required this.onBroken,
    super.key,
  });

  final ImageProvider image;
  final Alignment alignment;

  /// Whether the space around the page takes the colours of its edges.
  final bool hasEdgeColors;
  final void Function({required bool isBroken}) onBroken;

  @override
  State<PageImage> createState() => _PageImageState();
}

class _PageImageState extends State<PageImage> {
  int _attempt = 0;

  /// Known only after the image came.
  EdgeColors? _edges;
  double? _ratio;
  ImageStream? _stream;
  late final _listener = ImageStreamListener(_setEdges, onError: (_, _) {});

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _listen();
  }

  @override
  void didUpdateWidget(PageImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.image != oldWidget.image ||
        widget.hasEdgeColors != oldWidget.hasEdgeColors) {
      _listen();
    }
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  void _listen() {
    _stream?.removeListener(_listener);
    _stream = null;
    if (!widget.hasEdgeColors) return;
    _stream = widget.image.resolve(createLocalImageConfiguration(context))
      ..addListener(_listener);
  }

  void _setEdges(ImageInfo info, bool isSynchronous) {
    final page = widget.image;
    final ratio = info.image.width / info.image.height;
    final known = EdgeColors.known(page);
    final image = known == null ? info.image.clone() : null;
    info.dispose();
    void show(EdgeColors edges) {
      _edges = edges;
      _ratio = ratio;
    }

    // An image in memory comes while widgets are being built.
    if (known != null) {
      return isSynchronous ? show(known) : setState(() => show(known));
    }
    unawaited(
      EdgeColors.find(page, image!).then((edges) {
        if (mounted && widget.image == page) setState(() => show(edges));
      }),
    );
  }

  Future<void> _tryAgain() async {
    await widget.image.evict();
    if (!mounted) return;
    setState(() => _attempt++);
    _listen();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final image = Image(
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
    return CustomPaint(
      painter: switch ((_edges, _ratio)) {
        (final edges?, final ratio?) when widget.hasEdgeColors => EdgePainter(
          edges,
          ratio: ratio,
          alignment: widget.alignment,
        ),
        _ => null,
      },
      child: image,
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
