// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/waiting_store.dart';

/// Only the app for a device has a database (ADR-0098).
WaitingStore openWaitingStore() => MemoryWaitingStore();
