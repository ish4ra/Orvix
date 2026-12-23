// The app shell keeps Settings alive while another page is open, and Settings
// read everything once, when it was first shown. After Sync now on the
// Account page it still said "Not set" for a key that had just arrived, until
// the app was restarted.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/screens/account_screen.dart';
import 'package:orvix/screens/settings_screen.dart';
import 'package:orvix/services/ai_translation_credentials_service.dart';
import 'package:orvix/services/orvix_account_service.dart';
import 'package:orvix/services/subtitle_preferences_service.dart';
import 'package:orvix/tv/tv_shell.dart';

import '../support/orvix_shell_harness.dart';
import '../support/real_wiring.dart';

const _key = 'made-up-gemini-key-0001';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalInternet internet;
  late LocalOrvixCloud cloud;

  setUp(() async {
    internet = await LocalInternet.start();
    cloud = LocalOrvixCloud(internet);
  });

  /// [device] signed in and started, before another device saved a Gemini key
  /// and chose Tamil subtitles.
  Future<void> startBehind(TestDevice device) async {
    await device.start();
    await device.signIn();
    cloud.credentials = {AiTranslationCredentialsService.accountKey: _key};
    cloud.userState = {
      'preferences': {'orvix_subtitle_preferred_language_v1': 'tam'},
    };
  }

  Finder tile(String key, String value) => find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.text(value),
      );

  testWidgets('on the TV, Settings shows what Sync now brought', (tester) async {
    await tester.runAsync(() => startBehind(TestDevice.tv()));
    await pumpOrvixShell(tester, size: const Size(1920, 1080), ratio: 2);

    Future<void> open(String destination) async {
      final shell = tester.state<TvShellState>(find.byType(TvShell));
      shell.focusNavigation();
      await settleShell(tester);
      final labels = [
        for (final d in tester.widget<TvShell>(find.byType(TvShell)).destinations)
          d.label,
      ];
      final from =
          tester.widget<TvShell>(find.byType(TvShell)).selectedIndex;
      final to = labels.indexOf(destination);
      for (var i = from; i != to; i += (to - from).sign) {
        await tester.sendKeyEvent(to > from
            ? LogicalKeyboardKey.arrowDown
            : LogicalKeyboardKey.arrowUp);
        await settleShell(tester);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settleShell(tester);
      await pumpFor(tester);
    }

    await open('Settings');
    expect(tile('tv-settings-gemini', 'Not set'), findsOneWidget);

    await open('Account');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await pumpUntilText(tester, 'Sync complete');

    await open('Settings');
    expect(tile('tv-settings-gemini', 'Configured'), findsOneWidget);
    await unmountOrvixShell(tester);
  });

  testWidgets('on a phone or computer too', (tester) async {
    await tester.runAsync(() => startBehind(TestDevice.phone()));
    // Both pages at once, as the shell keeps them.
    await showPage(
      tester,
      Column(children: [
        const Expanded(flex: 3, child: SettingsScreen()),
        Expanded(child: AccountScreen(onAuthChanged: () {})),
      ]),
    );
    await pumpUntilText(tester, 'Add key');

    await tester.tap(find.text('Sync now'));
    await pumpUntilText(tester, 'Sync complete');
    await pumpFor(tester, rounds: 5);
    expect(find.text('Add key'), findsNothing);
    expect(find.text('Tamil'), findsWidgets);
  });

  testWidgets('a change made on the page stays when a sync comes in',
      (tester) async {
    await tester.runAsync(() => startBehind(TestDevice.tv()));
    await showPage(tester, const SettingsScreen(), tv: true);
    await pumpFor(tester, rounds: 5);
    await tester.tap(find.byKey(const ValueKey('tv-settings-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hindi').last);
    await tester.pumpAndSettle();
    expect(tile('tv-settings-language', 'Hindi'), findsOneWidget);

    await tester.runAsync(OrvixAccountService.mergeCloudIntoLocal);
    await pumpFor(tester, rounds: 5);
    expect(tile('tv-settings-gemini', 'Configured'), findsOneWidget);
    expect(tile('tv-settings-language', 'Hindi'), findsOneWidget);
    expect(await tester.runAsync(SubtitlePreferencesService.preferredLanguage),
        'hin');
  });
}
