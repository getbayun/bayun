// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/pairing.dart';
import 'package:design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeServer server;
  setUp(() => server = FakeServer());

  String appAddress(String code) =>
      '${PairingLink(server: server.address, code: code).appAddress}';

  Future<void> press(WidgetTester tester, String button) async {
    await tester.ensureVisible(find.text(button));
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
  }

  testWidgets('connects only after a tap', (tester) async {
    await startApp(tester, server: server, address: appAddress('K7QP-2M9X'));
    expect(heading('Connect with a link'), findsOneWidget);
    expect(find.text('https://bayun.example.org'), findsOneWidget);
    expect(server.requests, isEmpty);

    await press(tester, 'Connect this device');
    expect(heading('Library'), findsOneWidget);
  });

  testWidgets('opens a link while the app runs', (tester) async {
    await startApp(tester, server: server);
    await tester.binding.handlePushRoute(appAddress('K7QP-2M9X'));
    await tester.pumpAndSettle();
    expect(heading('Connect with a link'), findsOneWidget);

    await press(tester, 'Cancel');
    expect(heading('Connect to a server'), findsOneWidget);
    expect(server.requests, isEmpty);
  });

  testWidgets('takes a link in the field for the address', (tester) async {
    await startApp(tester, server: server);
    await tester.enterText(
      find.byType(TextField),
      'https://bayun.example.org/connect#K7QP-2M9X',
    );
    await press(tester, 'Next');
    await press(tester, 'Connect this device');
    expect(heading('Library'), findsOneWidget);
  });

  testWidgets('says when the code is too old', (tester) async {
    await startApp(tester, server: server, address: appAddress('AAAA-AAAA'));
    await press(tester, 'Connect this device');
    expect(find.textContaining('no longer works'), findsOneWidget);

    // A new link takes the place of the old one on the same screen.
    await tester.binding.handlePushRoute(appAddress('K7QP-2M9X'));
    await tester.pumpAndSettle();
    expect(find.textContaining('no longer works'), findsNothing);
    await press(tester, 'Connect this device');
    expect(heading('Library'), findsOneWidget);
  });

  testWidgets('does not replace a connection', (tester) async {
    await startApp(
      tester,
      server: server,
      connection: connectedToTavi,
      address: appAddress('K7QP-2M9X'),
    );
    expect(find.textContaining('already connected'), findsOneWidget);
    expect(find.text('Connect this device'), findsNothing);
    await press(tester, 'Go to the library');
    expect(heading('Library'), findsOneWidget);
  });

  testWidgets('a browser offers the app on a phone', (tester) async {
    await startApp(
      tester,
      server: server,
      ownServer: server.address,
      address: '/connect#K7QP-2M9X',
    );
    expect(find.text('Open in the Bayun app'), findsOneWidget);
    await press(tester, 'Connect this browser');
    expect(heading('Library'), findsOneWidget);
  });

  testWidgets('a browser on a computer has no app to offer', (tester) async {
    await startApp(
      tester,
      server: server,
      ownServer: server.address,
      address: '/connect#K7QP-2M9X',
    );
    expect(find.text('Open in the Bayun app'), findsNothing);
    expect(find.text('Connect this browser'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final palette in Palette.values) {
    testWidgets('is accessible in the ${palette.name} theme', (tester) async {
      server.address = Uri.parse('http://bayun.local');
      await startApp(
        tester,
        server: server,
        palette: palette,
        text: 2,
        address: appAddress('AAAA-AAAA'),
      );
      await press(tester, 'Connect this device');
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    });
  }
}
