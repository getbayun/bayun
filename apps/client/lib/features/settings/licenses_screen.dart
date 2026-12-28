// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// The licenses of the software in the app, by package.
class LicensesScreen extends StatefulWidget {
  const new({super.key});

  @override
  State<LicensesScreen> createState() => _LicensesScreenState();
}

class _LicensesScreenState extends State<LicensesScreen> {
  final Future<List<MapEntry<String, List<String>>>> _licenses = _load();

  /// The texts of the licenses of every package, sorted by its name.
  static Future<List<MapEntry<String, List<String>>>> _load() async {
    final byPackage = <String, List<String>>{};
    await for (final license in LicenseRegistry.licenses) {
      final text = license.paragraphs.map((p) => p.text).join('\n\n');
      for (final package in license.packages) {
        byPackage.putIfAbsent(package, () => []).add(text);
      }
    }
    return byPackage.entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(8, 16, 24, 8),
            child: Row(
              children: [
                const BackButton(),
                const SizedBox(width: 8),
                Expanded(child: ScreenHeading(l10n.licenses)),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder(
              future: _licenses,
              builder: (context, snapshot) {
                final licenses = snapshot.data;
                if (licenses == null) {
                  return Center(
                    child: LoadingIndicator(semanticsLabel: l10n.loading),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  itemCount: licenses.length,
                  itemBuilder: (context, index) => _Package(licenses[index]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// A package that opens to show its licenses.
class _Package extends StatelessWidget {
  const new(this.package);

  final MapEntry<String, List<String>> package;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(16)),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: ExpansionTile(
        key: PageStorageKey(package.key),
        title: Text(package.key),
        subtitle: Text(
          AppLocalizations.of(context).licenseCount(package.value.length),
        ),
        backgroundColor: colors.surfaceContainer,
        collapsedBackgroundColor: colors.surfaceContainer,
        shape: shape,
        collapsedShape: shape,
        clipBehavior: Clip.antiAlias,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, text) in package.value.indexed) ...[
            if (index > 0) const Divider(height: 32),
            Text(text),
          ],
        ],
      ),
    );
  }
}
