// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3e/m3e.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late int selected;
  late bool expanded;
  late StateSetter update;

  Future<void> show(
    WidgetTester tester, {
    Size window = const Size(800, 600),
    double text = 1,
    TextDirection direction = TextDirection.ltr,
    bool reducedMotion = false,
    List<String> labels = const ['Home', 'Shelf', 'Setup'],
  }) async {
    selected = 0;
    expanded = false;
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(text),
            disableAnimations: reducedMotion,
          ),
          child: Directionality(textDirection: direction, child: child!),
        ),
        home: StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return Row(
              children: [
                ExpressiveNavigationRail(
                  expanded: expanded,
                  menu: IconButton(
                    icon: const Icon(Icons.menu),
                    onPressed: () => setState(() => expanded = !expanded),
                  ),
                  selectedIndex: selected,
                  onDestinationSelected: (index) =>
                      setState(() => selected = index),
                  destinations: [
                    for (final label in labels)
                      ExpressiveRailDestination(
                        icon: Icons.star_outline,
                        selectedIcon: Icons.star,
                        label: label,
                      ),
                  ],
                ),
                const Expanded(child: SizedBox()),
              ],
            );
          },
        ),
      ),
    );
  }

  Rect rail(WidgetTester tester) =>
      tester.getRect(find.byType(ExpressiveNavigationRail));
  // The indicator of the selected destination, which is the first one.
  Rect indicator(WidgetTester tester) => tester.getRect(find.byType(Ink).first);
  Future<void> expand(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
  }

  testWidgets('has the sizes of Material 3 Expressive', (tester) async {
    await show(tester);
    expect(rail(tester), const Rect.fromLTWH(0, 0, 96, 600));
    // 44 above the menu, 48 for the menu and 40 below it.
    expect(indicator(tester), const Rect.fromLTWH(20, 132, 56, 32));
    expect(tester.getCenter(find.byIcon(Icons.menu)).dx, 48);
    final first = tester.getCenter(find.text('Home'));
    final second = tester.getCenter(find.text('Shelf'));
    expect(first.dx, 48);
    expect(second.dy - first.dy, 68);

    final icon = tester.getCenter(find.byIcon(Icons.star)).dx;
    await expand(tester);
    expect(rail(tester), const Rect.fromLTWH(0, 0, 220, 600));
    final label = tester.getRect(find.text('Home'));
    // 16 at both ends, and 8 between the icon and the label.
    expect(indicator(tester).left, 20);
    expect(indicator(tester).height, 56);
    expect(indicator(tester).width, 16 + 24 + 8 + label.width + 16);
    expect(tester.getCenter(find.byIcon(Icons.star)).dx, icon);
    expect(tester.getCenter(find.byIcon(Icons.menu)).dx, 48);
  });

  testWidgets('a press anywhere in the row selects it and fills its icon', (
    tester,
  ) async {
    await show(tester);
    await expand(tester);
    final row = tester.getCenter(find.text('Setup')).dy;
    await tester.tapAt(Offset(rail(tester).right - 2, row));
    await tester.pumpAndSettle();
    expect(selected, 2);
    expect(tester.getCenter(find.byIcon(Icons.star)).dy, row);
    expect(find.byIcon(Icons.star_outline), findsNWidgets(2));
  });

  testWidgets('can turn back halfway without a jump', (tester) async {
    await show(tester);
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pump();
    var last = rail(tester).width;
    for (var frame = 0; frame < 120; frame++) {
      if (frame == 6) update(() => expanded = false);
      await tester.pump(const Duration(milliseconds: 16));
      final width = rail(tester).width;
      expect((width - last).abs(), lessThan(30));
      // Never two labels, which a screen reader would read twice.
      expect(find.text('Home'), findsOneWidget);
      last = width;
    }
    expect(tester.takeException(), isNull);
    expect(last, 96);
  });

  testWidgets('changes at once when motion is reduced', (tester) async {
    await show(tester, reducedMotion: true);
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pump();
    expect(rail(tester).width, 220);
    await tester.tap(find.text('Shelf'));
    await tester.pump();
    expect(tester.getSize(find.byType(Ink).at(0)).width, 0);
    expect(tester.getSize(find.byType(Ink).at(1)).width, greaterThan(56));
  });

  testWidgets('lies on the right in a right to left language', (tester) async {
    await show(tester, direction: TextDirection.rtl);
    expect(rail(tester).right, 800);
    await expand(tester);
    expect(indicator(tester).right, 780);
    expect(
      tester.getRect(find.text('Home')).right,
      lessThan(tester.getRect(find.byIcon(Icons.star)).left),
    );
  });

  testWidgets('the arrows move between destinations', (tester) async {
    await show(tester);
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected, 1);
  });

  for (final open in [false, true]) {
    final name = open ? 'expanded' : 'collapsed';
    testWidgets('shows everything at 200% in a low window, $name', (
      tester,
    ) async {
      const labels = ['Home', 'A long name of a place', 'Downloads', 'Setup'];
      const window = Size(640, 320);
      await show(tester, window: window, text: 2, labels: labels);
      if (open) await expand(tester);
      expect(rail(tester).width, lessThanOrEqualTo(360));
      for (final label in labels) {
        final text = find.text(label);
        await tester.ensureVisible(text);
        final rect = tester.getRect(text);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(rail(tester).right));
        expect(rect.bottom, lessThanOrEqualTo(window.height));
        expect(tester.renderObject<RenderBox>(text).size.height, rect.height);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
