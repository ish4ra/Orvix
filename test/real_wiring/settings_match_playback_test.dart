// Engine V2's settings pages have to describe what a video would do.
//
// Playback also uses the Gemini key of the main Settings page, and moves to
// the user's own key when Orvix Managed cannot translate. The pages looked at
// V2's own key store only: they said "No key saved" and failed the test for
// a key that worked, and told the user to check an endpoint and model that
// Orvix Managed does not have.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/ui/desktop/ai_subtitle_v2_desktop_settings.dart';
import 'package:orvix/ai_subtitles/ui/phone/ai_subtitle_v2_phone_settings.dart';
import 'package:orvix/ai_subtitles/ui/tv/ai_subtitle_v2_tv_settings.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:orvix/services/ai_translation_credentials_service.dart';

import '../support/local_ai_hosts.dart';
import '../support/real_wiring.dart';

const _key = 'made-up-gemini-key-0001';
const _notSetUp = 'Orvix Managed is not set up on the server yet.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalInternet internet;
  late LocalOrvixCloud cloud;
  late LocalGemini gemini;

  setUp(() async {
    internet = await LocalInternet.start();
    cloud = LocalOrvixCloud(internet);
    gemini = LocalGemini(internet, key: _key);
  });

  Finder row(String key, String text) => find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.text(text),
      );

  Future<void> openTvPage(WidgetTester tester) async {
    await showPage(tester, const AiSubtitleV2TvSettings(), tv: true);
    await pumpUntilText(tester, 'Provider');
    await pumpFor(tester, rounds: 5);
  }

  /// Presses Test Connection and returns what its row says.
  Future<String> testOnTv(WidgetTester tester) async {
    final test = find.byKey(const ValueKey('ai-v2-tv-test'));
    await tester.tap(test);
    await tester.pump();
    await pumpUntil(
      tester,
      () => row('ai-v2-tv-test', 'Testing…').evaluate().isEmpty,
      reason: 'the connection test finished',
    );
    return tester
        .widgetList<Text>(find.descendant(of: test, matching: find.byType(Text)))
        .map((text) => text.data)
        .skip(1)
        .join(' | ');
  }

  group('Orvix Managed', () {
    final servers = {
      'V2 has no quota storage': () => cloud.managedWithoutQuotaStorage(),
      'only the older function is there': () => cloud.managedWithoutV2(),
      'the function is not there': () {},
    };
    for (final MapEntry(key: state, value: deploy) in servers.entries) {
      testWidgets('$state: the test names it, and the key that helps',
          (tester) async {
        deploy();
        await tester.runAsync(() async {
          await TestDevice.tv().start();
          await TestDevice.tv().signIn();
        });
        await openTvPage(tester);
        expect(row('ai-v2-tv-key', 'Not needed'), findsOneWidget);
        expect(await testOnTv(tester), '$_notSetUp | Failed');
        expect(gemini.requests, isEmpty);

        // The key saved on the phone arrives with the page's own button.
        cloud.credentials = {AiTranslationCredentialsService.accountKey: _key};
        await tester.tap(find.byKey(const ValueKey('ai-v2-tv-sync')));
        await pumpUntilText(tester, 'Key synced from your Orvix account.');
        expect(row('ai-v2-tv-key', 'Backup'), findsOneWidget);
        expect(
          await testOnTv(tester),
          matches(RegExp('^${RegExp.escape(_notSetUp)} Your own Gemini key '
              r'works and is used instead\. \| \d+ ms$')),
        );

        // One that Google does not accept is not called working.
        gemini.key = 'another-key';
        expect(
          await testOnTv(tester),
          '$_notSetUp Your own Gemini key does not work either: '
          'The key is missing or was not accepted. | Failed',
        );
      });
    }

    testWidgets('a refused sign-in is not called a missing one', (tester) async {
      cloud.functions['translate-subtitle-si'] = (request, response) =>
          replyJson(response, {'error': 'auth_required'}, status: 401);
      await tester.runAsync(TestDevice.tv().start);
      await openTvPage(tester);
      expect(await testOnTv(tester),
          'Sign in to your Orvix account to use Orvix Managed. | Failed');

      await tester.runAsync(TestDevice.tv().signIn);
      expect(
          await testOnTv(tester),
          'Orvix did not accept your sign-in. Sign out on the Account page '
          'and sign in again. | Failed');
    });

    testWidgets('working, it is not described as replaced', (tester) async {
      cloud
        ..credentials = {AiTranslationCredentialsService.accountKey: _key}
        ..functions['translate-subtitle-si'] =
            (request, response) => replyJson(response, {'ok': true});
      await tester.runAsync(() async {
        await TestDevice.tv().start();
        await TestDevice.tv().signIn();
      });
      await openTvPage(tester);
      expect(
          await testOnTv(tester),
          matches(RegExp(
              r'^Checks the provider with the saved settings\. \| \d+ ms$')));
      expect(gemini.requests, isEmpty);
    });
  });

  group('direct Gemini with the key of the main Settings page', () {
    const note = 'Uses the Gemini translation key from Settings.';

    Future<void> start(WidgetTester tester, TestDevice device) =>
        tester.runAsync(() async {
          await device.start();
          await AiTranslationCredentialsService.setGeminiApiKey(_key);
          await V2EnginePreferences().saveProvider(providerId: 'gemini');
        });

    testWidgets('counts as saved and passes the test on a TV', (tester) async {
      await start(tester, TestDevice.tv());
      await openTvPage(tester);
      expect(row('ai-v2-tv-key', 'Saved'), findsOneWidget);
      expect(row('ai-v2-tv-key', note), findsOneWidget);
      expect(await testOnTv(tester), endsWith(' ms'));
      expect(gemini.requests.single.headers['x-goog-api-key'], _key);
    });

    for (final (surface, page) in const [
      ('phone', AiSubtitleV2PhoneSettings()),
      ('desktop', AiSubtitleV2DesktopSettings()),
    ]) {
      testWidgets('and on a $surface', (tester) async {
        await start(tester, TestDevice.phone());
        await showPage(tester, page);
        await pumpUntilText(tester, note);
        // It is not V2's own key, so there is nothing to remove here.
        expect(find.byKey(const ValueKey('ai-v2-remove-key')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('ai-v2-test')));
        await pumpUntilText(tester, 'Connected ·');
        expect(gemini.requests.single.headers['x-goog-api-key'], _key);
      });
    }

    testWidgets('a key saved for V2 comes first', (tester) async {
      await start(tester, TestDevice.phone());
      await showPage(tester, const AiSubtitleV2PhoneSettings());
      await pumpUntilText(tester, note);
      gemini.key = 'made-up-v2-key';
      await tester.enterText(
          find.byKey(const ValueKey('ai-v2-key-field')), gemini.key);
      await tester.tap(find.byKey(const ValueKey('ai-v2-save-key')));
      await pumpUntilText(tester, 'Key saved on this device');
      expect(find.text(note), findsNothing);
      await tester.tap(find.byKey(const ValueKey('ai-v2-test')));
      await pumpUntilText(tester, 'Connected ·');

      // Removing it leaves the other one in use, and says so.
      await tester.tap(find.byKey(const ValueKey('ai-v2-remove-key')));
      await pumpUntilText(tester, note);
    });
  });
}
