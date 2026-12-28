// SPDX-License-Identifier: MPL-2.0

import 'package:design/design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3e/m3e.dart';
import 'package:material_ui/material_ui.dart';

class _App extends StatefulWidget {
  const new(this.palette);

  final Palette palette;

  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  final GlobalKey _child = GlobalKey();
  int _selected = 0;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: bayunTheme(widget.palette),
    home: MainNavigation(
      places: const [
        Place(
          label: 'Library',
          icon: Icons.menu_book_outlined,
          selectedIcon: Icons.menu_book,
        ),
        Place(
          label: 'Ustawienia',
          icon: Icons.settings_outlined,
          selectedIcon: Icons.settings,
        ),
      ],
      selected: _selected,
      onSelected: (index) => setState(() => _selected = index),
      expandLabel: 'Expand',
      collapseLabel: 'Collapse',
      child: TextField(key: _child),
    ),
  );
}

void main() {
  void useWindow(WidgetTester tester, Size size, {double text = 1}) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
  }

  const phone = Size(320, 640);
  const wide = Size(600, 480);

  testWidgets('shows a bar below 600 dp and a rail from there', (tester) async {
    useWindow(tester, const Size(599, 640));
    await tester.pumpWidget(const _App(Palette.light));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(ExpressiveNavigationRail), findsNothing);

    await tester.enterText(find.byType(TextField), 'typed');
    useWindow(tester, wide);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(ExpressiveNavigationRail), findsOneWidget);
    expect(find.text('typed'), findsOneWidget);
  });

  testWidgets('the rail expands and collapses', (tester) async {
    useWindow(tester, wide);
    await tester.pumpWidget(const _App(Palette.light));
    final label = find.text('Library');
    final collapsed = tester
        .getSize(find.byType(ExpressiveNavigationRail))
        .width;
    expect(tester.getCenter(label).dx, closeTo(collapsed / 2, 1));

    await tester.tap(find.byTooltip('Expand'));
    await tester.pumpAndSettle();
    final icon = tester.getRect(find.byIcon(Icons.menu_book));
    expect(tester.getRect(label).left, greaterThan(icon.right));
    expect(tester.getCenter(label).dy, closeTo(icon.center.dy, 2));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));

    useWindow(tester, wide, text: 2);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Collapse'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Expand'), findsOneWidget);
  });

  testWidgets('the place lies on another surface than the rail', (
    tester,
  ) async {
    useWindow(tester, wide);
    await tester.pumpWidget(const _App(Palette.dark));
    final rail = tester.widget<ExpressiveNavigationRail>(
      find.byType(ExpressiveNavigationRail),
    );
    final place = tester.widget<Material>(
      find
          .ancestor(of: find.byType(TextField), matching: find.byType(Material))
          .first,
    );
    expect(rail.backgroundColor, Palette.dark.surface);
    expect(place.color, Palette.dark.background);
  });

  for (final palette in Palette.values) {
    for (final (name, size) in [
      ('bar', phone),
      ('rail', wide),
      ('expanded rail', wide),
    ]) {
      testWidgets('the $name is accessible in the ${palette.name} theme', (
        tester,
      ) async {
        useWindow(tester, size);
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(_App(palette));
        if (name == 'expanded rail') {
          await tester.tap(find.byTooltip('Expand'));
          await tester.pumpAndSettle();
        }

        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(
          tester.getSemantics(find.text('Library')),
          isSemantics(
            label: 'Library\nTab 1 of 2',
            isSelected: true,
            isFocusable: true,
            hasTapAction: true,
          ),
        );
        semantics.dispose();
      });

      testWidgets('the $name works with a keyboard', (tester) async {
        useWindow(tester, size);
        await tester.pumpWidget(_App(palette));
        final place = find.text('Ustawienia');
        for (var i = 0; i < 4 && !_hasFocus(tester, place); i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(_hasFocus(tester, place), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(tester.state<_AppState>(find.byType(_App))._selected, 1);
      });
    }
  }

  for (final (name, size) in [('bar', phone), ('rail', wide)]) {
    testWidgets('the $name shows labels at 200% without cutting them', (
      tester,
    ) async {
      useWindow(tester, size);
      await tester.pumpWidget(const _App(Palette.light));
      final normal = tester.getSize(find.text('Ustawienia'));

      useWindow(tester, size, text: 2);
      await tester.pumpAndSettle();
      final label = tester.getRect(find.text('Ustawienia'));
      expect(label.height, closeTo(normal.height * 2, 1));
      expect(label.width, greaterThan(normal.width * 1.8));
      expect(label.right, lessThanOrEqualTo(size.width));
      expect(label.bottom, lessThanOrEqualTo(size.height));
      expect(tester.takeException(), isNull);
    });
  }
}

bool _hasFocus(WidgetTester tester, Finder finder) {
  final focused = FocusManager.instance.primaryFocus;
  return focused != null &&
      focused is! FocusScopeNode &&
      focused.rect.contains(tester.getCenter(finder));
}
