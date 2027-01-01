// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:api_client/models.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/download_wait.dart';
import 'package:bayun/data/downloads_device.dart'
    if (dart.library.js_interop) 'package:bayun/data/downloads_web.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show ImageProvider;
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum DownloadState {
  /// In the queue. The first ones are being downloaded.
  waiting,

  /// The whole queue is paused, or a problem has stopped it.
  paused,
  failed,

  /// All pages are on the device, or for thumbnails all of those.
  ready,
}

/// Why a download stopped.
enum DownloadProblem {
  /// Less than 500 MB would be left.
  noSpace,

  /// The server doesn't know this device any more.
  signedOut,

  /// The server doesn't have it, or the profile can't see it.
  notFound,

  /// No answer, also after more tries.
  unreachable,
  unknown,
}

/// A comic that the profile has or wants on this device.
@immutable
class Download {
  const new({
    required this.id,
    required this.state,
    required this.problem,
    required this.work,
    required this.rendition,
    required this.pagesReady,
    required this.thumbnails,
    required this.thumbnailsReady,
    required this.bytes,
    this.cover,
  });

  final int id;
  final DownloadState state;
  final DownloadProblem? problem;
  final FullWork work;
  final FullRendition rendition;

  /// How many pages are on the device.
  final int pagesReady;

  /// They come from the server after all pages, and someone can read without
  /// them (ADR-0099). [DownloadState.failed] ones are tried again when the app
  /// starts.
  final DownloadState thumbnails;
  final int thumbnailsReady;

  /// How much it takes. `null` until it is ready.
  final int? bytes;

  /// From the device. `null` when it isn't here yet or there is none.
  final ImageProvider? cover;

  /// Whether something of it still has to come and nothing stops it.
  bool get isMoving =>
      state == DownloadState.waiting ||
      (state == DownloadState.ready && thumbnails == DownloadState.waiting);
}

/// A comic whose pages are all on this device.
abstract interface class DownloadedCopy {
  FullWork get work;

  /// With the last place and settings that this device knows.
  FullRendition get rendition;

  /// The file of a page, counted from 0. `null` when it isn't here.
  Future<Uint8List?> page(int number);

  /// The file of a thumbnail. Empty when the server can't make it.
  Future<Uint8List?> thumbnail(int number);
}

/// Comics on this device (ADR-0097). Nothing here changes a file on the server.
abstract interface class DownloadRepository {
  /// Of the current profile: the queue in its order, then the ready ones.
  Future<List<Download>> all();

  /// Something has changed, so [all] can say something new.
  Stream<void> get changes;

  /// Whether any profile has something from [server].
  Future<bool> hasAny(String server);

  /// How much space the device has left. `null` when it doesn't say.
  int? freeBytes();

  /// What the current profile can read of [work] without the server.
  Future<DownloadedCopy?> copy(String work);

  /// Keeps the place and the settings in [rendition] for the next time without
  /// the server.
  Future<void> remember(FullRendition rendition);

  /// Adds the rendition of [work] that the reader would open to the end of the
  /// queue.
  Future<void> add(String work);

  /// Adds the next [count] works in the series of [work] that the profile
  /// hasn't read.
  Future<void> addNext(FullWork work, int count);

  /// Pauses the whole queue, of every profile. What comes to it later waits
  /// too, until [resumeAll].
  Future<void> pauseAll();
  Future<void> resumeAll();
  Future<bool> isPaused();

  /// Tries one again that a problem has stopped.
  Future<void> retry(int id);
  Future<void> moveToFront(int id);

  /// Cancels it or deletes the copy on this device.
  Future<void> remove(int id);

  /// Goes on with what waits, for example after a start of the app.
  Future<void> start();

  /// Plans the next look for new chapters in the background, or cancels it.
  Future<void> planLook({required bool isOn});

  /// Who made this device, as its page on dontkillmyapp.com is called. `null`
  /// when the site has none.
  String? get maker;

  /// Opens the page of this app in the settings of the system.
  void openSystemSettings();

  DeviceNetwork network();

  /// Begins the downloads that go on now again, with the current settings.
  Future<void> restart();

  /// Stops and deletes the copies from [server], of all profiles.
  Future<void> clear(String server);
}

/// Downloads the queue in the background, where `purr` can do that (ADR-0101).
/// `run` is a function at the top level, `channelName` is the name of its
/// notifications in the settings of the system, and `taps` are the addresses in
/// the app that they open.
typedef QueueTransfer = ({
  void Function() run,
  String Function() channelName,
  Stream<Uri> Function() taps,
});

/// `main` sets it, because the texts aren't known here.
final queueTransferProvider = Provider<QueueTransfer?>((ref) => null);

/// `null` in a browser, which has no downloads.
final downloadRepositoryProvider = Provider<DownloadRepository?>(openDownloads);

/// The downloads of the current profile, in the order of
/// [DownloadRepository.all].
/// Empty in a browser.
final AsyncNotifierProvider<DownloadsController, List<Download>>
downloadsProvider = AsyncNotifierProvider.autoDispose(DownloadsController.new);

class DownloadsController extends AsyncNotifier<List<Download>> {
  Timer? _next;

  @override
  Future<List<Download>> build() async {
    final downloads = ref.watch(downloadRepositoryProvider);
    final profile = ref.watch(connectionProvider)?.profileId;
    if (downloads == null || profile == null) return const [];
    final changes = downloads.changes.listen((_) => unawaited(_refresh()));
    ref
      ..onDispose(changes.cancel)
      ..onDispose(() => _next?.cancel());
    return await _load(downloads);
  }

  Future<List<Download>> _load(DownloadRepository downloads) async {
    final all = await downloads.all();
    if (!ref.mounted) return all;
    _next?.cancel();
    // The work in the background changes the files and the database without
    // telling the app.
    if (all.any((one) => one.isMoving)) {
      _next = Timer(const Duration(seconds: 1), () => unawaited(_refresh()));
    }
    return all;
  }

  Future<void> _refresh() async {
    // Signing out can come first.
    if (ref.read(connectionProvider)?.profileId == null) return;
    final all = await _load(ref.read(downloadRepositoryProvider)!);
    if (ref.mounted) state = AsyncData(all);
  }
}

/// Goes on with the queue at the start of the app and after signing in.
final downloadingProvider = Provider<void>((ref) {
  if (ref.watch(connectionProvider)?.profileId == null) return;
  // A device that can't start them still reads online.
  ref
      .watch(downloadRepositoryProvider)
      ?.start()
      .onError(
        (error, stack) => FlutterError.reportError(
          FlutterErrorDetails(exception: error!, stack: stack),
        ),
      )
      .ignore();
});
