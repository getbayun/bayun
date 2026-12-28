// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:bayun/data/server.dart';
import 'package:bayun/features/library/library_controllers.dart';
import 'package:bayun/features/library/long_list.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Shows a sliver with [items] once they are here. Until then it shows that
/// they load, or what went wrong.
class SliverLoad<T> extends StatelessWidget {
  const new({
    required this.items,
    required this.onRetry,
    required this.builder,
    super.key,
  });

  final AsyncValue<T> items;
  final VoidCallback onRetry;
  final Widget Function(T items) builder;

  @override
  Widget build(BuildContext context) => switch (items) {
    AsyncError(:final error, isLoading: false) => SliverToBoxAdapter(
      child: LoadProblem(error, onRetry: onRetry),
    ),
    // Not the old items while others load, they can belong to another profile.
    AsyncData(:final value) => builder(value),
    _ => const SliverToBoxAdapter(child: _Loading()),
  };
}

/// The list that [SliverLoad] shows, or `null` when it shows something else.
LongList<T, P>? shownList<T, P>(AsyncValue<LongList<T, P>> items) =>
    items is AsyncData<LongList<T, P>> ? items.value : null;

/// Builds [child] only when it is near the screen, so that what stands after
/// thousands of items doesn't load before anyone gets there.
class SliverWhenNear extends StatelessWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) => constraints.remainingCacheExtent > 0
        ? child
        : const SliverToBoxAdapter(),
  );
}

/// Stands after the items and asks for the following part when it is near the
/// screen.
class SliverMore<T> extends StatelessWidget {
  const new({required this.loaded, required this.onMore, super.key});

  final Loaded<T> loaded;
  final Future<void> Function() onMore;

  @override
  Widget build(BuildContext context) {
    if (loaded.error case final error?) {
      return SliverToBoxAdapter(
        child: LoadProblem(error, onRetry: () => unawaited(onMore())),
      );
    }
    return SliverLayoutBuilder(
      builder: (context, constraints) => SliverToBoxAdapter(
        // Nothing is left of the space when it is far below the screen.
        child: loaded.next == null || constraints.remainingCacheExtent <= 0
            ? null
            : _More(onMore, key: Key(loaded.next!)),
      ),
    );
  }
}

class _More extends StatefulWidget {
  const new(this.onMore, {super.key});

  final Future<void> Function() onMore;

  @override
  State<_More> createState() => _MoreState();
}

class _MoreState extends State<_More> {
  @override
  void initState() {
    super.initState();
    // A provider can't change while widgets are being built.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(widget.onMore()),
    );
  }

  @override
  Widget build(BuildContext context) => const _Loading();
}

class _Loading extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Center(
      child: LoadingIndicator(
        semanticsLabel: AppLocalizations.of(context).loading,
      ),
    ),
  );
}

/// What went wrong, with a button to try again.
class LoadProblem extends StatelessWidget {
  const new(this.error, {required this.onRetry, super.key});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final problem = ServerProblem.of(error);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          ServerProblemText(problem),
          if (problem != ServerProblem.notFound)
            FilledButton(
              onPressed: onRetry,
              child: Text(AppLocalizations.of(context).retry),
            ),
        ],
      ),
    );
  }
}
