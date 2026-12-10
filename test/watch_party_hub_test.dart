// The Watch Party hub: invite codes as people type and paste them, the page
// as a navigation destination (signed out, host and guest), and the room
// indicators on their own, including large text and a build without
// Watch Party.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/screens/watch_party_screen.dart';
import 'package:orvix/services/platform_profile.dart';
import 'package:orvix/services/watch_party/watch_party_feature.dart';
import 'package:orvix/services/watch_party/watch_party_invite_code.dart';
import 'package:orvix/services/watch_party/watch_party_models.dart';
import 'package:orvix/services/watch_party/watch_party_service.dart';
import 'package:orvix/widgets/watch_party_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/orvix_shell_harness.dart';
import 'support/watch_party_fakes.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

TextEditingValue _edit(
  String text, {
  int? caret,
  TextEditingValue previous = TextEditingValue.empty,
}) =>
    const WatchPartyInviteCodeFormatter().formatEditUpdate(
      previous,
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: caret ?? text.length),
      ),
    );

String _fieldText(WidgetTester tester, String key) => tester
    .widget<EditableText>(
        find.descendant(of: _key(key), matching: find.byType(EditableText)))
    .controller
    .text;

void main() {
  group('invite codes', () {
    test('letters and digits only, upper-cased, eight at most', () {
      expect(WatchPartyInviteCode.characters('ab cd-ef gh'), 'ABCDEFGH');
      expect(WatchPartyInviteCode.characters('abcdefghjk'), 'ABCDEFGH');
      expect(WatchPartyInviteCode.characters(' - '), '');
    });

    test('shown as ABCD-EFGH, with the dash from the fifth character', () {
      expect(WatchPartyInviteCode.format('abc'), 'ABC');
      expect(WatchPartyInviteCode.format('abcd'), 'ABCD');
      expect(WatchPartyInviteCode.format('abcde'), 'ABCD-E');
      expect(WatchPartyInviteCode.format('abcd efgh'), 'ABCD-EFGH');
    });

    test('complete with exactly eight letters and digits', () {
      expect(WatchPartyInviteCode.isComplete('ABCD-EFG'), isFalse);
      expect(WatchPartyInviteCode.isComplete('abcd efgh'), isTrue);
      expect(WatchPartyInviteCode.isComplete('ABCD-EFGH-J'), isFalse);
    });

    test('found in a pasted message', () {
      expect(WatchPartyInviteCode.find('abcd-efgh'), 'ABCD-EFGH');
      expect(WatchPartyInviteCode.find('Join my Orvix room: ABCD-EFGH'),
          'ABCD-EFGH');
      expect(WatchPartyInviteCode.find('Code K7QM 2XPA, starts at nine'),
          'K7QM-2XPA');
      expect(WatchPartyInviteCode.find('K7QM2XPA'), 'K7QM-2XPA');
      expect(WatchPartyInviteCode.find('see you at 8'), isNull);
      expect(WatchPartyInviteCode.find(''), isNull);
    });

    test('typing is upper-cased with the dash in place', () {
      expect(_edit('a').text, 'A');
      final five = _edit('abcde');
      expect(five.text, 'ABCD-E');
      expect(five.selection.baseOffset, 6,
          reason: 'the caret stays at the end');
      expect(_edit('ABCD-EFGHJK').text, 'ABCD-EFGH', reason: 'eight at most');
    });

    test('the caret stays after the character it followed', () {
      // "AB|CD-EFG" and an "x" typed at the caret.
      final value = _edit('ABxCD-EFG', caret: 3);
      expect(value.text, 'ABXC-DEFG');
      expect(value.selection.baseOffset, 3);
      // Deleting the last character after the dash takes the dash with it.
      final shorter = _edit('ABCD-', caret: 5);
      expect(shorter.text, 'ABCD');
      expect(shorter.selection.baseOffset, 4);
    });

    test('a whole pasted message leaves only its code', () {
      final value = _edit('Join my Orvix room: ABCD-EFGH');
      expect(value.text, 'ABCD-EFGH');
      expect(value.selection.baseOffset, 9);
    });

    test('text that is already right is left alone', () {
      final value = _edit('ABCD-EF', caret: 2);
      expect(value.text, 'ABCD-EF');
      expect(value.selection.baseOffset, 2);
    });
  });

  group('hub', () {
    late FakeTime time;
    late FakeRoomBackend backend;
    late VoidCallback restoreServices;

    setUpAll(() async {
      expect(await loadRealTextFont(), isTrue,
          reason: 'text is measured with Roboto from the Flutter SDK');
    });

    setUp(() async {
      restoreServices = useOfflineShellServices();
      SharedPreferences.setMockInitialValues({
        'orvix_watch_party_name_v1': 'Sam',
      });
      WatchPartyFeature.debugOverride = true;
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

    Future<void> pumpHub(
      WidgetTester tester, {
      bool embedded = true,
      VoidCallback? onOpenAccount,
      Size size = const Size(1100, 800),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final screen = WatchPartyScreen(
        embedded: embedded,
        onOpenAccount: onOpenAccount,
      );
      await tester.pumpWidget(MaterialApp(
        theme: shellTheme(),
        // As a destination the page sits in the shell's Scaffold.
        home: embedded ? Scaffold(body: screen) : screen,
      ));
      await _settle(tester);
    }

    Future<void> finish(WidgetTester tester) async {
      await WatchPartyService.instance.leave();
      await tester.pump(const Duration(seconds: 2));
    }

    void mockClipboard(WidgetTester tester, String? text) {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return text == null ? null : {'text': text};
        }
        return null;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    }

    testWidgets('the code field upper-cases, places the dash and counts',
        (tester) async {
      await pumpHub(tester);
      expect(find.text('The host shares an eight-character code.'),
          findsOneWidget);

      await tester.enterText(_key('watch-party-code'), 'abcd');
      await _settle(tester);
      expect(_fieldText(tester, 'watch-party-code'), 'ABCD');
      expect(find.text('4 of 8 characters'), findsOneWidget);

      await tester.enterText(_key('watch-party-code'), 'abcd efgh');
      await _settle(tester);
      expect(_fieldText(tester, 'watch-party-code'), 'ABCD-EFGH');
      expect(find.text('Ready to join'), findsOneWidget);

      await tester.tap(_key('watch-party-join'));
      await _settle(tester);
      expect(backend.calls, contains('join'));
      expect(_key('watch-party-room-code'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('Paste takes the code out of a copied invitation',
        (tester) async {
      mockClipboard(tester, 'Join my Orvix room tonight: ABCD-EFGH');
      await pumpHub(tester);
      expect(find.byTooltip('Paste invite code'), findsOneWidget);

      await tester.tap(_key('watch-party-paste'));
      await _settle(tester);
      expect(_fieldText(tester, 'watch-party-code'), 'ABCD-EFGH');
      expect(find.text('Ready to join'), findsOneWidget);
      expect(backend.calls, isEmpty, reason: 'pasting does not join by itself');
    });

    testWidgets('Paste with no code on the clipboard says so', (tester) async {
      mockClipboard(tester, 'see you at 8');
      await pumpHub(tester);
      await tester.enterText(_key('watch-party-code'), 'ab');
      await tester.tap(_key('watch-party-paste'));
      await _settle(tester);
      expect(find.text('No invite code on the clipboard'), findsOneWidget);
      expect(_fieldText(tester, 'watch-party-code'), 'AB',
          reason: 'what was typed stays');
    });

    testWidgets(
        'Create and Join are side by side when there is room, '
        'stacked on a phone', (tester) async {
      await pumpHub(tester);
      expect(tester.getTopLeft(_key('watch-party-join')).dx,
          greaterThan(tester.getTopRight(_key('watch-party-create')).dx));
      expect(_key('watch-party-header'), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);

      await pumpHub(tester, size: const Size(360, 640));
      expect(tester.getTopLeft(_key('watch-party-join')).dy,
          greaterThan(tester.getBottomLeft(_key('watch-party-create')).dy));
      expect(tester.takeException(), isNull);
    });

    testWidgets('signed out, the destination leads to Account', (tester) async {
      backend.signedIn = false;
      var opened = 0;
      await pumpHub(tester, onOpenAccount: () => opened++);
      expect(find.text('Sign in to use Watch Party'), findsOneWidget);
      expect(_key('watch-party-create'), findsNothing);
      await tester.tap(_key('watch-party-open-account'));
      await _settle(tester);
      expect(opened, 1);

      // Without a way to Account (a page pushed on top) nothing is offered.
      await pumpHub(tester, embedded: false);
      expect(find.text('Sign in to use Watch Party'), findsOneWidget);
      expect(_key('watch-party-open-account'), findsNothing);
    });

    testWidgets('the host sees their role and where to start a title',
        (tester) async {
      backend.otherInRoom = false;
      await pumpHub(tester);
      await tester.tap(_key('watch-party-create'));
      await _settle(tester);

      expect(find.text('You are the host'), findsOneWidget);
      expect(find.textContaining('from Home or Search'), findsOneWidget);
      expect(find.textContaining('Go back'), findsNothing,
          reason: 'a destination has nothing to go back from');
      // The page pushed on top keeps its own wording.
      await pumpHub(tester, embedded: false);
      expect(find.textContaining('Go back, open any movie'), findsOneWidget);
      expect(_key('watch-party-role'), findsNothing);
      await finish(tester);
    });

    testWidgets('a guest sees their role', (tester) async {
      await pumpHub(tester, size: const Size(360, 780));
      await tester.enterText(_key('watch-party-code'), 'ABCDEFGH');
      await tester.ensureVisible(_key('watch-party-join'));
      await tester.pump();
      await tester.tap(_key('watch-party-join'));
      await _settle(tester);

      expect(find.text('You are a guest'), findsOneWidget);
      expect(tester.getTopLeft(_key('watch-party-header')).dy,
          lessThan(tester.getTopLeft(_key('watch-party-room-code')).dy),
          reason: 'the lobby opens at its top');
      expect(tester.takeException(), isNull);
      await finish(tester);
    });

    testWidgets('Android TV: the code field formats what the remote types',
        (tester) async {
      PlatformProfile.debugAndroidTvOverride = true;
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: shellTheme(),
        home: const WatchPartyScreen(),
      ));
      await _settle(tester);

      // Focus starts on Create room; Down reaches the code and OK types.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await _settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await _settle(tester);
      await tester.enterText(_key('watch-party-code'), 'abcd efgh');
      await _settle(tester);
      expect(_fieldText(tester, 'watch-party-code'), 'ABCD-EFGH');
      expect(find.text('Ready to join'), findsOneWidget);
    });

    group('room indicators', () {
      Future<void> openRoom(WidgetTester tester, {bool live = true}) async {
        var done = false;
        WatchPartyService.instance
            .create('Sam')
            .whenComplete(() => done = true)
            .ignore();
        for (var i = 0; i < 40 && !done; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(done, isTrue);
        if (live) backend.channel.setConnected(true);
        await _settle(tester);
      }

      Future<void> pumpAt(
        WidgetTester tester,
        Widget child, {
        double width = 360,
        double textScale = 1,
      }) async {
        tester.view.physicalSize = Size(width, 400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: shellTheme(),
          home: MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: Scaffold(
              body: Align(alignment: Alignment.bottomCenter, child: child),
            ),
          ),
        ));
        await _settle(tester);
      }

      testWidgets('the phone bar fits a narrow phone with large text',
          (tester) async {
        backend.extras.addAll([
          for (var i = 3; i <= 10; i++)
            WatchPartyParticipant(id: 'p-$i', name: 'Guest $i'),
        ]);
        await openRoom(tester);
        await pumpAt(tester, WatchPartyRoomBar(onOpen: () {}),
            width: 320, textScale: 1.3);
        expect(_key('watch-party-room-bar'), findsOneWidget);
        expect(find.text('Live · Host · 10 of 10 people'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await finish(tester);
      });

      testWidgets('the rail pill fits while reconnecting', (tester) async {
        await openRoom(tester);
        backend.offline = true;
        await tester.pump(const Duration(seconds: 16));
        await _settle(tester);
        await pumpAt(
          tester,
          WatchPartyRailIndicator(extended: true, onOpen: () {}),
          width: 226,
          textScale: 1.3,
        );
        expect(find.text('Reconnecting…'), findsOneWidget);
        expect(tester.takeException(), isNull);
        backend.offline = false;
        await finish(tester);
      });

      testWidgets('nothing is drawn while Watch Party is off, room or not',
          (tester) async {
        await openRoom(tester);
        WatchPartyFeature.debugOverride = false;
        var opened = 0;
        await pumpAt(
          tester,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              WatchPartyRailIndicator(extended: true, onOpen: () => opened++),
              WatchPartyRoomBar(onOpen: () => opened++),
              const WatchPartyNavBadge(focused: false),
              const WatchPartyNavCaption(focused: false),
            ],
          ),
        );
        expect(find.textContaining('ABCD'), findsNothing);
        expect(find.textContaining('Live'), findsNothing);
        expect(_key('watch-party-nav-badge'), findsNothing);
        WatchPartyFeature.debugOverride = true;
        await finish(tester);
      });

      testWidgets('hidden on the hub itself', (tester) async {
        await openRoom(tester);
        await pumpAt(
          tester,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              WatchPartyRailIndicator(
                  extended: true, onOpen: () {}, hidden: true),
              WatchPartyRoomBar(onOpen: () {}, hidden: true),
            ],
          ),
        );
        expect(_key('watch-party-rail-indicator'), findsNothing);
        expect(_key('watch-party-room-bar'), findsNothing);
        await finish(tester);
      });
    });
  });
}
