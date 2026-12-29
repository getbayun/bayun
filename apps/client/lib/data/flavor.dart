// SPDX-License-Identifier: MPL-2.0

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The name of the installed app (ADR-0094).
const appName = appFlavor == 'dev' ? 'Bayun Dev' : 'Bayun';

/// Whether this is Bayun Dev, the app with early versions. Replaced in tests.
final isDevProvider = Provider<bool>((ref) => appFlavor == 'dev');
