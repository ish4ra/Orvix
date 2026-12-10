// Watch Party in the app's navigation. The default build (no
// ORVIX_WATCH_PARTY) must look and move exactly as before; a build with it
// has a Watch Party destination on desktop, phone and Android TV, and shows
// the room this device is in, leading back to it.
//
// Text is measured with Roboto from the Flutter SDK where available, so
// "fits without truncation" means what it says on a device.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/screens/account_screen.dart';
import 'package:orvix/screens/settings_screen.dart';
import 'package:orvix/screens/watch_party_screen.dart';
import 'package:orvix/services/platform_profile.dart';
import 'package:orvix/services/watch_party/watch_party_feature.dart';
import 'package:orvix/services/watch_party/watch_party_models.dart';
import 'package:orvix/services/watch_party/watch_party_service.dart';
import 'package:orvix/tv/tv_shell.dart';
import 'package:orvix/widgets/watch_party_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/orvix_shell_harness.dart';
import 'support/watch_party_fakes.dart';

const _desktop = Size(1280, 800);
const _phone = Size(360, 780);

/// A 1080p TV as Orvix sees it (960x540 logical), and at 1:1.
const _tvScreens = <(Size, double)>[
  (Size(1920, 1080), 2),
  (Size(1920, 1080), 1),
];

const _before = [
  'Home',
  'Search',
  'Library',
  'Clouds',
  'Sources',
  'Settings',
  'Account',
  'Support',
  'About',
];

const _withWatchParty = [
  'Home',
  'Search',
  'Library',
  'Clouds',
  'Sources',
  'Watch Party',
  'Settings',
  'Account',
  'Support',
  'About',
];

Finder _key(String key) => find.byKey(ValueKey(key));

Finder get _rail => find.byType(NavigationRail);

Finder _inRail(String label) =>
    find.descendant(of: _rail, matching: find.text(label));

NavigationRail _railWidget(WidgetTester tester) =>
    tester.widget<NavigationRail>(_rail);

List<String> _railLabels(WidgetTester tester) => [
      for (final destination in _railWidget(tester).destinations)
        (destination.label as Text).data!,
    ];

String? _railSelection(WidgetTester tester) {
  final rail = _railWidget(tester);
  final index = rail.selectedIndex;
  return index == null ? null : _railLabels(tester)[index];
}

/// Taps destination [label] as a person would: on its label when the rail
/// shows labels, on its icon otherwise.
Future<void> _selectInRail(WidgetTester tester, String label) async {
  final labels = _railLabels(tester);
  final index = labels.indexOf(label);
  expect(index, isNonNegative, reason: '$label is in the rail');
  // Each destination is one ink response; the room indicator is not one of
  // them.
  final targets = find
      .descendant(
          of: _rail, matching: find.byWidgetPredicate((w) => w is InkResponse))
      .evaluate()
      .where((element) => find
          .ancestor(
              of: find.byElementPredicate((e) => e == element),
              matching: find.byType(WatchPartyRailIndicator))
          .evaluate()
          .isEmpty)
      .toList();
  expect(targets, hasLength(labels.length));
  await tester.tap(find.byElementPredicate((e) => e == targets[index]));
  await settleShell(tester);
}

Finder _inNavigationBar(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

List<String> _sheetTitles(WidgetTester tester) => [
      for (final tile in tester.widgetList<ListTile>(find.descendant(
          of: find.byType(BottomSheet), matching: find.byType(ListTile))))
        (tile.title! as Text).data!,
    ];

TvShell _tvShell(WidgetTester tester) => tester.widget<TvShell>(
      find.byType(TvShell),
    );

String _tvSelection(WidgetTester tester) {
  final shell = _tvShell(tester);
  return shell.destinations[shell.selectedIndex].label;
}

/// Taps [finder], scrolling it into view first as a person would.
Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settleShell(tester);
}

bool _canPop(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first).canPop();

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await settleShell(tester);
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settleShell(tester);
}

