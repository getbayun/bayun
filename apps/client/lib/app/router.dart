// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/features/library/library_screen.dart';
import 'package:bayun/features/settings/licenses_screen.dart';
import 'package:bayun/features/settings/settings_screen.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:design/design.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Connects the addresses with the screens.
GoRouter createRouter() => GoRouter(
  // An address that doesn't exist, such as an old link, leads to the library.
  onException: (context, state, router) => router.go(Routes.library),
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => _MainPlaces(shell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: Routes.library,
              builder: (context, state) => const LibraryScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: Routes.settings,
              builder: (context, state) => const SettingsScreen(),
              routes: [
                GoRoute(
                  path: 'licenses',
                  builder: (context, state) => const LicensesScreen(),
                ),
              ],
            ),
          ],
        ),
      ],
    ),
  ],
);

/// The main places with the navigation around them.
class _MainPlaces extends StatelessWidget {
  const new(this.shell);

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // The same order as the branches above.
    final places = [
      Place(
        label: l10n.libraryTitle,
        icon: Icons.menu_book_outlined,
        selectedIcon: Icons.menu_book,
      ),
      Place(
        label: l10n.settingsTitle,
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings,
      ),
    ];
    return Title(
      title: '${places[shell.currentIndex].label} · Bayun',
      color: Theme.of(context).colorScheme.primary,
      child: MainNavigation(
        places: places,
        selected: shell.currentIndex,
        // A second press on the current place returns to its first screen.
        onSelected: (index) =>
            shell.goBranch(index, initialLocation: index == shell.currentIndex),
        expandLabel: l10n.navigationExpand,
        collapseLabel: l10n.navigationCollapse,
        child: shell,
      ),
    );
  }
}
