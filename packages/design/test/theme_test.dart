// SPDX-License-Identifier: MPL-2.0

import 'package:design/design.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final palette in Palette.values) {
    testWidgets('widgets use the ${palette.name} colours and our '
        'fonts', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: bayunTheme(palette),
          home: Scaffold(
            appBar: AppBar(title: const Text('Heading')),
            body: Column(
              children: [
                const Text('Text'),
                FilledButton(onPressed: () {}, child: const Text('Button')),
              ],
            ),
          ),
        ),
      );
      TextStyle style(String text) =>
          tester.renderObject<RenderParagraph>(find.text(text)).text.style!;

      expect(style('Heading').fontFamily, 'packages/design/SofiaSansCondensed');
      expect(style('Text').fontFamily, 'packages/design/SofiaSans');
      expect(style('Text').color, palette.text);
      expect(style('Button').color, palette.buttonText);
      expect(
        tester
            .widget<Material>(
              find
                  .descendant(
                    of: find.byType(Scaffold),
                    matching: find.byType(Material),
                  )
                  .first,
            )
            .color,
        palette.background,
      );
    });
  }
}
