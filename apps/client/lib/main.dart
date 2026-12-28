// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/app/app.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_web_plugins/url_strategy.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy();
  // In a browser Flutter waits for the person to press a hidden button before
  // it describes the page to a screen reader. We always describe it (ADR-0005).
  if (kIsWeb) SemanticsBinding.instance.ensureSemantics();
  runApp(const BayunApp());
}
