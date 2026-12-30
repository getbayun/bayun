// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/download_settings.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/read_downloads.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fakes/fake_downloads.dart';

void main() {
  /// Volumes 1 to 5 on the device. Only those in [read] are read.
  List<Download> volumes(Set<int> read) => [
    for (var i = 1; i <= 5; i++)
      fakeDownload(i, state: DownloadState.ready, isRead: read.contains(i)),
  ];

  List<int> gone(List<Download> all, int finished, int from) => [
    for (final one in readDownloads(all, all[finished - 1].work, from: from))
      one.id,
  ];

  test('counts back from the finished one', () {
    final all = volumes({1, 2, 3, 4});
    expect(gone(all, 4, 1), [4, 3, 2, 1]);
    expect(gone(all, 4, 2), [3, 2, 1]);
    expect(gone(all, 4, 3), [2, 1]);
    expect(gone(all, 4, 5), isEmpty);
  });

  test('keeps what is not read and what comes later', () {
    expect(gone(volumes({1, 3, 5}), 3, 1), [3, 1]);
    expect(gone(volumes({1, 3, 5}), 3, 2), [1]);
  });

  test('keeps what is still being downloaded', () {
    final all = [
      fakeDownload(1, isRead: true),
      fakeDownload(2, state: DownloadState.ready, isRead: true),
    ];
    expect(gone(all, 2, 2), isEmpty);
  });

  test('works also when the finished one is not on the device', () {
    final all = volumes({1, 2, 3});
    final finished = all[2].work;
    final here = all.take(2).toList();
    expect(readDownloads(here, finished, from: 2).map((one) => one.id), [2, 1]);
  });

  test('settings with unknown values stay as at the start', () {
    final read = DownloadSettings.fromJson(const {
      'is_wifi_only': 'yes',
      'at_once': 7,
      'while_reading': 5,
    });
    expect(read.isWifiOnly, isTrue);
    expect(read.atOnce, 3);
    expect(read.whileReading, 5);
    expect(read.deleteAfter, 0);
    final again = DownloadSettings.fromJson(
      const DownloadSettings(isWifiOnly: false, deleteAfter: 2).toJson(),
    );
    expect(again.isWifiOnly, isFalse);
    expect(again.deleteAfter, 2);
  });
}
