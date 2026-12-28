// SPDX-License-Identifier: MPL-2.0

/// The addresses of the screens. A feature opens a screen of another feature by
/// its address, so that it doesn't have to import it (ADR-0081).
abstract final class Routes {
  static const connect = '/connect';

  /// Shows a link that was opened or pasted. The link itself isn't in the
  /// address, because its code is a secret.
  static const connectLink = '/connect/link';
  static const profiles = '/profiles';
  static const library = '/';
  static const settings = '/settings';
  static const addDevice = '/settings/add-device';
  static const updates = '/settings/updates';
  static const licenses = '/settings/licenses';
}
