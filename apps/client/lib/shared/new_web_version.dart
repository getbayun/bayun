// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/web_version.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Says that the server has a newer web app, or shows nothing (ADR-0091).
class NewWebVersion extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(webVersionProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Card.filled(
        margin: const EdgeInsets.only(bottom: 16),
        color: colors.secondaryContainer,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  l10n.newWebVersion,
                  style: TextStyle(color: colors.onSecondaryContainer),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: colors.onSecondaryContainer,
                ),
                onPressed: ref.watch(reloadPageProvider),
                child: Text(l10n.refresh),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
