// SPDX-License-Identifier: MPL-2.0

import 'package:design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('scrolling builds only the tiles that come into view', (
    tester,
  ) async {
    final built = <int>[];
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: bayunTheme(Palette.light),
        home: Material(
          child: CustomScrollView(
            controller: scroll,
            slivers: [
              SliverCoverGrid(
                count: 1000,
                builder: (context, index) {
                  built.add(index);
                  return CoverTile(
                    image: null,
                    title: 'Senvar $index',
                    detail: '3 volumes',
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
    final seen = built.toSet();
    for (var i = 0; i < 20; i++) {
      built.clear();
      scroll.jumpTo(scroll.offset + 40);
      await tester.pump();
      expect(built.toSet().intersection(seen), isEmpty);
      seen.addAll(built);
    }
    expect(seen.length, lessThan(100));
  });
}
