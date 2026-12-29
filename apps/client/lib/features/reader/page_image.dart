// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// Loads a page before someone sees it, and says how large its image is.
void loadPage(
  ImageProvider image,
  BuildContext context, {
  required ValueChanged<Size> onSize,
}) {
  // The page itself says when it can't be shown, so nobody waits here.
  unawaited(precacheImage(image, context, onError: (_, _) {}));
  final stream = image.resolve(createLocalImageConfiguration(context));
  late final ImageStreamListener listener;
  listener = ImageStreamListener((info, _) {
    final size = Size(info.image.width / 1, info.image.height / 1);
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
    required this.onBroken,
    super.key,
  });

  final ImageProvider image;
  final Alignment alignment;
  final void Function({required bool isBroken}) onBroken;

  @override
  State<PageImage> createState() => _PageImageState();
}

class _PageImageState extends State<PageImage> {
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
