// SPDX-License-Identifier: MPL-2.0

/// The addresses of the screens. A feature opens a screen of another feature by
/// its address, so that it doesn't have to import it (ADR-0081).
abstract final class Routes {
  static const connect = '/connect';
  static const profiles = '/profiles';
  static const library = '/';
  static const settings = '/settings';
  static const licenses = '/settings/licenses';
}
