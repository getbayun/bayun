// SPDX-License-Identifier: MPL-2.0

/// Which pages are on the screen together, in reading order (ADR-0090).
///
/// The first page and every wide one stand alone, and so does a page that is
/// left without a pair. Without [isPaired] every page is alone.
List<List<int>> layOutPages(
  int count, {
  required bool isPaired,
  required bool isFirstAlone,
  required bool Function(int page) isWide,
}) {
  final screens = <List<int>>[];
  for (var page = 0; page < count; page = screens.last.last + 1) {
    final isAlone =
        !isPaired ||
        (page == 0 && isFirstAlone) ||
        page + 1 == count ||
        isWide(page) ||
        isWide(page + 1);
    screens.add([page, if (!isAlone) page + 1]);
  }
  return screens;
}