/// Whether the primary focus is [finder]'s widget or inside it.
bool _focusIn(WidgetTester tester, Finder finder) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null || finder.evaluate().isEmpty) return false;
  final target = tester.element(finder.first);
  if (context == target) return true;
  var found = false;
  context.visitAncestorElements((ancestor) {
    if (ancestor == target) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

/// Every text [finder] matches is on one line, not cut or squeezed.
void _expectWhole(WidgetTester tester, Finder finder, String what) {
  expect(finder, findsWidgets, reason: what);
  for (final element in finder.evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    expect(paragraph.didExceedMaxLines, isFalse, reason: '$what is cut');
    expect(
      paragraph.size.width,
      greaterThanOrEqualTo(
          paragraph.getMaxIntrinsicWidth(double.infinity) - .5),
      reason: '$what is squeezed or wrapped',
    );
  }
}

/// Waits for [future] on the test clock.
Future<void> _await(WidgetTester tester, Future<Object?> future) async {
  var done = false;
  future.whenComplete(() => done = true).ignore();
  for (var i = 0; i < 40 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(done, isTrue, reason: 'the room request finished');
  await settleShell(tester);
}

void main() {
  late FakeTime time;
  late FakeRoomBackend backend;
  late VoidCallback restoreServices;

  setUpAll(() async {
    expect(await loadRealTextFont(), isTrue,
        reason: 'text is measured with Roboto from the Flutter SDK');
  });

  setUp(() async {
    restoreServices = useOfflineShellServices();
    // The name a person used last time, so Create room works at once.
    SharedPreferences.setMockInitialValues({
      'orvix_watch_party_name_v1': 'Sam',
    });
    await WatchPartyService.instance.leave();
    time = FakeTime();
    backend = FakeRoomBackend(time);
    WatchPartyService.instance.backend = backend;
  });

  tearDown(() {
    WatchPartyFeature.debugOverride = null;
    PlatformProfile.debugAndroidTvOverride = null;
    restoreServices();
  });

  /// Leaves any room and removes the shell, so no timer outlives the test.
  Future<void> finish(WidgetTester tester) async {
    await WatchPartyService.instance.leave();
    await tester.pump(const Duration(seconds: 2));
    await unmountOrvixShell(tester);
  }

  group('built without Watch Party (default)', () {
    setUp(() => WatchPartyFeature.debugOverride = false);

    testWidgets('desktop rail: the same nine destinations, nothing added',
        (tester) async {
      await pumpOrvixShell(tester, size: _desktop);

      expect(_railLabels(tester), _before);
      expect(find.text('Watch Party'), findsNothing);
      final rail = _railWidget(tester);
      expect(rail.trailing, isNull);
      // A plain rail, as before: nothing scrolls or sizes it.
      for (final wrapper in [SingleChildScrollView, IntrinsicHeight]) {
        expect(find.ancestor(of: _rail, matching: find.byType(wrapper)),
            findsNothing);
      }
      expect(find.byType(WatchPartyRailIndicator), findsNothing);
      expect(find.byType(WatchPartyScreen, skipOffstage: false), findsNothing);

      // Destinations keep their places.
      await _selectInRail(tester, 'Settings');
      expect(_railSelection(tester), 'Settings');
      expect(find.byType(SettingsScreen), findsOneWidget);
      await _selectInRail(tester, 'About');
      expect(_railSelection(tester), 'About');
      await finish(tester);
    });

    testWidgets('even a room left in the service shows nowhere',
        (tester) async {
      // Not reachable in this build; the shell must still show nothing.
      WatchPartyFeature.debugOverride = true;
      final opening = WatchPartyService.instance.create('Sam');
      WatchPartyFeature.debugOverride = false;
      await pumpOrvixShell(tester, size: _desktop);
      await _await(tester, opening);
      expect(WatchPartyService.instance.session.value, isNotNull);

      expect(find.byType(WatchPartyRailIndicator), findsNothing);
      expect(find.text('ABCD-EFGH'), findsNothing);
      expect(find.textContaining('Watch Party'), findsNothing);
      await finish(tester);
    });

    testWidgets('phone: five tabs and the same More menu', (tester) async {
      await pumpOrvixShell(tester, size: _phone);

      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(
        [for (final d in bar.destinations) (d as NavigationDestination).label],
        ['Home', 'Search', 'Library', 'Sources', 'More'],
      );
      expect(find.byType(WatchPartyRoomBar), findsNothing);
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.bottomNavigationBar, isA<NavigationBar>());

      await tester.tap(_inNavigationBar('More'));
      await settleShell(tester);
      expect(_sheetTitles(tester),
          ['Clouds', 'Settings', 'Account', 'Support', 'About']);
      expect(find.text('Watch Party'), findsNothing);
      final route = ModalRoute.of(tester.element(find.byType(BottomSheet)))!;
      expect((route as ModalBottomSheetRoute<int>).isScrollControlled, isFalse);
      expect(
          find.descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(SingleChildScrollView)),
          findsNothing);

      await tester.tap(find.text('About'));
      await settleShell(tester);
      expect(
          tester
              .widget<NavigationBar>(find.byType(NavigationBar))
              .selectedIndex,
          4);
      await finish(tester);
    });

    for (final (size, ratio) in _tvScreens) {
      testWidgets(
          'Android TV ${size.width.toInt()}x${size.height.toInt()} '
          '@${ratio}x: menu and remote order are unchanged', (tester) async {
        PlatformProfile.debugAndroidTvOverride = true;
        await pumpOrvixShell(tester, size: size, ratio: ratio);

        expect(
            [for (final d in _tvShell(tester).destinations) d.label], _before);
        expect(_tvShell(tester).secondaryStart, 5);
        expect(_key('tv-nav-Watch Party'), findsNothing);
        expect(find.byType(WatchPartyNavBadge), findsNothing);

        tester.state<TvShellState>(find.byType(TvShell)).focusNavigation();
        await settleShell(tester);
        expect(_focusIn(tester, _key('tv-nav-Home')), isTrue);
        for (final label in _before.skip(1)) {
          await _press(tester, LogicalKeyboardKey.arrowDown);
          expect(_focusIn(tester, _key('tv-nav-$label')), isTrue,
              reason: 'Down reaches $label next');
        }
        await _press(tester, LogicalKeyboardKey.arrowDown);
        expect(_focusIn(tester, _key('tv-nav-About')), isTrue,
            reason: 'Down stops at the last entry');
        for (final label in _before.reversed.skip(1)) {
          await _press(tester, LogicalKeyboardKey.arrowUp);
          expect(_focusIn(tester, _key('tv-nav-$label')), isTrue,
              reason: 'Up reaches $label next');
        }

        // Rows keep their height on a 960x540 screen.
        if (ratio == 2) {
          expect(tester.getSize(_key('tv-nav-Home')).height, 44);
        }
        await finish(tester);
      });
    }
  });

  group('built with Watch Party', () {
    setUp(() => WatchPartyFeature.debugOverride = true);

    group('desktop', () {
      testWidgets('Watch Party follows Sources and opens its hub',
          (tester) async {
        await pumpOrvixShell(tester, size: _desktop);
        expect(_railLabels(tester), _withWatchParty);
        expect(find.byType(WatchPartyScreen, skipOffstage: false), findsNothing,
            reason: 'the hub is built on first use');
        _expectWhole(tester, _inRail('Watch Party'), 'the rail label');

        await _selectInRail(tester, 'Watch Party');
        expect(_railSelection(tester), 'Watch Party');
        expect(
            find.descendant(
                of: _rail, matching: find.byIcon(Icons.groups_rounded)),
            findsOneWidget,
            reason: 'selected, with the filled icon like the others');
        final hub =
            tester.widget<WatchPartyScreen>(find.byType(WatchPartyScreen));
        expect(hub.embedded, isTrue);
        expect(find.byType(AppBar), findsNothing);
        expect(find.byType(BackButton), findsNothing);
        expect(_key('watch-party-header'), findsOneWidget);
        expect(_key('watch-party-create'), findsOneWidget);
        expect(_key('watch-party-join'), findsOneWidget);
        // Create and Join side by side on a desktop window.
        expect(tester.getTopLeft(_key('watch-party-join')).dx,
            greaterThan(tester.getTopRight(_key('watch-party-create')).dx));

        // The other destinations keep working around it.
        await _selectInRail(tester, 'Settings');
        expect(_railSelection(tester), 'Settings');
        expect(find.byType(SettingsScreen), findsOneWidget);
        await _selectInRail(tester, 'Sources');
        expect(_railSelection(tester), 'Sources');
        await _selectInRail(tester, 'About');
        expect(_railSelection(tester), 'About');
        await _selectInRail(tester, 'Watch Party');
        expect(_key('watch-party-create'), findsOneWidget);
        await finish(tester);
      });

      testWidgets('the keyboard reaches the destination and Enter opens it',
          (tester) async {
        await pumpOrvixShell(tester, size: _desktop);
        final label = _inRail('Watch Party');
        bool onWatchParty() {
          final node = FocusManager.instance.primaryFocus;
          if (node == null || node is FocusScopeNode) return false;
          final focused = find.byElementPredicate((e) => e == node.context);
          return find
                  .ancestor(of: focused, matching: _rail)
                  .evaluate()
                  .isNotEmpty &&
              find
                  .descendant(of: focused, matching: label)
                  .evaluate()
                  .isNotEmpty;
        }

        var presses = 0;
        while (!onWatchParty() && presses < 150) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          presses++;
        }
        expect(onWatchParty(), isTrue, reason: 'Tab reaches Watch Party');
        await _press(tester, LogicalKeyboardKey.enter);
        expect(_railSelection(tester), 'Watch Party');
        expect(_key('watch-party-create'), findsOneWidget);
        await finish(tester);
      });

      for (final size in const [
        Size(1280, 800),
        Size(1024, 700),
        Size(1280, 560)
      ]) {
        testWidgets(
            '${size.width.toInt()}x${size.height.toInt()}: rail, room '
            'indicator and hub fit', (tester) async {
          await pumpOrvixShell(tester, size: size);
          await _selectInRail(tester, 'Watch Party');
          await _tap(tester, _key('watch-party-create'));
          expect(_key('watch-party-room-code'), findsOneWidget);
          await _selectInRail(tester, 'Home');

          final indicator = _key('watch-party-rail-indicator');
          expect(indicator, findsOneWidget);
          expect(tester.getBottomLeft(indicator).dy,
              lessThanOrEqualTo(size.height));
          expect(tester.getTopRight(indicator).dx,
              lessThanOrEqualTo(tester.getTopRight(_rail).dx));
          // The last destination is reachable on a short window too, and
          // the indicator stays where it is while the destinations scroll.
          final indicatorTop = tester.getTopLeft(indicator).dy;
          await tester.ensureVisible(find.descendant(
              of: _rail, matching: find.byIcon(Icons.info_outline_rounded)));
          await settleShell(tester);
          expect(tester.getTopLeft(indicator).dy, indicatorTop);
          expect(
              tester
                  .getBottomLeft(find.descendant(
                      of: _rail,
                      matching: find.byIcon(Icons.info_outline_rounded)))
                  .dy,
              lessThanOrEqualTo(indicatorTop));
          expect(tester.takeException(), isNull);
          await finish(tester);
        });
      }

      testWidgets('the room indicator follows the room and leads back to it',
          (tester) async {
        await pumpOrvixShell(tester, size: _desktop);
        expect(_key('watch-party-rail-indicator'), findsNothing,
            reason: 'nothing without a room');

        await _selectInRail(tester, 'Watch Party');
        await _tap(tester, _key('watch-party-create'));
        expect(_key('watch-party-rail-indicator'), findsNothing,
            reason: 'the hub already shows the room');
        expect(_key('watch-party-role'), findsOneWidget);
        expect(find.text('You are the host'), findsOneWidget);

        await _selectInRail(tester, 'Home');
        final indicator = _key('watch-party-rail-indicator');
        expect(indicator, findsOneWidget);
        expect(find.descendant(of: indicator, matching: find.text('ABCD-EFGH')),
            findsOneWidget);
        expect(
            find.descendant(of: indicator, matching: find.text('Connecting…')),
            findsOneWidget);

        backend.channel.setConnected(true);
        await settleShell(tester);
        final status = find.descendant(
            of: indicator, matching: find.text('Live · Host · 2 of 10'));
        expect(status, findsOneWidget);
        _expectWhole(tester, status, 'the indicator status');

        await tester.tap(indicator);
        await settleShell(tester);
        expect(_railSelection(tester), 'Watch Party');
        expect(_key('watch-party-room-code'), findsOneWidget);
        expect(indicator, findsNothing);

        // The keyboard can use it too.
        await _selectInRail(tester, 'Search');
        Focus.of(tester.element(find.descendant(
                of: indicator, matching: find.text('ABCD-EFGH'))))
            .requestFocus();
        await tester.pump();
        await _press(tester, LogicalKeyboardKey.enter);
        expect(_railSelection(tester), 'Watch Party');

        // Ended by the host: the indicator goes away.
        await _selectInRail(tester, 'Home');
        backend.channel.emit(const WatchPartyClosedEvent('host'));
        await settleShell(tester);
        expect(indicator, findsNothing);
        await _selectInRail(tester, 'Watch Party');
        expect(find.text('The room was ended.'), findsOneWidget);
        await finish(tester);
      });

      testWidgets('as a guest the indicator says so, and leaving clears it',
          (tester) async {
        await pumpOrvixShell(tester, size: const Size(1024, 700));
        await _await(
            tester, WatchPartyService.instance.join('ABCDEFGH', 'Sam'));
        backend.channel.setConnected(true);
        await settleShell(tester);

        final indicator = _key('watch-party-rail-indicator');
        expect(indicator, findsOneWidget);
        // Compact rail: a small badge with the head count and a tooltip.
        expect(tester.getSize(indicator).width,
            lessThanOrEqualTo(WatchPartyRailIndicator.compactSize));
        expect(find.descendant(of: indicator, matching: find.text('2')),
            findsOneWidget);
        final tooltip = tester.widget<Tooltip>(
            find.descendant(of: indicator, matching: find.byType(Tooltip)));
        expect(tooltip.message, contains('Live · Guest · 2 of 10 people'));

        await tester.tap(indicator);
        await settleShell(tester);
        expect(_railSelection(tester), 'Watch Party');
        expect(find.text('You are a guest'), findsOneWidget);

        await _tap(tester, _key('watch-party-leave'));
        await tester.tap(find.widgetWithText(FilledButton, 'Leave'));
        await settleShell(tester);
        await _selectInRail(tester, 'Home');
        expect(indicator, findsNothing);
        await finish(tester);
      });

      testWidgets(
          'Settings → Watch Party opens the destination, not a page '
          'on top', (tester) async {
        await pumpOrvixShell(tester, size: _desktop);
        await _selectInRail(tester, 'Settings');
        await _tap(tester, _key('watch-party-entry'));

        expect(_railSelection(tester), 'Watch Party');
        expect(
            find.byType(WatchPartyScreen, skipOffstage: false), findsOneWidget);
        expect(
            tester
                .widget<WatchPartyScreen>(find.byType(WatchPartyScreen))
                .embedded,
            isTrue);
        expect(_canPop(tester), isFalse);
        await finish(tester);
      });

      testWidgets('signed out, the hub leads to Account', (tester) async {
        backend.signedIn = false;
        await pumpOrvixShell(tester, size: _desktop);
        await _selectInRail(tester, 'Watch Party');
        expect(find.text('Sign in to use Watch Party'), findsOneWidget);
        expect(_key('watch-party-create'), findsNothing);

        await _tap(tester, _key('watch-party-open-account'));
        expect(_railSelection(tester), 'Account');
        expect(find.byType(AccountScreen), findsOneWidget);
        expect(backend.calls, isEmpty);
        await finish(tester);
      });
    });

    group('phone', () {
      for (final size in const [Size(360, 780), Size(360, 640)]) {
        testWidgets(
            '${size.width.toInt()}x${size.height.toInt()}: Watch Party leads '
            'the More menu; the tabs are unchanged', (tester) async {
          await pumpOrvixShell(tester, size: size);
          final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
          expect(
            [
              for (final d in bar.destinations)
                (d as NavigationDestination).label
            ],
            ['Home', 'Search', 'Library', 'Sources', 'More'],
          );
          for (final label in [
            'Home',
            'Search',
            'Library',
            'Sources',
            'More'
          ]) {
            _expectWhole(tester, _inNavigationBar(label), 'the $label tab');
          }

          await tester.tap(_inNavigationBar('More'));
          await settleShell(tester);
          expect(_sheetTitles(tester), [
            'Watch Party',
            'Clouds',
            'Settings',
            'Account',
            'Support',
            'About',
          ]);
          final tile = _key('more-watch-party');
          _expectWhole(
              tester,
              find.descendant(of: tile, matching: find.text('Watch Party')),
              'the Watch Party row');
          _expectWhole(
              tester,
              find.descendant(
                  of: tile, matching: find.text('Watch in sync with friends')),
              'its subtitle');
          // Every row can be reached, scrolling on a short phone.
          await tester.ensureVisible(find.text('About'));
          await settleShell(tester);
          expect(tester.getBottomLeft(find.text('About')).dy,
              lessThanOrEqualTo(size.height));
          await tester.ensureVisible(tile);
          await settleShell(tester);
          await tester.tap(tile);
          await settleShell(tester);

          expect(find.byType(BottomSheet), findsNothing);
          expect(
              tester
                  .widget<WatchPartyScreen>(find.byType(WatchPartyScreen))
                  .embedded,
              isTrue);
          expect(
              tester
                  .widget<NavigationBar>(find.byType(NavigationBar))
                  .selectedIndex,
              4,
              reason: 'More stays highlighted, as for its other rows');
          expect(_key('watch-party-create'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await finish(tester);
        });
      }

      testWidgets('the room bar docks above the tabs and returns to the room',
          (tester) async {
        await pumpOrvixShell(tester, size: _phone);
        expect(_key('watch-party-room-bar'), findsNothing);

        await tester.tap(_inNavigationBar('More'));
        await settleShell(tester);
        await tester.tap(_key('more-watch-party'));
        await settleShell(tester);
        await _tap(tester, _key('watch-party-create'));
        expect(_key('watch-party-room-code'), findsOneWidget);
        expect(_key('watch-party-room-bar'), findsNothing,
            reason: 'not over the room itself');

        await tester.tap(_inNavigationBar('Home'));
        await settleShell(tester);
        final bar = _key('watch-party-room-bar');
        expect(bar, findsOneWidget);
        expect(
            tester.getBottomLeft(bar).dy,
            lessThanOrEqualTo(
                tester.getTopLeft(find.byType(NavigationBar)).dy));
        _expectWhole(
            tester, find.text('Watch Party · ABCD-EFGH'), 'the bar title');

        backend.channel.setConnected(true);
        await settleShell(tester);
        _expectWhole(tester, find.text('Live · Host · 2 of 10 people'),
            'the bar status');

        // Its own row in More says so too.
        await tester.tap(_inNavigationBar('More'));
        await settleShell(tester);
        expect(find.text('In room ABCD-EFGH · Live'), findsOneWidget);
        await tester.tap(find.text('Settings'));
        await settleShell(tester);

        await tester.tap(bar);
        await settleShell(tester);
        expect(_key('watch-party-room-code'), findsOneWidget);
        expect(bar, findsNothing);

        await WatchPartyService.instance.leave();
        await settleShell(tester);
        await tester.tap(_inNavigationBar('Home'));
        await settleShell(tester);
        expect(bar, findsNothing);
        expect(tester.takeException(), isNull);
        await finish(tester);
      });

      testWidgets('Settings → Watch Party switches to the hub', (tester) async {
        await pumpOrvixShell(tester, size: _phone);
        await tester.tap(_inNavigationBar('More'));
        await settleShell(tester);
        await tester.tap(find.text('Settings'));
        await settleShell(tester);
        await _tap(tester, _key('watch-party-entry'));

        expect(
            find.byType(WatchPartyScreen, skipOffstage: false), findsOneWidget);
        expect(_key('watch-party-create'), findsOneWidget);
        expect(_canPop(tester), isFalse);
        await finish(tester);
      });
    });

    group('Android TV', () {
      setUp(() => PlatformProfile.debugAndroidTvOverride = true);

      Future<void> openFromMenu(WidgetTester tester) async {
        tester.state<TvShellState>(find.byType(TvShell)).focusNavigation();
        await settleShell(tester);
        for (var i = 0; i < 5; i++) {
          await _press(tester, LogicalKeyboardKey.arrowDown);
        }
        expect(_focusIn(tester, _key('tv-nav-Watch Party')), isTrue);
        await _press(tester, LogicalKeyboardKey.select);
        expect(_tvSelection(tester), 'Watch Party');
      }

      for (final (size, ratio) in _tvScreens) {
        testWidgets(
            '${size.width.toInt()}x${size.height.toInt()} @${ratio}x: '
            'Watch Party follows Sources and the remote moves cleanly',
            (tester) async {
          await pumpOrvixShell(tester, size: size, ratio: ratio);
          expect([for (final d in _tvShell(tester).destinations) d.label],
              _withWatchParty);
          expect(_tvShell(tester).secondaryStart, 6,
              reason:
                  'Settings, Account, Support and About stay below the line');

          // Ten rows fit the screen.
          final height = size.height / ratio;
          expect(tester.getBottomLeft(_key('tv-nav-About')).dy,
              lessThanOrEqualTo(height));

          tester.state<TvShellState>(find.byType(TvShell)).focusNavigation();
          await settleShell(tester);
          for (final label in _withWatchParty.skip(1)) {
            await _press(tester, LogicalKeyboardKey.arrowDown);
            expect(_focusIn(tester, _key('tv-nav-$label')), isTrue,
                reason: 'Down reaches $label next');
          }
          for (final label in _withWatchParty.reversed.skip(1).take(4)) {
            await _press(tester, LogicalKeyboardKey.arrowUp);
            expect(_focusIn(tester, _key('tv-nav-$label')), isTrue,
                reason: 'Up reaches $label next');
          }
          expect(_focusIn(tester, _key('tv-nav-Watch Party')), isTrue);
          // The expanded menu shows the whole label.
          _expectWhole(
              tester,
              find.descendant(
                  of: _key('tv-nav-Watch Party'),
                  matching: find.text('Watch Party')),
              'the menu label');

          // OK opens it with focus on Create room.
          await _press(tester, LogicalKeyboardKey.select);
          expect(_tvSelection(tester), 'Watch Party');
          expect(_focusIn(tester, _key('watch-party-create')), isTrue);
          expect(
              tester
                  .widget<WatchPartyScreen>(find.byType(WatchPartyScreen))
                  .embedded,
              isTrue);

          // Down and Up move inside; nothing traps the remote.
          await _press(tester, LogicalKeyboardKey.arrowDown);
          expect(_focusIn(tester, _key('watch-party-code')), isTrue);
          await _press(tester, LogicalKeyboardKey.arrowDown);
          expect(_focusIn(tester, _key('watch-party-join')), isTrue);
          await _press(tester, LogicalKeyboardKey.arrowUp);
          await _press(tester, LogicalKeyboardKey.arrowUp);
          expect(_focusIn(tester, _key('watch-party-create')), isTrue);

          // Left at the edge opens the menu on Watch Party; Right returns.
          await _press(tester, LogicalKeyboardKey.arrowLeft);
          expect(_focusIn(tester, _key('tv-nav-Watch Party')), isTrue);
          await _press(tester, LogicalKeyboardKey.arrowDown);
          expect(_focusIn(tester, _key('tv-nav-Settings')), isTrue);
          await _press(tester, LogicalKeyboardKey.arrowUp);
          await _press(tester, LogicalKeyboardKey.arrowRight);
          expect(_focusIn(tester, _key('watch-party-create')), isTrue);

          // Back returns to Home, as from every destination.
          await _back(tester);
          expect(_tvSelection(tester), 'Home');
          expect(_focusIn(tester, find.byType(WatchPartyScreen)), isFalse);
          expect(tester.takeException(), isNull);
          await finish(tester);
        });
      }

      testWidgets('the menu shows the room; OK on it goes back to the room',
          (tester) async {
        await pumpOrvixShell(tester, size: const Size(1920, 1080), ratio: 2);
        expect(_key('watch-party-nav-badge'), findsNothing);
        await openFromMenu(tester);
        await _press(tester, LogicalKeyboardKey.select);
        expect(backend.calls, contains('create'));
        expect(find.text('ABCD-EFGH'), findsOneWidget);
        expect(_focusIn(tester, _key('watch-party-leave')), isTrue,
            reason: 'focus stays alive in the new lobby');

        final badge = _key('watch-party-nav-badge');
        expect(badge, findsOneWidget);
        expect(find.descendant(of: badge, matching: find.text('2')),
            findsOneWidget);
        final caption = _key('watch-party-nav-caption');
        expect(find.descendant(of: caption, matching: find.text('Connecting…')),
            findsOneWidget);
        backend.channel.setConnected(true);
        await settleShell(tester);
        expect(
            find.descendant(
                of: caption, matching: find.text('Live · ABCD-EFGH')),
            findsOneWidget);

        // From Home, the menu leads straight back into the room.
        await _back(tester);
        expect(_tvSelection(tester), 'Home');
        await openFromMenu(tester);
        expect(_focusIn(tester, find.byType(WatchPartyScreen)), isTrue);
        expect(_focusIn(tester, _key('watch-party-leave')), isTrue,
            reason: 'the room remembers where focus was');
        // The expanded menu's caption reads in full.
        await _press(tester, LogicalKeyboardKey.arrowLeft);
        _expectWhole(
            tester,
            find.descendant(
                of: caption, matching: find.text('Live · ABCD-EFGH')),
            'the menu caption');
        await _press(tester, LogicalKeyboardKey.arrowRight);

        // A room ending elsewhere takes the badge away and keeps focus.
        backend.channel.emit(const WatchPartyClosedEvent('host'));
        await settleShell(tester);
        expect(badge, findsNothing);
        expect(caption, findsNothing);
        expect(find.text('The room was ended.'), findsOneWidget);
        expect(_focusIn(tester, find.byType(WatchPartyScreen)), isTrue,
            reason: 'focus is not lost when the lobby goes');
        await finish(tester);
      });

      testWidgets(
          'a room that starts while another destination is open '
          'leaves focus there', (tester) async {
        await pumpOrvixShell(tester, size: const Size(1920, 1080), ratio: 2);
        await openFromMenu(tester);
        await _back(tester);
        expect(_tvSelection(tester), 'Home');
        final before = FocusManager.instance.primaryFocus;

        await _await(
            tester, WatchPartyService.instance.join('ABCDEFGH', 'Sam'));
        expect(_key('watch-party-nav-badge'), findsOneWidget);
        expect(FocusManager.instance.primaryFocus, same(before));
        expect(_tvSelection(tester), 'Home');
        await finish(tester);
      });

      testWidgets('Settings → Watch Party switches to the destination',
          (tester) async {
        await pumpOrvixShell(tester, size: const Size(1920, 1080), ratio: 2);
        tester.state<TvShellState>(find.byType(TvShell)).focusNavigation();
        await settleShell(tester);
        for (var i = 0; i < 6; i++) {
          await _press(tester, LogicalKeyboardKey.arrowDown);
        }
        expect(_focusIn(tester, _key('tv-nav-Settings')), isTrue);
        await _press(tester, LogicalKeyboardKey.select);
        expect(_tvSelection(tester), 'Settings');

        // Settings opens on the player engine; Watch Party sits above it.
        expect(_focusIn(tester, _key('tv-settings-engine-auto')), isTrue);
        await _press(tester, LogicalKeyboardKey.arrowUp);
        expect(_focusIn(tester, _key('watch-party-entry')), isTrue,
            reason: 'the Settings entry is reachable with the remote');
        await _press(tester, LogicalKeyboardKey.select);

        expect(_tvSelection(tester), 'Watch Party');
        expect(_focusIn(tester, _key('watch-party-create')), isTrue,
            reason: 'focus moves into Watch Party');
        expect(
            find.byType(WatchPartyScreen, skipOffstage: false), findsOneWidget);
        expect(_canPop(tester), isFalse);
        await finish(tester);
      });

      testWidgets('signed out, OK on Open Account goes to Account',
          (tester) async {
        backend.signedIn = false;
        await pumpOrvixShell(tester, size: const Size(1920, 1080), ratio: 2);
        await openFromMenu(tester);
        expect(find.text('Sign in to use Watch Party'), findsOneWidget);
        expect(_focusIn(tester, _key('watch-party-open-account')), isTrue);

        await _press(tester, LogicalKeyboardKey.select);
        expect(_tvSelection(tester), 'Account');
        expect(_focusIn(tester, find.byType(AccountScreen)), isTrue);
        expect(backend.calls, isEmpty);
        await finish(tester);
      });
    });
  });
}
