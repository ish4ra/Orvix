// The owner's report on v0.7.10-beta.6: a Gemini key added on a phone that is
// signed in to Orvix never reached the TV after "Sync now". The key of the
// main Settings page was stored on the phone only; no sync knew it.
//
// Two devices, the real Settings and Account pages, the real account service
// and Supabase client, over real HTTP to a local Orvix project.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/secrets/ai_credential_sync.dart';
import 'package:orvix/ai_subtitles/ui/shared/ai_subtitle_v2_settings_controller.dart';
import 'package:orvix/screens/account_screen.dart';
import 'package:orvix/screens/settings_screen.dart';
import 'package:orvix/services/ai_translation_credentials_service.dart';
import 'package:orvix/services/orvix_account_service.dart';

import '../support/real_wiring.dart';

const _key = 'made-up-gemini-key-0001';
const _keyName = AiTranslationCredentialsService.accountKey;
const _debridName = 'orvix_torbox_api_token_v1';
const _debridToken = 'made-up-torbox-token';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalInternet internet;
  late LocalOrvixCloud cloud;
  late TestDevice phone;
  late TestDevice tv;

  setUp(() async {
    internet = await LocalInternet.start();
    cloud = LocalOrvixCloud(internet)
      ..credentials = {_debridName: _debridToken};
    phone = TestDevice.phone();
    tv = TestDevice.tv();
    await tv.start();
    await tv.signIn();
    await phone.start();
    await phone.signIn();
  });

  testWidgets('a key added in Settings on the phone reaches the TV with Sync now',
      (tester) async {
    await addGeminiKeyInSettings(tester, _key);
    await pumpUntilText(
        tester, 'Gemini API key saved and synced to your Orvix account.');
    expect(cloud.credentials, {_debridName: _debridToken, _keyName: _key});

    await tester.runAsync(tv.start);
    await showPage(tester, AccountScreen(onAuthChanged: () {}), tv: true);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tv-account-sync')));
    await pumpUntilText(tester, 'Sync complete');
    expect(await tester.runAsync(AiTranslationCredentialsService.geminiApiKey),
        _key);

    // What the owner looks at on the TV.
    await showPage(tester, const SettingsScreen(), tv: true);
    await pumpFor(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tv-settings-gemini')),
        matching: find.text('Configured'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a key saved for Engine V2 on the phone shows on the TV as that',
      (tester) async {
    await tester.runAsync(() async {
      final settings = AiSubtitleV2SettingsController();
      await settings.load();
      await settings.selectProvider('gemini');
      await settings.saveKey(_key);
      expect(settings.message, 'Key saved and synced to your Orvix account.');
      settings.dispose();
      await tv.start();
    });
    await showPage(tester, const SettingsScreen(), tv: true);
    await pumpFor(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tv-settings-gemini')),
        matching: find.text('Engine V2 only'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the key keeps its own account entry, apart from the V2 keys',
      (tester) async {
    await addGeminiKeyInSettings(tester, _key);
    await pumpUntilText(tester, 'synced to your Orvix account');
    // The current engine sends this key to Orvix, a V2 key goes to Google
    // only, so neither may end up in the other's place.
    for (final slot in AiSubtitleKeySlots.synced) {
      expect(cloud.credentials,
          isNot(contains(AiSubtitleKeySlots.accountKey(slot))));
    }
  });

  testWidgets('removing it in Settings removes it from the account',
      (tester) async {
    await addGeminiKeyInSettings(tester, _key);
    await pumpUntilText(tester, 'synced to your Orvix account');
    ScaffoldMessenger.of(tester.element(find.byType(SettingsScreen)))
        .clearSnackBars();
    await tester.tap(find.text('Remove'));
    await pumpUntilText(tester,
        'Gemini API key removed from this device and your Orvix account.');
    expect(cloud.credentials, {_debridName: _debridToken});

    // The next sync does not bring it back.
    await tester.runAsync(OrvixAccountService.syncCredentialsIfSignedIn);
    expect(cloud.credentials, {_debridName: _debridToken});
    expect(await tester.runAsync(AiTranslationCredentialsService.geminiApiKey),
        isNull);
  });

  testWidgets('an offline save says so, and the next sync delivers the key',
      (tester) async {
    internet.offline.add(LocalOrvixCloud.host);
    await addGeminiKeyInSettings(tester, _key);
    await pumpUntilText(tester, 'It did not reach your Orvix account yet');
    expect(cloud.credentials, {_debridName: _debridToken});

    internet.offline.clear();
    await tester.runAsync(OrvixAccountService.syncCredentialsIfSignedIn);
    expect(cloud.credentials, {_debridName: _debridToken, _keyName: _key});
  });

  test('signed out, the key stays on the device', () async {
    await OrvixAccountService.signOut();
    await AiTranslationCredentialsService.setGeminiApiKey(_key);
    expect(await OrvixAccountService.aiTranslationKeySaved(),
        ProviderCredentialSyncResult.localOnly);
    expect(cloud.credentials, {_debridName: _debridToken});
  });

  test('an unreadable V2 vault does not hold back the Settings key', () async {
    OrvixAccountService.aiSubtitleCredentialStore = _LockedVault();
    addTearDown(() => OrvixAccountService.aiSubtitleCredentialStore =
        KeyVaultCredentialStore());
    await AiTranslationCredentialsService.setGeminiApiKey(_key);
    expect(await OrvixAccountService.aiTranslationKeySaved(),
        ProviderCredentialSyncResult.synced);
    expect(cloud.credentials, {_debridName: _debridToken, _keyName: _key});
  });
}

class _LockedVault implements AiSubtitleCredentialStore {
  @override
  List<String> get keys => KeyVaultCredentialStore().keys;

  @override
  Future<Map<String, String>> readAll() async => throw StateError('locked');

  @override
  Future<void> write(String key, String value) async =>
      throw StateError('locked');
}
