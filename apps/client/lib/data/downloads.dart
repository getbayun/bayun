// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/downloads_device.dart'
    if (dart.library.js_interop) 'package:bayun/data/downloads_web.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum DownloadState {
  /// In the queue. The first ones are being downloaded.
  waiting,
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
}

/// Comics on this device (ADR-0097). Nothing here changes a file on the server.
abstract interface class DownloadRepository {
  /// Of the current profile: the queue in its order, then the ready ones.
  Future<List<Download>> all();

  /// Something has changed, so [all] can say something new.
  Stream<void> get changes;

  /// Adds the rendition of [work] that the reader would open to the end of the
  /// queue.
  Future<void> add(String work);

  /// Stops everything that waits.
  Future<void> pauseAll();
  Future<void> resumeAll();

  /// Also tries a failed one again.
  Future<void> resume(int id);
  Future<void> pause(int id);
  Future<void> moveToFront(int id);

  /// Cancels it or deletes the copy on this device.
  Future<void> remove(int id);

  /// Goes on with what waits, for example after a start of the app.
  Future<void> start();

  /// Stops and deletes the copies from [server], of all profiles.
  Future<void> clear(String server);
}

/// `null` in a browser, which has no downloads.
final downloadRepositoryProvider = Provider<DownloadRepository?>(openDownloads);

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
