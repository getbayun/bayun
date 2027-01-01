// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/app/router.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/flavor.dart';
import 'package:bayun/data/new_chapters.dart';
import 'package:bayun/data/progress.dart';
import 'package:bayun/data/read_downloads.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:design/design.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Opens what a tapped notification is about.
final openingProvider = Provider<void>((ref) {
  final taps = ref
      .watch(queueTransferProvider)
      ?.taps()
      .listen((link) => ref.read(routerProvider).go('$link'));
  ref.onDispose(() => unawaited(taps?.cancel()));
});

class BayunApp extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref
      ..watch(sendingProvider)
      ..watch(downloadingProvider)
      ..watch(deletingReadProvider)
      ..watch(lookingForNewProvider)
      ..watch(openingProvider);
    return MaterialApp.router(
      title: appName,
      theme: bayunTheme(Palette.light),
      darkTheme: bayunTheme(Palette.dark),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) => FocusRing(child: child!),
    );
  }
}
