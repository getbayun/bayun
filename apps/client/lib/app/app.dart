// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/app/router.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:design/design.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class BayunApp extends StatefulWidget {
  const new({super.key});

  @override
  State<BayunApp> createState() => _BayunAppState();
}

class _BayunAppState extends State<BayunApp> {
  final GoRouter _router = createRouter();

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    title: 'Bayun',
    theme: bayunTheme(Palette.light),
    darkTheme: bayunTheme(Palette.dark),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    routerConfig: _router,
    builder: (context, child) => FocusRing(child: child!),
  );
}
