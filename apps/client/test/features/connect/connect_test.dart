// SPDX-License-Identifier: MPL-2.0

import 'package:api_client/models.dart';
import 'package:bayun/data/waiting_store.dart';
import 'package:design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeServer server;
  setUp(() => server = FakeServer());

  Future<void> press(WidgetTester tester, Finder button) async {
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> findServer(WidgetTester tester, String address) async {
    await tester.enterText(find.byType(TextField), address);
    await press(tester, find.text('Next'));
  }

  Finder field(String label) =>
      find.ancestor(of: find.text(label), matching: find.byType(TextField));

  Future<void> signIn(
    WidgetTester tester, {
    String password = 'correct horse',
  }) async {
    await tester.enterText(field('Login'), 'tavi');
    await tester.enterText(field('Password'), password);
    await press(tester, find.widgetWithText(FilledButton, 'Sign in'));
  }

  testWidgets('connects, and does not ask about the only profile', (
    tester,
  ) async {
    await startApp(tester, server: server, address: '/settings');
    expect(heading('Connect to a server'), findsOneWidget);

    await findServer(tester, 'bayun.example.org');
    expect(heading('Sign in'), findsOneWidget);
    expect(find.text('https://bayun.example.org'), findsOneWidget);
    expect(find.textContaining("isn't encrypted"), findsNothing);
    expect(find.text('Bayun on Android'), findsOneWidget);

    await signIn(tester);
    // The person gets to the address from the beginning.
    expect(heading('Settings'), findsOneWidget);
    expect(find.text('Profile: Tavi'), findsOneWidget);
  });

  testWidgets('explains what went wrong', (tester) async {
    await startApp(tester, server: server);
    await press(tester, find.text('Next'));
    expect(find.text('Fill in this field'), findsOneWidget);
    await findServer(tester, 'other.example.org');
    expect(find.textContaining("doesn't answer"), findsOneWidget);
    await findServer(tester, 'bayun.example.org');
    await signIn(tester, password: 'wrong');
    expect(find.text('Wrong login or password'), findsOneWidget);
    await signIn(tester);
    expect(heading('Library'), findsOneWidget);
  });

  testWidgets('warns about a connection without encryption', (tester) async {
    server.address = Uri.parse('http://192.168.1.10:7296');
    await startApp(tester, server: server);
    await findServer(tester, '192.168.1.10:7296');
    expect(find.textContaining("isn't encrypted"), findsOneWidget);
    expect(tester.widget<TextField>(field('Server address')).readOnly, isTrue);

    await press(tester, find.text('Change server'));
    expect(find.text('192.168.1.10:7296'), findsOneWidget);
  });

  testWidgets('does not warn about a server on the same device', (
    tester,
  ) async {
    server.address = Uri.parse('http://127.0.0.1:7296');
    await startApp(tester, server: server);
    await findServer(tester, '127.0.0.1:7296');
    expect(heading('Sign in'), findsOneWidget);
    expect(find.textContaining("isn't encrypted"), findsNothing);
  });

  testWidgets('shows the password only when asked', (tester) async {
    await startApp(tester, server: server);
    await findServer(tester, 'bayun.example.org');
    TextField password() => tester.widget(field('Password'));
    expect(password().obscureText, isTrue);
    await press(tester, find.byTooltip('Show password'));
    expect(password().obscureText, isFalse);
  });

  testWidgets('Enter in the password signs in', (tester) async {
    await startApp(tester, server: server);
    await findServer(tester, 'bayun.example.org');
    await tester.enterText(field('Login'), 'tavi');
    await tester.enterText(field('Password'), 'correct horse');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(heading('Library'), findsOneWidget);
  });

  testWidgets('the web app knows its server', (tester) async {
    await startApp(tester, server: server, ownServer: server.address);
    expect(heading('Sign in'), findsOneWidget);
    expect(find.text('Change server'), findsNothing);
    await signIn(tester);
    expect(heading('Library'), findsOneWidget);
  });

  testWidgets('asks who reads, also later', (tester) async {
    server.profiles = ['Tavi', 'Mira'];
    await startApp(tester, server: server);
    await findServer(tester, 'bayun.example.org');
    await signIn(tester);
    expect(heading("Who's reading?"), findsOneWidget);
    await press(tester, find.text('Mira'));
    expect(heading('Library'), findsOneWidget);

    await press(tester, find.text('Settings').last);
    expect(find.text('Profile: Mira'), findsOneWidget);
    await press(tester, find.text('Change profile'));
    await press(tester, find.text('Tavi'));
    expect(find.text('Profile: Tavi'), findsOneWidget);
  });

  testWidgets('a device with one profile does not choose', (tester) async {
    server
      ..profiles = ['Tavi', 'Mira']
      ..onlyProfile = '2';
    await startApp(tester, server: server, address: '/settings');
    await findServer(tester, 'bayun.example.org');
    await signIn(tester);
    expect(heading('Settings'), findsOneWidget);
    expect(find.text('Change profile'), findsNothing);
  });

  testWidgets('profiles can be asked for again', (tester) async {
    await startApp(
      tester,
      server: server..isOnline = false,
      connection: connectedToTavi.withProfile(id: null, name: null),
    );
    expect(find.textContaining("doesn't answer"), findsOneWidget);
    server.isOnline = true;
    await press(tester, find.text('Try again'));
    expect(heading('Library'), findsOneWidget);
  });

  testWidgets('signs out, also without the server', (tester) async {
    Future<void> settings() => startApp(
      tester,
      server: server,
      connection: connectedToTavi,
      address: '/settings',
    );
    await settings();
    await press(tester, find.text('Sign out'));
    expect(heading('Connect to a server'), findsOneWidget);
    expect(server.requests.last.method, 'DELETE');

    server.isOnline = false;
    await settings();
    await press(tester, find.text('Sign out'));
    await press(tester, find.text('Sign out anyway'));
    expect(heading('Connect to a server'), findsOneWidget);
  });

  group('with reading that waits', () {
    const loses = 'only on this device';
    late MemoryWaitingStore waiting;
    setUp(() async {
      waiting = MemoryWaitingStore();
      server.isOnline = false;
      final report = Report(
        position: const Position(type: PositionKind.page, index: 3),
        readAt: DateTime.utc(2026, 12, 20),
      );
      await waiting.add(
        (server: '${server.address}', profile: '1'),
        WaitingKind.place,
        '12',
        report.toJson(),
      );
    });

    Future<void> settings(WidgetTester tester) => startApp(
      tester,
      server: server,
      connection: connectedToTavi,
      address: '/settings',
      waiting: waiting,
    );

    testWidgets('it asks before signing out', (tester) async {
      await settings(tester);
      await press(tester, find.text('Sign out'));
      expect(find.textContaining("doesn't answer"), findsOneWidget);
      expect(find.textContaining(loses), findsOneWidget);
      expect(await waiting.hasAny('${server.address}'), isTrue);

      await press(tester, find.text('Sign out anyway'));
      expect(heading('Connect to a server'), findsOneWidget);
      expect(await waiting.hasAny('${server.address}'), isFalse);
    });

    testWidgets('it asks also about another profile', (tester) async {
      server.isOnline = true;
      await waiting.add(
        (server: '${server.address}', profile: '2'),
        WaitingKind.place,
        '12',
        const {},
      );
      await settings(tester);
      await press(tester, find.text('Sign out'));
      expect(find.textContaining(loses), findsOneWidget);
      expect(find.textContaining("doesn't answer"), findsNothing);
      await press(tester, find.text('Sign out anyway'));
      expect(heading('Connect to a server'), findsOneWidget);
      expect(server.requests.last.method, 'DELETE');
    });

    testWidgets('it sends when the app starts and when someone comes back', (
      tester,
    ) async {
      await settings(tester);
      expect(server.library.places, isEmpty);
      server.isOnline = true;
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(server.library.places, hasLength(1));
    });
  });

  for (final palette in Palette.values) {
    testWidgets('is accessible in the ${palette.name} theme', (tester) async {
      server
        ..address = Uri.parse('http://bayun.local')
        ..profiles = ['Tavi', 'Mira'];
      Future<void> check() async {
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      }

      await startApp(tester, server: server, palette: palette);
      await findServer(tester, 'other.example.org');
      await check();
      await findServer(tester, 'bayun.local');
      await check();
      await signIn(tester, password: 'wrong');
      await check();
      await signIn(tester);
      await check();
    });
  }

  for (final (side, size) in [
    ('upright', const Size(360, 640)),
    ('on its side', const Size(640, 360)),
  ]) {
    testWidgets('fits a phone $side at 200% text size', (tester) async {
      server.address = Uri.parse('http://bayun.local');
      await startApp(tester, server: server, text: 2, size: size);
      await findServer(tester, 'bayun.local');
      await press(tester, find.widgetWithText(FilledButton, 'Sign in'));
      expect(find.text('Fill in this field'), findsNWidgets(2));
      await signIn(tester, password: 'wrong');
      expect(tester.takeException(), isNull);
    });
  }
}
