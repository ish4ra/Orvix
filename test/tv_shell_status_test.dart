// TvShell's optional live status on a menu entry (a badge on the icon and a
// caption under the label), opening a destination from inside another, and
// a longer menu on a 960x540 screen.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/tv/tv_shell.dart';
import 'package:orvix/tv/tv_widgets.dart';

Widget _badge(bool focused) => Text(
      focused ? 'badge-focused' : 'badge',
      key: const ValueKey('test-badge'),
    );

Widget _caption(bool focused) => Text(
      focused ? 'caption-focused' : 'caption',
      key: const ValueKey('test-caption'),
    );

List<TvDestination> _menu(int count, {bool status = false}) => [
      for (var i = 0; i < count; i++)
        TvDestination(
          icon: Icons.circle_outlined,
          selectedIcon: Icons.circle,
          label: 'Item $i',
          badge: status && i == 1 ? _badge : null,
          caption: status && i == 1 ? _caption : null,
        ),
    ];

class _Host extends StatefulWidget {
  const _Host({
    required this.destinations,
    this.secondaryStart,
    this.fitCompactMenu = false,
  });

  final List<TvDestination> destinations;
  final int? secondaryStart;
  final bool fitCompactMenu;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  final shell = GlobalKey<TvShellState>();
  int index = 0;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: TvShell(
        key: shell,
        destinations: widget.destinations,
        secondaryStart: widget.secondaryStart,
        fitCompactMenu: widget.fitCompactMenu,
        selectedIndex: index,
        onSelected: (value) => setState(() => index = value),
        screenBuilder: (context, i) => ListView(
          padding: const EdgeInsets.all(30),
          children: [
            TvButton(
              key: ValueKey('open-$i'),
              label: 'Go to Item 1',
              onPressed: () => shell.currentState!.select(1),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _pump(
  WidgetTester tester,
  List<TvDestination> destinations, {
  int? secondaryStart,
  bool fitCompactMenu = false,
  Size size = const Size(1920, 1080),
  double ratio = 2,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = ratio;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_Host(
    destinations: destinations,
    secondaryStart: secondaryStart,
    fitCompactMenu: fitCompactMenu,
  ));
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

bool _focused(WidgetTester tester, String key) {
  final focus = tester.widget<Focus>(find
      .descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Focus))
      .first);
  return focus.focusNode?.hasPrimaryFocus ?? false;
}

void main() {
  testWidgets(
      'a badge sits on the icon and follows focus; the caption '
      'shows under the label', (tester) async {
    await _pump(tester, _menu(3, status: true));
    expect(find.text('badge'), findsOneWidget);
    expect(find.text('caption'), findsOneWidget);

    final item = find.byKey(const ValueKey('tv-nav-Item 1'));
    final icon = find.descendant(of: item, matching: find.byType(Icon));
    final badge = find.byKey(const ValueKey('test-badge'));
    expect(tester.getRect(badge).overlaps(tester.getRect(icon).inflate(12)),
        isTrue,
        reason: 'the badge marks the icon corner');
    expect(tester.getTopLeft(badge).dx, greaterThan(tester.getCenter(icon).dx));

    tester.state<TvShellState>(find.byType(TvShell)).focusNavigation();
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, 'tv-nav-Item 1'), isTrue);
    expect(find.text('badge-focused'), findsOneWidget);
    expect(find.text('caption-focused'), findsOneWidget);
    final label = find.descendant(of: item, matching: find.text('Item 1'));
    expect(tester.getTopLeft(find.byKey(const ValueKey('test-caption'))).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(label).dy - .5));

    // The status is drawn only: Down goes straight to the next entry.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, 'tv-nav-Item 2'), isTrue);
    expect(find.text('badge'), findsOneWidget);
  });

  testWidgets('a caption taller than the row is cut, never overflowing',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pump(tester, _menu(10, status: true),
        secondaryStart: 6, fitCompactMenu: true);
    tester.state<TvShellState>(find.byType(TvShell)).focusNavigation();
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(find.text('caption-focused'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('entries without status are built as before', (tester) async {
    await _pump(tester, _menu(3));
    final item = find.byKey(const ValueKey('tv-nav-Item 1'));
    // One Stack for the pill and marker; no badge layer, no caption column.
    expect(find.descendant(of: item, matching: find.byType(Stack)),
        findsOneWidget);
    expect(
        find.descendant(of: item, matching: find.byType(Column)), findsNothing);
  });

  testWidgets('select() opens a destination and moves focus into it',
      (tester) async {
    await _pump(tester, _menu(3));
    expect(_focused(tester, 'open-0'), isTrue);
    await _press(tester, LogicalKeyboardKey.select);
    final shell = tester.widget<TvShell>(find.byType(TvShell));
    expect(shell.selectedIndex, 1);
    expect(_focused(tester, 'open-1'), isTrue);
    expect(tester.state<TvShellState>(find.byType(TvShell)).navigationHasFocus,
        isFalse);
  });

  group('960x540 menu', () {
    testWidgets('nine entries keep their 40 point rows', (tester) async {
      await _pump(tester, _menu(9), secondaryStart: 5, fitCompactMenu: true);
      expect(tester.getSize(find.byKey(const ValueKey('tv-nav-Item 0'))).height,
          44);
      expect(
          tester.getBottomLeft(find.byKey(const ValueKey('tv-nav-Item 8'))).dy,
          lessThanOrEqualTo(540));
    });

    testWidgets('without fitCompactMenu, ten entries keep 40 point rows',
        (tester) async {
      await _pump(tester, _menu(10), secondaryStart: 6);
      expect(tester.getSize(find.byKey(const ValueKey('tv-nav-Item 0'))).height,
          44);
    });

    testWidgets('without fitCompactMenu, a shorter screen keeps 40 point rows',
        (tester) async {
      // 640x360: nine entries do not fit, and the menu is laid out as it
      // always has been.
      await _pump(tester, _menu(9),
          secondaryStart: 5, size: const Size(1280, 720));
      expect(tester.getSize(find.byKey(const ValueKey('tv-nav-Item 0'))).height,
          44);
    });

    testWidgets('ten entries tighten their rows just enough to fit',
        (tester) async {
      await _pump(tester, _menu(10), secondaryStart: 6, fitCompactMenu: true);
      final row =
          tester.getSize(find.byKey(const ValueKey('tv-nav-Item 0'))).height;
      expect(row, lessThan(44));
      expect(row, greaterThanOrEqualTo(40), reason: 'never below 36 + 4');
      expect(
          tester.getBottomLeft(find.byKey(const ValueKey('tv-nav-Item 9'))).dy,
          lessThanOrEqualTo(540));
      expect(tester.takeException(), isNull);

      // Every entry is still reachable.
      tester.state<TvShellState>(find.byType(TvShell)).focusNavigation();
      await tester.pumpAndSettle();
      for (var i = 1; i < 10; i++) {
        await _press(tester, LogicalKeyboardKey.arrowDown);
        expect(_focused(tester, 'tv-nav-Item $i'), isTrue);
      }
    });

    testWidgets('a larger screen keeps 44 point rows with ten entries',
        (tester) async {
      await _pump(tester, _menu(10),
          secondaryStart: 6,
          fitCompactMenu: true,
          size: const Size(1920, 1080),
          ratio: 1);
      expect(tester.getSize(find.byKey(const ValueKey('tv-nav-Item 0'))).height,
          48);
    });
  });
}
