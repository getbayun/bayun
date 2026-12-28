// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/connection.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/features/devices/add_device_controller.dart';
import 'package:bayun/features/devices/qr_code.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/progress_button.dart';
import 'package:bayun/shared/screen_heading.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:bayun/shared/top_row.dart';
import 'package:bayun/shared/warning_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Creates a link and a QR code that connect another device (ADR-0085).
class AddDeviceScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final link = ref.watch(addDeviceControllerProvider).value;
    final server = ref.watch(connectionProvider)?.server;
    return Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const TopRow.back(),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ScreenHeading(l10n.addDeviceTitle),
                        const SizedBox(height: 16),
                        if (server != null && isOnThisDevice(server))
                          WarningCard(l10n.addressOnlyHere),
                        if (link == null) const _Form() else _LinkView(link),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Form extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_Form> createState() => _FormState();
}

class _FormState extends ConsumerState<_Form> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();

  /// `null` for every profile of the account.
  String? _profile;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    unawaited(
      ref
          .read(addDeviceControllerProvider.notifier)
          .create(deviceName: _name.text.trim(), profileId: _profile),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final link = ref.watch(addDeviceControllerProvider);
    final profiles = ref.watch(deviceProfilesProvider);
    if (profiles case AsyncError(:final error, isLoading: false)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ServerProblemText(ServerProblem.of(error)),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => ref.invalidate(deviceProfilesProvider),
            child: Text(l10n.retry),
          ),
        ],
      );
    }
    final list = profiles.value;
    if (list == null) {
      return Center(child: LoadingIndicator(semanticsLabel: l10n.loading));
    }
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _name,
            autofocus: true,
            textInputAction: TextInputAction.go,
            decoration: InputDecoration(
              labelText: l10n.newDeviceName,
              helperText: l10n.newDeviceNameHint,
              helperMaxLines: 3,
            ),
            validator: (text) =>
                text == null || text.trim().isEmpty ? l10n.fieldEmpty : null,
            onFieldSubmitted: (_) => _submit(),
          ),
          if (list.length > 1) ...[
            const SizedBox(height: 16),
            Text(l10n.newDeviceProfile),
            RadioGroup<String?>(
              groupValue: _profile,
              onChanged: (profile) => setState(() => _profile = profile),
              child: Column(
                children: [
                  RadioListTile<String?>(
                    value: null,
                    title: Text(l10n.allProfiles),
                  ),
                  for (final profile in list)
                    RadioListTile<String?>(
                      value: profile.id,
                      title: Text(l10n.onlyProfile(profile.name)),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (link case AsyncError(:final error)) ...[
            ServerProblemText(ServerProblem.of(error)),
            const SizedBox(height: 16),
          ],
          ProgressButton(
            label: l10n.createLink,
            isBusy: link.isLoading,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}

/// The QR code, the link and the time that is left.
class _LinkView extends ConsumerStatefulWidget {
  const new(this.link);

  final NewLink link;

  @override
  ConsumerState<_LinkView> createState() => _LinkViewState();
}

class _LinkViewState extends ConsumerState<_LinkView> {
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: '${widget.link.link.address}'));
    messenger.showSnackBar(SnackBar(content: Text(l10n.linkCopied)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final address = '${widget.link.link.address}';
    final left = widget.link.expiresAt.difference(DateTime.now());
    final again = ref.read(addDeviceControllerProvider.notifier).startAgain;
    if (left <= Duration.zero) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(liveRegion: true, child: Text(l10n.linkExpired)),
          const SizedBox(height: 16),
          FilledButton(onPressed: again, child: Text(l10n.createNewLink)),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.linkInstructions),
        const SizedBox(height: 16),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: QrCodeView(data: address, semanticsLabel: l10n.qrCode),
          ),
        ),
        const SizedBox(height: 16),
        // Whole minutes, so the text doesn't change every second.
        Text(l10n.linkTimeLeft((left.inSeconds / 60).ceil())),
        const SizedBox(height: 16),
        // SelectableText is a text field without a name for screen readers.
        SelectionArea(child: Text(address)),
        const SizedBox(height: 16),
        FilledButton(onPressed: _copy, child: Text(l10n.copyLink)),
        const SizedBox(height: 8),
        TextButton(onPressed: again, child: Text(l10n.createNewLink)),
      ],
    );
  }
}
