// SPDX-License-Identifier: MPL-2.0

import 'dart:async';

import 'package:api_client/models.dart' hide Reading;
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/full_screen.dart';
import 'package:bayun/data/page_settings.dart';
import 'package:bayun/data/screen_settings.dart';
import 'package:bayun/features/reader/reader_controller.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:bayun/shared/own_mode_buttons.dart';
import 'package:bayun/shared/server_problem_text.dart';
import 'package:design/design.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Opens the settings of the reader over the comic: at the side of a wide
/// screen, otherwise at the bottom. The page behind stays bright, because it
/// shows every change at once.
Future<void> showReaderSettings(BuildContext context, String work) {
  final Size(:width, :height) = MediaQuery.sizeOf(context);
  final settings = _ReaderSettings(work);
  if (width <= height) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      barrierColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: settings,
      ),
    );
  }
  // Neither Material package for Flutter that we use has a side sheet. The
  // sizes are from https://m3.material.io/components/side-sheets/specs.
  final theme = Theme.of(context);
  return showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 250),
    transitionBuilder: (context, animation, _, child) => SlideTransition(
      position: animation.drive(
        Tween(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
      ),
      textDirection: Directionality.of(context),
      child: child,
    ),
    pageBuilder: (context, _, _) => Theme(
      data: theme,
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: 400,
            minHeight: double.infinity,
          ),
          child: Material(
            color: theme.colorScheme.surfaceContainerLow,
            clipBehavior: Clip.antiAlias,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadiusDirectional.horizontal(
                start: Radius.circular(28),
              ),
            ),
            child: SafeArea(left: false, child: settings),
          ),
        ),
      ),
    ),
  );
}

class _ReaderSettings extends ConsumerWidget {
  const new(this.work);

  final String work;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final reading = ref.watch(readerProvider(work)).value;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(20, 12, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  headingLevel: 1,
                  child: Text(
                    l10n.readerSettings,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
              ),
              const CloseButton(),
            ],
          ),
        ),
        if (reading != null)
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ComicSettings(reading),
                  const SizedBox(height: 32),
                  _DeviceSettings(isStrip: reading.isStrip),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// What stays with the series, on every device.
class _ComicSettings extends ConsumerWidget {
  const new(this.reading);

  final Reading reading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings = reading.settings!;
    final controller = ref.read(readerProvider(reading.work.id).notifier);
    final profile = ref.watch(
      connectionProvider.select((connection) => connection?.profileName),
    );
    final PageSettings(:mode, :firstPageAlone) = reading.ownSettings;
    final isOwn = mode != null || firstPageAlone != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(
          settings.seriesId == null ? l10n.thisComic : l10n.thisSeries,
          detail: profile == null
              ? l10n.onAllDevices
              : l10n.inProfileOnAllDevices(profile),
        ),
        _Choice(
          label: l10n.readingMode,
          values: readingModes(l10n),
          selected: settings.mode,
          onChanged: (mode) => controller.chooseSettings(mode: mode),
        ),
        if (!reading.isStrip)
          _Choice(
            label: l10n.firstPageAlone,
            values: {true: l10n.yes, false: l10n.no},
            selected: settings.firstPageAlone,
            onChanged: (isAlone) =>
                controller.chooseSettings(firstPageAlone: isAlone),
          ),
        const SizedBox(height: 12),
        Text(_source(l10n, ref, isOwn: isOwn)),
        if (reading.settingsProblem case final problem?)
          ServerProblemText(problem),
        if (isOwn) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: () => unawaited(controller.setForLibrary()),
                child: Text(l10n.setForLibrary),
              ),
              OutlinedButton(
                onPressed: () => unawaited(controller.useLibrarySettings()),
                child: Text(l10n.useLibrarySettings),
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// Where the current settings come from. Each has its own source, so this is
  /// the one closest to the series.
  String _source(AppLocalizations l10n, WidgetRef ref, {required bool isOwn}) {
    final settings = reading.settings!;
    if (isOwn) {
      return settings.seriesId == null ? l10n.fromComic : l10n.fromSeries;
    }
    final sources = {settings.modeSource, settings.firstPageAloneSource};
    if (sources.contains(SettingSource.library2)) {
      final library = ref
          .watch(librariesProvider)
          .value
          ?.where((library) => library.id == settings.libraryId)
          .firstOrNull;
      return library == null
          ? l10n.fromLibrary
          : l10n.fromNamedLibrary(library.name);
    }
    return sources.contains(SettingSource.file)
        ? l10n.fromFile
        : l10n.fromDefault;
  }
}

/// What stays on this device.
class _DeviceSettings extends ConsumerWidget {
  const new({required this.isStrip});

  final bool isStrip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now =
        ref.watch(screenSettingsProvider).value ?? const ScreenSettings();
    void change(ScreenSettings settings) =>
        unawaited(ref.read(screenSettingsProvider.notifier).change(settings));
    final yesNo = {true: l10n.yes, false: l10n.no};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(l10n.thisDevice, detail: l10n.onlyThisDevice),
        if (!isStrip)
          _Choice(
            label: l10n.twoPages,
            values: {true: l10n.automatic, false: l10n.never},
            selected: now.hasPairs,
            onChanged: (value) => change(now.copyWith(hasPairs: value)),
          ),
        _Choice(
          label: l10n.pageBackground,
          values: {
            PageBackground.dark: l10n.dark,
            PageBackground.light: l10n.light,
            PageBackground.automatic: l10n.fromEdges,
          },
          selected: now.background,
          onChanged: (value) => change(now.copyWith(background: value)),
        ),
        _Choice(
          label: l10n.pageAnimation,
          values: yesNo,
          selected: now.isAnimated,
          onChanged: (value) => change(now.copyWith(isAnimated: value)),
        ),
        // A strip is always at least as wide as the screen.
        if (isStrip)
          _Choice(
            label: l10n.sliderSide,
            values: {true: l10n.leftSide, false: l10n.rightSide},
            selected: now.isSliderLeft,
            onChanged: (value) => change(now.copyWith(isSliderLeft: value)),
          )
        else
          _Choice(
            label: l10n.zoomOut,
            values: yesNo,
            selected: now.canZoomOut,
            onChanged: (value) => change(now.copyWith(canZoomOut: value)),
          ),
        if (ref.watch(fullScreenProvider) != null)
          _Choice(
            label: l10n.alwaysFullScreen,
            values: yesNo,
            selected: now.isFullScreen,
            onChanged: (value) => change(now.copyWith(isFullScreen: value)),
          ),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const new(this.text, {required this.detail});

  final String text;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          headingLevel: 2,
          child: Text(text, style: textTheme.titleMedium),
        ),
        Text(
          detail,
          style: textTheme.bodyMedium!.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// A setting with its name above the buttons.
class _Choice<T extends Object> extends StatelessWidget {
  const new({
    required this.label,
    required this.values,
    required this.selected,
    required this.onChanged,
  });

  final String label;
  final Map<T, String> values;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The buttons say it to a screen reader.
        ExcludeSemantics(
          child: Text(label, style: Theme.of(context).textTheme.titleSmall),
        ),
        ConnectedButtons(
          label: label,
          values: values,
          selected: selected,
          onChanged: onChanged,
        ),
      ],
    ),
  );
}
