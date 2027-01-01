// SPDX-License-Identifier: MPL-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:bayun/data/updates.dart';
import 'package:design/design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_server.dart';
import '../../fakes/fake_updates.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeServer server;
  late FakeUpdates updates;

  setUp(() {
    server = FakeServer();
    updates = FakeUpdates();
  });

  /// Starts on the screen with updates, after a check that found [release].
  Future<void> start(
    WidgetTester tester, {
    Map<String, Object?>? release,
    String address = '/settings/updates',
    String language = 'en',
    Palette palette = Palette.light,
    double text = 1,
    Size size = const Size(360, 640),
    bool isDev = false,
  }) async {
    if (release != null) {
      updates.store.last = (DateTime.now(), jsonEncode(release));
    }
    await startApp(
      tester,
      connection: connectedToTavi,
      server: server,
      updates: updates,
      address: address,
      language: language,
      palette: palette,
      text: text,
      size: size,
      isDev: isDev,
    );
  }

  testWidgets('says that there is nothing new', (tester) async {
    server.latestRelease = newRelease(versionCode: 2001);
    await start(tester);
    expect(find.text('You have version 0.1.0'), findsOneWidget);
    expect(find.text('This is the latest version'), findsNothing);
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(find.text('This is the latest version'), findsOneWidget);
  });

  testWidgets('finds, downloads and installs a new version', (tester) async {
    server.latestRelease = newRelease();
    await start(tester);
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(find.text('New version 0.2.0'), findsOneWidget);
    expect(find.text('A reader for comics'), findsOneWidget);

    final install = find.text('Download and install (20 MB)');
    await tester.ensureVisible(install);
    await tester.tap(install);
    await tester.pump();
    updates.onProgress(0.426);
    await tester.pump();
    expect(find.text('Downloading, 42%'), findsOneWidget);
    // The package reports a pause or a retry with a number below zero.
    updates.onProgress(-4);
    await tester.pump();
    expect(find.text('Downloading, 0%'), findsOneWidget);

    updates.downloaded.complete();
    await tester.pumpAndSettle();
    expect(updates.downloads, [
      Uri.parse('https://github.com/v0.2.0/bayun.apk'),
    ]);
    expect(updates.installer.installs, [('/update.apk', 19624581, 'ab12')]);
  });

  testWidgets('Bayun Dev finds only early versions', (tester) async {
    server.latestRelease = newRelease();
    await start(tester, isDev: true, language: 'pl');
    expect(find.text('Bayun Dev'), findsNothing);
    await tester.tap(find.text('Sprawdź aktualizacje'));
    await tester.pumpAndSettle();
    expect(find.text('Nowa wersja 0.2.1-dev.7'), findsOneWidget);
    // A screen reader in Polish still reads it in English.
    final change = tester.getSemantics(find.text('An early change'));
    expect(change.attributedLabel.attributes, [
      isA<LocaleStringAttribute>().having(
        (attribute) => attribute.locale,
        'locale',
        const Locale('en'),
      ),
    ]);
    expect(
      server.requests.map((request) => '${request.url}'),
      isNot(contains('https://getbayun.com/app/index.json')),
    );
  });

  testWidgets('leads to the page of Bayun Dev', (tester) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final opened = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(channel, (call) async {
        opened.add((call.arguments as Map<Object?, Object?>)['url']);
        return true;
      });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await start(tester);
    final link = find.widgetWithText(ListTile, 'Bayun Dev');
    await tester.ensureVisible(link);
    expect(
      tester.getSemantics(link),
      isSemantics(isLink: true, hasTapAction: true),
    );
    await tester.tap(link);
    expect(opened, ['https://github.com/getbayun/bayun-dev']);
  });

  testWidgets('starts one download for two presses', (tester) async {
    await start(tester, release: newRelease());
    final install = find.byType(FilledButton);
    await tester.ensureVisible(install);
    await tester.tap(install);
    await tester.pump();
    await tester.tap(install);
    await tester.pump();
    expect(updates.downloads, hasLength(1));
    updates.downloaded.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('has a way out when Android does not answer', (tester) async {
    updates.downloaded.complete();
    updates.installer.answer = Completer();
    await start(tester, release: newRelease());
    final install = find.byType(FilledButton);
    await tester.ensureVisible(install);
    await tester.tap(install);
    // The busy button never stops moving.
    await tester.pump();
    await tester.pump();
    expect(find.text('Android is installing the new version'), findsOneWidget);

    final cancel = find.text('Cancel');
    await tester.ensureVisible(cancel);
    await tester.pump();
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.textContaining("isn't installed"), findsOneWidget);

    updates.installer.answer = null;
    await tester.ensureVisible(install);
    await tester.tap(install);
    await tester.pumpAndSettle();
    expect(updates.installer.installs, hasLength(2));
  });

  testWidgets('asks for a newer server first', (tester) async {
    await start(tester, release: newRelease(oldestServer: '0.2.0'));
    expect(find.textContaining('Update the server first'), findsOneWidget);
    expect(find.textContaining('Download and install'), findsNothing);

    server
      ..version = '0.2.0'
      ..latestRelease = newRelease(oldestServer: '0.2.0');
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Download and install'), findsOneWidget);
  });

  testWidgets('lets the person decide when the server is silent', (
    tester,
  ) async {
    server.isOnline = false;
    await start(tester, release: newRelease());
    expect(find.textContaining("The server doesn't answer"), findsOneWidget);
    expect(find.textContaining('Download and install'), findsOneWidget);
  });

  testWidgets('explains every problem', (tester) async {
    updates.downloaded.complete();
    await start(tester, release: newRelease());
    for (final (problem, text) in [
      (InstallProblem.cancelled, "isn't installed"),
      (InstallProblem.blocked, 'without a time limit'),
      (InstallProblem.otherKey, 'another source'),
      (InstallProblem.noSpace, 'enough space'),
      (InstallProblem.damaged, 'damaged'),
      (InstallProblem.unknown, "couldn't install"),
    ]) {
      updates.installer.problem = problem;
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(find.textContaining(text), findsOneWidget, reason: problem.name);
      expect(
        find.text('Android: 3: ABORTED'),
        problem == InstallProblem.blocked || problem == InstallProblem.unknown
            ? findsOneWidget
            : findsNothing,
      );
    }
  });

  testWidgets('says when there is no network', (tester) async {
    await start(tester);
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(find.textContaining('internet connection'), findsOneWidget);
  });

  testWidgets('remembers that the daily check is off', (tester) async {
    await start(tester);
    await tester.tap(find.text('Check once a day'));
    await tester.pumpAndSettle();
    expect(updates.store.daily, isFalse);
  });

  testWidgets('the settings show the mark of a new version', (tester) async {
    await start(tester, release: newRelease(), address: '/settings');
    final button = find.widgetWithText(OutlinedButton, 'New version 0.2.0');
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(heading('Updates'), findsOneWidget);
  });

  for (final size in const [Size(360, 640), Size(640, 360)]) {
    testWidgets('the navigation marks a new version at $size', (tester) async {
      await start(tester, address: '/', size: size);
      final dots = find.byWidgetPredicate(
        (widget) => widget is Badge && widget.isLabelVisible,
      );
      expect(dots, findsNothing);

      await start(tester, release: newRelease(), address: '/', size: size);
      expect(dots, findsOneWidget);
      final settings = tester.getSemantics(find.text('Settings').last);
      expect(settings.label, startsWith('Settings'));
      expect(settings.hint, 'New version 0.2.0');
    });
  }

  testWidgets('there is nothing about updates in a browser', (tester) async {
    await startApp(tester, connection: connectedToTavi, address: '/settings');
    expect(find.text('Updates'), findsNothing);
  });

  for (final palette in Palette.values) {
    testWidgets('is accessible in the ${palette.name} theme', (tester) async {
      await start(tester, release: newRelease(), palette: palette);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    });
  }

  testWidgets('fits a phone at 200% text size', (tester) async {
    await start(tester, release: newRelease(), text: 2, language: 'pl');
    expect(tester.takeException(), isNull);
    expect(find.text('Czytnik komiksów'), findsOneWidget);
  });
}
