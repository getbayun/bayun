// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/app/app.dart';
import 'package:bayun/app/queue_transfer.dart'
    if (dart.library.js_interop) 'package:bayun/app/queue_transfer_web.dart';
import 'package:bayun/data/account.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/web_version.dart';
import 'package:bayun/features/settings/updates_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // With the part after `#`, which carries the code of a link (ADR-0085).
  setUrlStrategy(PathUrlStrategy(BrowserPlatformLocation(), true));
  // In a browser Flutter waits for the person to press a hidden button before
  // it describes the page to a screen reader. We always describe it (ADR-0005).
  if (kIsWeb) SemanticsBinding.instance.ensureSemantics();
  final connection = await const ConnectionStore().read();
  final container = ProviderContainer(
    overrides: [
      savedConnectionProvider.overrideWithValue(connection),
      queueTransferProvider.overrideWithValue(queueTransfer),
    ],
  );
  if (kIsWeb && connection != null) {
    unawaited(container.read(accountRepositoryProvider).renewCookie());
  }
  unawaited(container.read(updatesProvider.notifier).checkDaily());
  // It has to know from the start which version runs.
  container.read(webVersionProvider);
  runApp(
    UncontrolledProviderScope(container: container, child: const BayunApp()),
  );
}
