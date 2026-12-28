// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:material_ui/material_ui.dart';

/// All series of the profile. Empty until the app can connect a server.
class LibraryScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        children: [
          TopRow(child: ScreenHeading(l10n.libraryTitle)),
          Text(l10n.libraryEmpty),
        ],
      ),
    );
  }
}
