// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/server.dart';
import 'package:bayun/features/connect/connect_controller.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/narrow_screen.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Connects the app to a server: first its address, then the account.
class ConnectScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends ConsumerState<ConnectScreen> {
  // Lives as long as the screen, so going back keeps the typed address.
  final _address = TextEditingController();

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final server = ref.watch(
      connectControllerProvider.select((state) => state.server),
    );
    return server == null ? _AddressForm(_address) : _SignInForm(server);
  }
}

class _AddressForm extends ConsumerStatefulWidget {
  const new(this.address);

  final TextEditingController address;

  @override
  ConsumerState<_AddressForm> createState() => _AddressFormState();
}

class _AddressFormState extends ConsumerState<_AddressForm> {
  final _form = GlobalKey<FormState>();

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    await ref
        .read(connectControllerProvider.notifier)
        .findServer(widget.address.text);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Form(
      key: _form,
      child: NarrowScreen(
        title: l10n.connectTitle,
        children: [
          TextFormField(
            controller: widget.address,
            autofocus: true,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            autocorrect: false,
            autofillHints: const [AutofillHints.url],
            decoration: InputDecoration(
              labelText: l10n.serverAddress,
              helperText: l10n.serverAddressHint,
              helperMaxLines: 3,
              border: const OutlineInputBorder(),
            ),
            validator: (text) => _required(l10n, text),
            onFieldSubmitted: (_) => _submit(),
          ),
          _Submit(label: l10n.next, onPressed: _submit),
        ],
      ),
    );
  }
}

class _SignInForm extends ConsumerStatefulWidget {
  const new(this.server);

  final Uri server;

  @override
  ConsumerState<_SignInForm> createState() => _SignInFormState();
}

class _SignInFormState extends ConsumerState<_SignInForm> {
  final _form = GlobalKey<FormState>();
  final _login = TextEditingController();
  final _password = TextEditingController();
  final _deviceName = TextEditingController();
  bool _showsPassword = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_deviceName.text.isNotEmpty) return;
    final l10n = AppLocalizations.of(context);
    _deviceName.text = kIsWeb
        ? l10n.deviceNameBrowser
        : l10n.deviceNameDefault(_nameOf(defaultTargetPlatform));
  }

  static String _nameOf(TargetPlatform platform) => switch (platform) {
    TargetPlatform.android => 'Android',
    TargetPlatform.iOS => 'iOS',
    TargetPlatform.macOS => 'macOS',
    TargetPlatform.windows => 'Windows',
    TargetPlatform.linux => 'Linux',
    TargetPlatform.fuchsia => 'Fuchsia',
  };

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    _deviceName.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    TextInput.finishAutofillContext();
    await ref
        .read(connectControllerProvider.notifier)
        .signIn(
          login: _login.text.trim(),
          password: _password.text,
          deviceName: _deviceName.text.trim(),
        );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    return Form(
      key: _form,
      child: AutofillGroup(
        child: NarrowScreen(
          title: l10n.signInTitle,
          children: [
            Text(widget.server.toString()),
            if (ref.watch(ownServerProvider) == null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: ref
                      .read(connectControllerProvider.notifier)
                      .changeServer,
                  child: Text(l10n.changeServer),
                ),
              ),
            if (!widget.server.isScheme('https'))
              Card.filled(
                color: colors.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    l10n.notEncrypted,
                    style: TextStyle(color: colors.onErrorContainer),
                  ),
                ),
              ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _login,
              autofocus: true,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.username],
              decoration: InputDecoration(
                labelText: l10n.login,
                border: const OutlineInputBorder(),
              ),
              validator: (text) => _required(l10n, text),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _password,
              obscureText: !_showsPassword,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.password],
              decoration: InputDecoration(
                labelText: l10n.password,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  onPressed: () =>
                      setState(() => _showsPassword = !_showsPassword),
                  icon: Icon(
                    _showsPassword ? Icons.visibility_off : Icons.visibility,
                  ),
                  tooltip: _showsPassword
                      ? l10n.hidePassword
                      : l10n.showPassword,
                ),
              ),
              validator: (text) => _required(l10n, text),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _deviceName,
              textInputAction: TextInputAction.go,
              decoration: InputDecoration(
                labelText: l10n.deviceName,
                border: const OutlineInputBorder(),
              ),
              validator: (text) => _required(l10n, text),
              onFieldSubmitted: (_) => _submit(),
            ),
            _Submit(label: l10n.signInTitle, onPressed: _submit),
          ],
        ),
      ),
    );
  }
}

/// The button of a form, with the last problem above it.
class _Submit extends ConsumerWidget {
  const new({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(connectControllerProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        if (state.problem case final problem?) ...[
          ServerProblemText(problem),
          const SizedBox(height: 16),
        ],
        FilledButton(
          // Pressing it again while the server thinks does nothing. The button
          // stays enabled, so that it keeps the focus of the keyboard.
          onPressed: onPressed,
          child: state.isBusy
              ? SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(
                    color: Theme.of(context).colorScheme.onPrimary,
                    semanticsLabel: AppLocalizations.of(context).loading,
                  ),
                )
              : Text(label),
        ),
      ],
    );
  }
}

String? _required(AppLocalizations l10n, String? text) =>
    text == null || text.trim().isEmpty ? l10n.fieldEmpty : null;
