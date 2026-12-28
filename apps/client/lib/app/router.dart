// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/connection.dart';
import 'package:bayun/features/connect/connect_screen.dart';
import 'package:bayun/features/connect/profiles_screen.dart';
import 'package:bayun/features/library/library_screen.dart';
import 'package:bayun/features/settings/licenses_screen.dart';
import 'package:bayun/features/settings/settings_screen.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/routes.dart';
import 'package:design/design.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Connects the addresses with the screens, and leads to the screen that the
/// connection needs: sign in, choose a profile, then everything else.
final routerProvider = Provider<GoRouter>((ref) {
  final connection = ValueNotifier(ref.read(connectionProvider));
  ref.listen(connectionProvider, (_, next) => connection.value = next);
  final router = _createRouter(connection);
  ref
    ..onDispose(connection.dispose)
    ..onDispose(router.dispose);
  return router;
});

/// Where to go instead of [address], or `null` to stay. The address that the
/// person wanted waits in `from`.
String? redirect(Uri address, Connection? connection) {
  final needed = switch (connection) {
    null => Routes.connect,
    Connection(profileId: null) => Routes.profiles,
    _ => null,
  };
  if (address.path == needed) return null;
  final isBefore = [Routes.connect, Routes.profiles].contains(address.path);
  final from = isBefore ? address.queryParameters['from'] : '$address';
  if (needed == null) return isBefore ? from ?? Routes.library : null;
  return Uri(
    path: needed,
    queryParameters: from == null || from == Routes.library
        ? null
        : {'from': from},
  ).toString();
}

GoRouter _createRouter(ValueNotifier<Connection?> connection) => GoRouter(
  refreshListenable: connection,
  redirect: (context, state) => redirect(state.uri, connection.value),
  // An address that doesn't exist, such as an old link, leads to the library.
  onException: (context, state, router) => router.go(Routes.library),
  routes: [
    GoRoute(
      path: Routes.connect,
      builder: (context, state) => const ConnectScreen(),
    ),
    GoRoute(
      path: Routes.profiles,
      builder: (context, state) => const ProfilesScreen(),
    ),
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
