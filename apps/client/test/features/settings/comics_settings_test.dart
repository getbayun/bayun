// SPDX-License-Identifier: MPL-2.0

import 'package:design/design.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fakes/fake_server.dart';
import '../../fakes/start_app.dart';

void main() {
  late FakeServer server;
  setUp(() => server = FakeServer());

  Finder mode(String name) => find.text(name);

  testWidgets('each library has its own way of reading', (tester) async {
    server.library.settings['libraries/2'] = {
      'mode': 'vertical_strip',
      'first_page_alone': false,
    };
    await startApp(
      tester,
      connection: connectedToTavi,
      server: server,
      address: '/settings',
    );
    await tester.tap(find.text('Reading comics'));
    await tester.pumpAndSettle();
    expect(heading('Reading comics'), findsOne);
    expect(
      tester
          .widgetList<ConnectedButtons<int>>(find.byType(ConnectedButtons<int>))
          .map((buttons) => buttons.selected),
      [0, 3],
    );

    await tester.tap(mode('Right to left').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(mode('Automatic').last);
    await tester.tap(mode('Automatic').last);
    await tester.pumpAndSettle();
    expect(server.library.settings, {
      'libraries/1': {'mode': 'right_to_left', 'first_page_alone': null},
      // This screen doesn't show the first page, so it keeps the choice.
      'libraries/2': {'mode': null, 'first_page_alone': false},
    });
  });

  testWidgets('says when a choice could not be saved', (tester) async {
    await startApp(
      tester,
      connection: connectedToTavi,
      server: server,
      address: '/settings/comics',
    );
    server.library.broken.add('/libraries/1/page-settings');
    await tester.tap(mode('Right to left').first);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ConnectedButtons<int>>(
            find.byType(ConnectedButtons<int>).first,
          )
          .selected,
      0,
    );
    expect(find.textContaining('The server has a problem'), findsOne);
  });

  for (final palette in Palette.values) {
    for (final text in [1.0, 2.0]) {
      testWidgets('is accessible in the ${palette.name} theme at $text', (
        tester,
      ) async {
        await startApp(
          tester,
          connection: connectedToTavi,
          server: server,
          address: '/settings/comics',
          palette: palette,
          text: text,
        );
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      });
    }
  }
}
