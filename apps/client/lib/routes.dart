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

  /// The library with only what has [text] in a title.
  static String search(String text) => _address(library, text);

  /// A series. The library behind it keeps its [search].
  static String series(String id, {String search = ''}) =>
      _address('/series/$id', search);

  /// Reads a work. The way back leads to its [series], or to the library.
  static String read(String work, {String? series, String search = ''}) =>
      _address('${series == null ? '' : '/series/$series'}/read/$work', search);

  /// Reads a work. The way back leads to the downloads.
  static String readDownload(String work) => '$downloads/read/$work';

  static String _address(String path, String search) => Uri(
    path: path,
    queryParameters: search.isEmpty ? null : {'q': search},
  ).toString();

  static const downloads = '/downloads';
  static const settings = '/settings';
  static const addDevice = '/settings/add-device';
  static const downloadSettings = '/settings/downloads';
  static const updates = '/settings/updates';
  static const comicsSettings = '/settings/comics';
  static const licenses = '/settings/licenses';
}
