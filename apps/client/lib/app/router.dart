// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/connection.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/flavor.dart';
import 'package:bayun/data/pairing.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/features/connect/connect_screen.dart';
import 'package:bayun/features/connect/link_screen.dart';
import 'package:bayun/features/connect/profiles_screen.dart';
import 'package:bayun/features/devices/add_device_screen.dart';
import 'package:bayun/features/downloads/downloads_screen.dart';
import 'package:bayun/features/library/library_screen.dart';
import 'package:bayun/features/library/series_screen.dart';
import 'package:bayun/features/reader/reader_screen.dart';
import 'package:bayun/features/settings/comics_settings_screen.dart';
import 'package:bayun/features/settings/download_settings_screen.dart';
import 'package:bayun/features/settings/licenses_screen.dart';
import 'package:bayun/features/settings/settings_screen.dart';
import 'package:bayun/features/settings/updates_controller.dart';
import 'package:bayun/features/settings/updates_screen.dart';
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
  // The link to show, kept here because its code must not stay in an address
  // or in the history of the browser (ADR-0085).
  final link = ValueNotifier<PairingLink?>(null);
  ref.listen(connectionProvider, (previous, next) {
    if (previous == null) link.value = null;
    connection.value = next;
  });

  String? go(Uri address) {
    if (linkIn(address, ref.read(ownServerProvider)) case final opened?) {
      link.value = opened;
      return Routes.connectLink;
    }
    if (address.path != Routes.connectLink) link.value = null;
    return redirect(address, connection.value, hasLink: link.value != null);
  }

  final router = _createRouter(
    connection,
    go,
    link,
    hasDownloads: ref.read(downloadRepositoryProvider) != null,
  );
  ref
    ..onDispose(connection.dispose)
    ..onDispose(link.dispose)
    ..onDispose(router.dispose);
  return router;
});

/// The link that connects a device, when [address] is one. A browser opens the
/// ordinary link of its [ownServer], and Android passes the one for the app.
PairingLink? linkIn(Uri address, Uri? ownServer) => switch (address) {
  Uri(scheme: 'bayun') => PairingLink.parse('$address'),
  Uri(path: Routes.connect, fragment: final code)
      when code.isNotEmpty && ownServer != null =>
    PairingLink(server: ownServer, code: code),
  _ => null,
};

/// Where to go instead of [address], or `null` to stay. The address that the
/// person wanted waits in `from`.
String? redirect(Uri address, Connection? connection, {bool hasLink = false}) {
  if (address.path == Routes.connectLink && hasLink) return null;
  final needed = switch (connection) {
    null => Routes.connect,
    Connection(profileId: null) => Routes.profiles,
    _ => null,
  };
  if (address.path == needed) return null;
  final isBefore = [
    Routes.connect,
    Routes.connectLink,
    Routes.profiles,
  ].contains(address.path);
  final from = isBefore ? address.queryParameters['from'] : '$address';
  if (needed == null) return isBefore ? from ?? Routes.library : null;
  return Uri(
    path: needed,
    queryParameters: from == null || from == Routes.library
        ? null
        : {'from': from},
  ).toString();
}

GoRouter _createRouter(
  ValueNotifier<Connection?> connection,
  String? Function(Uri address) redirect,
  ValueNotifier<PairingLink?> link, {
  required bool hasDownloads,
}) {
  final window = GlobalKey<NavigatorState>();
  // Without the navigation around it.
  GoRoute reader() => GoRoute(
    path: 'read/:work',
    parentNavigatorKey: window,
    builder: (context, state) => ReaderScreen(
      state.pathParameters['work']!,
      series: state.pathParameters['id'],
    ),
  );
  return GoRouter(
    navigatorKey: window,
    refreshListenable: connection,
    redirect: (context, state) => redirect(state.uri),
    // An address that doesn't exist, such as an old link, leads to the library.
    onException: (context, state, router) => router.go(Routes.library),
    routes: [
      GoRoute(
        path: Routes.connect,
        builder: (context, state) => const ConnectScreen(),
      ),
      GoRoute(
        path: Routes.connectLink,
        // Another link can come while this screen is open. Without a link the
        // redirect above leads away from here.
        builder: (context, state) => ValueListenableBuilder(
          valueListenable: link,
          builder: (context, link, _) =>
              link == null ? const SizedBox.shrink() : LinkScreen(link),
        ),
      ),
      GoRoute(
        path: Routes.profiles,
        builder: (context, state) => const ProfilesScreen(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) =>
            _MainPlaces(shell, hasDownloads: hasDownloads),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.library,
                builder: (context, state) =>
                    LibraryScreen(search: state.uri.queryParameters['q'] ?? ''),
                routes: [
                  GoRoute(
                    path: 'series/:id',
                    builder: (context, state) => SeriesScreen(
                      state.pathParameters['id']!,
                      search: state.uri.queryParameters['q'] ?? '',
                    ),
                    routes: [reader()],
                  ),
                  reader(),
                ],
              ),
            ],
          ),
          if (hasDownloads)
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: Routes.downloads,
                  builder: (context, state) => const DownloadsScreen(),
                  routes: [reader()],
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
                    path: 'add-device',
                    builder: (context, state) => const AddDeviceScreen(),
                  ),
                  GoRoute(
                    path: 'comics',
                    builder: (context, state) => const ComicsSettingsScreen(),
                  ),
                  if (hasDownloads)
                    GoRoute(
                      path: 'downloads',
                      builder: (context, state) =>
                          const DownloadSettingsScreen(),
                    ),
                  GoRoute(
                    path: 'updates',
                    builder: (context, state) => const UpdatesScreen(),
                  ),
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
}

/// The main places with the navigation around them.
class _MainPlaces extends ConsumerWidget {
  const new(this.shell, {required this.hasDownloads});

  final StatefulNavigationShell shell;
  final bool hasDownloads;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A title is only set when it changes, so it has to change under the reader
    // to come back when the reader closes.
    final isCovered = !(ModalRoute.isCurrentOf(context) ?? true);
    final l10n = AppLocalizations.of(context);
    final version = ref.watch(
      updatesProvider.select((updates) => updates.value?.release?.version),
    );
    // The same order as the branches above.
    final places = [
      Place(
        label: l10n.libraryTitle,
        icon: Icons.menu_book_outlined,
        selectedIcon: Icons.menu_book,
      ),
      if (hasDownloads)
        Place(
          label: l10n.downloadsTitle,
          icon: Icons.download_outlined,
          selectedIcon: Icons.download,
        ),
      Place(
        label: l10n.settingsTitle,
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings,
        news: version == null ? null : l10n.updateAvailable(version),
      ),
    ];
    return Title(
      title: isCovered
          ? appName
          : '${places[shell.currentIndex].label} · $appName',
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
