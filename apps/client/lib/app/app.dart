// SPDX-License-Identifier: MPL-2.0

import 'package:design/design.dart';
import 'package:material_ui/material_ui.dart';

class BayunApp extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Bayun',
    theme: bayunTheme(Palette.light),
    darkTheme: bayunTheme(Palette.dark),
    builder: (context, child) => FocusRing(child: child!),
    home: const _StartPage(),
  );
}

/// Shown until the app has its first real screen.
class _StartPage extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Semantics(
        headingLevel: 1,
        child: Text('Bayun', style: Theme.of(context).textTheme.displayLarge),
      ),
    ),
  );
}
