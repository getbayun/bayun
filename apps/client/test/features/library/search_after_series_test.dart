// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/features/library/library_screen.dart';
import 'package:bayun/routes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  Future<GoRouter> start(WidgetTester tester) async {
    await startApp(
      tester,
      connection: connectedToTavi,
      server: FakeServer(),
      size: const Size(400, 1000),
    );
    return GoRouter.of(tester.element(find.byType(LibraryScreen)));
  }

  String textIn(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets('the search works after a quick change of the place', (
    tester,
  ) async {
    final router = await start(tester);
    router.go(Routes.series('1'));
    await tester.pumpAndSettle();
    // Both before the next frame. The router then keeps the closed series as
    // the address of the library.
    router.pop();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryScreen).hitTestable(), findsOne);
    expect(router.state.uri.path, Routes.series('1'));

    await tester.enterText(find.byType(TextField), 'sen');
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(textIn(tester), 'sen');
    expect(router.state.uri.toString(), Routes.search('sen'));
  });

  for (final address in ['/settings', '/series/1', '/read/12']) {
    testWidgets('typing right before $address does not lead back', (
      tester,
    ) async {
      final router = await start(tester);
      await tester.enterText(find.byType(TextField), 'sen');
      router.go(address);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(router.state.uri.toString(), address);
    });
  }
}
