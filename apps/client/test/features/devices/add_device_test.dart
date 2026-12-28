// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:bayun/data/connection.dart';
import 'package:bayun/features/devices/qr_code.dart';
import 'package:design/design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeServer server;
  setUp(() => server = FakeServer());

  Future<void> press(WidgetTester tester, String button) async {
    await tester.ensureVisible(find.text(button));
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
  }

  Future<void> start(
    WidgetTester tester, {
    Palette palette = Palette.light,
    double text = 1,
    Connection? connection,
  }) async {
    await startApp(
      tester,
      server: server,
      connection: connection ?? connectedToTavi,
      palette: palette,
      text: text,
      address: '/settings',
    );
    await press(tester, 'Connect a device');
    expect(heading('Connect a device'), findsOneWidget);
  }

  testWidgets('creates a link and a QR code', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await start(tester);
    expect(find.text('Who will use it?'), findsNothing);
    await press(tester, 'Create a link');
    expect(find.text('Fill in this field'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Kitchen tablet');
    await press(tester, 'Create a link');
    const link = 'https://bayun.example.org/connect#K7QP-2M9X';
    expect(tester.widget<QrCodeView>(find.byType(QrCodeView)).data, link);
    expect(find.text(link), findsOneWidget);
    expect(jsonDecode(server.requests.last.body), {
      'device_name': 'Kitchen tablet',
      'profile_id': null,
    });

    await press(tester, 'Copy the link');
    expect(copied, link);
    expect(find.text('The link is copied'), findsOneWidget);
  });

  testWidgets('can limit the device to a profile', (tester) async {
    server.profiles = ['Tavi', 'Mira'];
    await start(tester);
    await tester.enterText(find.byType(TextField), 'Phone of Mira');
    await press(tester, 'Only Mira');
    await press(tester, 'Create a link');
    expect(jsonDecode(server.requests.last.body), {
      'device_name': 'Phone of Mira',
      'profile_id': '2',
    });
  });

  testWidgets('warns about an address of this device', (tester) async {
    final warning = find.textContaining('works only on this device');
    await start(tester);
    expect(warning, findsNothing);
    await start(
      tester,
      connection: Connection(
        server: Uri.parse('http://127.0.0.1:7296'),
        token: 'secret',
        deviceId: '7',
        profileId: '1',
        profileName: 'Tavi',
      ),
    );
    expect(warning, findsOneWidget);
  });

  testWidgets('hides a link that no longer works', (tester) async {
    server.codeExpiresAt = '2020-01-01T00:00:00.000Z';
    await start(tester);
    await tester.enterText(find.byType(TextField), 'Phone');
    await press(tester, 'Create a link');
    expect(find.byType(QrCodeView), findsNothing);
    await press(tester, 'Create another link');
    expect(find.text('Create a link'), findsOneWidget);
  });

  for (final palette in Palette.values) {
    testWidgets('is accessible in the ${palette.name} theme', (tester) async {
      server.profiles = ['Tavi', 'Mira'];
      Future<void> check() async {
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      }

      await start(tester, palette: palette, text: 2);
      await check();
      await tester.enterText(find.byType(TextField), 'Phone');
      await press(tester, 'Create a link');
      await check();
    });
  }
}
