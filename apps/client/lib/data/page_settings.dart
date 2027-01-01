// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/api_client.dart';
import 'package:bayun/data/progress.dart';
import 'package:bayun/data/server.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

/// What can have its own settings of comics. A comic without a series has them
/// in place of its series (ADR-0044).
enum SettingsPlace { library, series, work }

typedef SettingsOwner = ({SettingsPlace place, String id});

const noPageSettings = PageSettings(mode: null, firstPageAlone: null);

final pageSettingsRepositoryProvider = Provider<PageSettingsRepository>(
  (ref) => PageSettingsRepository(
    ref.watch(apiProvider),
    ref.watch(progressRepositoryProvider),
  ),
);

/// How the profile reads its comics, saved on the server.
class PageSettingsRepository {
  const new(this._api, this._waiting);

  final BayunApi _api;

  /// Has the changes that couldn't be saved yet.
  final ProgressRepository _waiting;

  /// A request that got lost must not hold the next change.
  static const _patience = Duration(seconds: 15);

  Future<PageSettings> read(SettingsOwner owner) async {
    final reading = _api.reading;
    final id = owner.id;
    final chosen = await switch (owner.place) {
      SettingsPlace.library => reading.librarySettings(id: id),
      SettingsPlace.series => reading.seriesSettings(id: id),
      SettingsPlace.work => reading.workSettings(id: id),
    };
    return PageSettings(
      mode: chosen.mode,
      firstPageAlone: chosen.firstPageAlone,
    );
  }

  /// Replaces both settings. `null` removes the choice.
  Future<void> save(SettingsOwner owner, PageSettings settings) async {
    await savePageSettings(_api, owner, settings).timeout(_patience);
    // An older change must not come after this one.
    await _waiting.forgetSettings(owner);
  }

  /// Like [save], but without the server the change waits on the device
  /// (ADR-0098). Says whether the server has it.
  Future<bool> saveOrKeep(SettingsOwner owner, PageSettings settings) async {
    // First, because the system can end the app before the server answers.
    _waiting.keepSettings(owner, settings);
    try {
      await save(owner, settings);
      return true;
    } catch (error) {
      if (ServerProblem.of(error) == ServerProblem.unreachable) return false;
      await _waiting.forgetSettings(owner);
      rethrow;
    }
  }

  /// What applies to a rendition, and where it comes from.
  Future<AppliedSettings?> applied(String rendition) async =>
      (await _api.catalogue.rendition(id: rendition)).pageSettings;

  Future<List<Library>> libraries() async {
    final all = <Library>[];
    String? cursor;
    do {
      final page = await _api.catalogue.libraries(cursor: cursor);
      all.addAll(page.items);
      cursor = page.nextCursor;
    } while (cursor != null);
    return all;
  }
}

Future<void> savePageSettings(
  BayunApi api,
  SettingsOwner owner,
  PageSettings settings,
) {
  final reading = api.reading;
  final id = owner.id;
  return switch (owner.place) {
    SettingsPlace.library => reading.saveLibrarySettings(
      id: id,
      body: settings,
    ),
    SettingsPlace.series => reading.saveSeriesSettings(id: id, body: settings),
    SettingsPlace.work => reading.saveWorkSettings(id: id, body: settings),
  };
}

/// The libraries that the profile can read.
final FutureProvider<List<Library>> librariesProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(pageSettingsRepositoryProvider).libraries(),
      retry: (_, _) => null,
    );

/// What someone chose in one place.
@immutable
class OwnSettings {
  const new(this.chosen, {this.problem});

  final PageSettings chosen;

  /// Why the last change isn't saved.
  final ServerProblem? problem;
}

final AsyncNotifierProviderFamily<
  OwnSettingsController,
  OwnSettings,
  SettingsOwner
>
ownSettingsProvider = AsyncNotifierProvider.autoDispose.family(
  OwnSettingsController.new,
  retry: (_, _) => null,
);

class OwnSettingsController extends AsyncNotifier<OwnSettings> {
  new(this._owner);

  final SettingsOwner _owner;
  late PageSettings _saved;
  final _queue = SaveQueue();

  @override
  Future<OwnSettings> build() async {
    _saved = await ref.watch(pageSettingsRepositoryProvider).read(_owner);
    return OwnSettings(_saved);
  }

  /// Saves another mode and keeps the other setting. `null` removes the choice.
  Future<void> chooseMode(ReadingMode? mode) async {
    final next = PageSettings(
      mode: mode,
      firstPageAlone: state.requireValue.chosen.firstPageAlone,
    );
    state = AsyncData(OwnSettings(next));
    final link = ref.keepAlive();
    final repository = ref.read(pageSettingsRepositoryProvider);
    final (:isLast, :problem) = await _queue.add(() async {
      await repository.save(_owner, next);
      _saved = next;
    });
    if (isLast && ref.mounted) {
      state = AsyncData(OwnSettings(_saved, problem: problem));
    }
    link.close();
  }
}

/// Saves one after another, so that the last choice wins. The arrows of a
/// keyboard choose every value on their way.
class SaveQueue {
  Future<void> _last = Future.value();
  int _count = 0;

  /// Says whether nothing newer waits, and what went wrong.
  Future<({bool isLast, ServerProblem? problem})> add(
    Future<void> Function() save,
  ) async {
    final number = ++_count;
    final before = _last;
    ServerProblem? problem;
    final mine = _last = () async {
      await before;
      try {
        await save();
        // A broken answer comes as an error, see [ServerProblem.of].
        // ignore: avoid_catches_without_on_clauses
      } catch (error) {
        problem = ServerProblem.of(error);
      }
    }();
    await mine;
    return (isLast: number == _count, problem: problem);
  }
}
