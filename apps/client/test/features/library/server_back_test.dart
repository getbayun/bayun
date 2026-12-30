// SPDX-License-Identifier: MPL-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeServer server;
  setUp(() {
    server = FakeServer()..isOnline = false;
    server.library.put(Uri.parse('/api/v1/renditions/12/progress'), {
      'position': {'type': 'page', 'index': 5},
    });
  });

  Future<void> start(WidgetTester tester, {String address = '/'}) => startApp(
    tester,
    connection: connectedToTavi,
    server: server,
    address: address,
    size: const Size(400, 1000),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('the button brings back the whole library', (tester) async {
    await start(tester);
    expect(find.text('Try again'), findsOne);
    server.isOnline = true;
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('Series'), findsOne);
    expect(find.text('Continue reading'), findsOne);
  });

  testWidgets('the library comes back on its own', (tester) async {
    await start(tester);
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    expect(find.text('Try again'), findsOne);
    server.isOnline = true;
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(find.text('Series'), findsOne);
    expect(find.text('Continue reading'), findsOne);
    // It doesn't ask any more.
    final before = server.requests.length;
    await tester.pump(const Duration(seconds: 20));
    expect(server.requests.length, before);
  });

  testWidgets('what to read next comes also when only it was missing', (
    tester,
  ) async {
    server
      ..isOnline = true
      ..unreachable.add('/api/v1/continue-reading');
    await start(tester);
    expect(find.text('Series'), findsOne);
    expect(find.text('Continue reading'), findsNothing);
    server.unreachable.clear();
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(find.text('Continue reading'), findsOne);
  });

  testWidgets('a series comes back on its own', (tester) async {
    await start(tester, address: '/series/1');
    server.isOnline = true;
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(heading('Senvar'), findsOne);
    expect(find.text('Try again'), findsNothing);
  });
}
