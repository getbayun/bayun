// SPDX-License-Identifier: MPL-2.0

import 'package:web/web.dart';

/// Loads the app again at the same address. The server tells the browser to
/// check every file, so it gets the new ones.
void reloadPage() => window.location.reload();
