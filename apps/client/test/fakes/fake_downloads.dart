// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:typed_data';

import 'package:api_client/models.dart';
import 'package:bayun/data/download_wait.dart';
import 'package:bayun/data/downloads.dart';

/// Keeps downloads in memory. Nothing comes on its own.
class FakeDownloads implements DownloadRepository {
  final _changes = StreamController<void>.broadcast();

  /// The queue in its order, then the ready ones.
  List<Download> list = [];

  /// What the person asked for, such as `pause 1`.
  final asked = <String>[];

  /// What can be read without the server, by the ID of the work.
  final copies = <String, FakeCopy>{};

  /// Thrown by the next [add].
  Exception? problem;

  void change(List<Download> next) {
    list = next;
    _changes.add(null);
  }

  Future<void> _ask(String what) async => asked.add(what);

  @override
  Future<List<Download>> all() async => list;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<bool> hasAny(String server) async => list.isNotEmpty;

  @override
  Future<DownloadedCopy?> copy(String work) async => copies[work];

  @override
  Future<void> remember(FullRendition rendition) async {
    for (final copy in copies.values) {
      if (copy.rendition.id == rendition.id) copy.rendition = rendition;
    }
  }

  @override
  int? freeBytes() => 61000000000;

  @override
  Future<void> add(String work) async {
    if (problem case final problem?) throw problem;
    asked.add('add $work');
    change([...list, fakeDownload(list.length + 1, work: work)]);
  }

  @override
  Future<void> addNext(FullWork work, int count) =>
      _ask('add $count after ${work.id}');

  /// What the device has now.
  DeviceNetwork connected = DeviceNetwork.wifi;

  @override
  DeviceNetwork network() => connected;

  @override
  Future<void> planLook({required bool isOn}) async {
    if (isOn) asked.add('plan a look');
  }

  @override
  String? maker = 'xiaomi';

  @override
  void openSystemSettings() => asked.add('open settings');

  @override
  Future<void> restart() => _ask('restart');

  @override
  Future<void> pauseAll() => _ask('pause all');

  @override
  Future<void> resumeAll() => _ask('resume all');

  bool hasPause = false;

  @override
  Future<bool> isPaused() async => hasPause;

  @override
  Future<void> retry(int id) => _ask('retry $id');

  @override
  Future<void> moveToFront(int id) => _ask('front $id');

  @override
  Future<void> remove(int id) => _ask('remove $id');

  @override
  Future<void> start() async {}

  @override
  Future<void> clear(String server) async => change([]);
}

/// Every page and thumbnail is [picture], unless [thumbnails] says something
/// else.
class FakeCopy implements DownloadedCopy {
  new(this.work, this.rendition, this.picture);

  @override
  final FullWork work;

  @override
  FullRendition rendition;

  final Uint8List picture;

  /// `null` stands for one that hasn't come yet.
  final thumbnails = <int, Uint8List?>{};

  /// Pages that are gone.
  final missing = <int>{};

  @override
  Future<Uint8List?> page(int number) async =>
      missing.contains(number) ? null : picture;

  @override
  Future<Uint8List?> thumbnail(int number) async =>
      thumbnails.containsKey(number) ? thumbnails[number] : picture;
}

/// A volume of Senvar with 40 pages.
Download fakeDownload(
  int id, {
  String? work,
  DownloadState state = DownloadState.waiting,
  DownloadState thumbnails = DownloadState.waiting,
  DownloadProblem? problem,
  int pagesReady = 0,
  int thumbnailsReady = 0,
  int? bytes,
  bool isRead = false,
}) => Download(
  id: id,
  state: state,
  problem: problem,
  work: FullWork(
    id: work ?? '1$id',
    title: 'Senvar',
    editions: const [],
    firstPublished: null,
    series: [
      PlaceInSeries(
        seriesId: '1',
        title: 'Senvar',
        number: '$id',
        numberUnit: NumberUnit.volume,
        next: null,
      ),
    ],
  ),
  rendition: FullRendition.fromJson({
    'id': work ?? '1$id',
    'kind': 'comic',
    'format': 'cbz',
    'capabilities': ['pages'],
    'cover': null,
    'page_settings': null,
    'right_to_left': false,
    'progress': {
      'fraction': 0,
      'is_read': isRead,
      'last_finished_at': null,
      'position': null,
      'times_read': 0,
      'updated_at': null,
    },
    'pages': [
      for (var i = 0; i < 40; i++) {'width': 200, 'height': 300},
    ],
  }),
  pagesReady: pagesReady,
  thumbnails: thumbnails,
  thumbnailsReady: thumbnailsReady,
  bytes: bytes,
);
