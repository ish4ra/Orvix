// "Sync now" has to say what happened to the AI Sinhala keys. It named only
// the debrid providers: with a Gemini key and nothing else in the account it
// said that nothing was saved there. When a key did not arrive, no page said
// so, and nobody could tell which side had lost it.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/secrets/ai_credential_sync.dart';
import 'package:orvix/ai_subtitles/ui/shared/ai_subtitle_v2_settings_controller.dart';
import 'package:orvix/screens/account_screen.dart';
import 'package:orvix/services/ai_translation_credentials_service.dart';
import 'package:orvix/services/orvix_account_service.dart';

import '../support/real_wiring.dart';
import '../support/tv_visual.dart';

const _key = 'made-up-gemini-key-0001';
const _groqKeyName = 'orvix.ai_subtitles.v2.provider.groq';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalInternet internet;
  late LocalOrvixCloud cloud;
  late TestDevice phone;
  late TestDevice tv;

  setUp(() async {
    internet = await LocalInternet.start();
    cloud = LocalOrvixCloud(internet);
    phone = TestDevice.phone();
    tv = TestDevice.tv();
    await tv.start();
    await tv.signIn();
    await phone.start();
    await phone.signIn();
  });

  Future<void> syncNowOnTv(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('tv-account-sync')));
    await tester.pump();
    await pumpUntilText(tester, 'Sync complete');
  }

  String messageOnTv(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('tv-account-message')))
      .data!;

  testWidgets('the TV names the key it got, and that it is up to date after',
      (tester) async {
    await addGeminiKeyInSettings(tester, _key);
    await pumpUntilText(tester, 'synced to your Orvix account');

    // Signed out of the sync at launch, so the button does the work.
    internet.offline.add(LocalOrvixCloud.host);
    await tester.runAsync(tv.start);
    internet.offline.clear();
    await showPage(tester, AccountScreen(onAuthChanged: () {}), tv: true);
    await tester.pump();

    await syncNowOnTv(tester);
    expect(messageOnTv(tester),
        endsWith('\nAI Sinhala: Gemini key copied to this device.'));
    expect(find.textContaining(_key), findsNothing);

    await syncNowOnTv(tester);
    expect(messageOnTv(tester), endsWith('\nAI Sinhala: Gemini key up to date.'));
  });

  testWidgets('the whole message fits on a TV', (tester) async {
    cloud.credentials = {
      AiTranslationCredentialsService.accountKey: _key,
      _groqKeyName: 'made-up-groq-key',
      'orvix.ai_subtitles.v2.provider_choice': '{"provider":"groq"}',
    };
    internet.offline.add(LocalOrvixCloud.host);
    await tester.runAsync(tv.start);
    internet.offline.clear();
    final realFont = await loadTvFonts();
    setTvCanvas(tester, tvCanvases['1080p']!);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
      home: Scaffold(body: AccountScreen(onAuthChanged: () {})),
    ));
    await tester.pump();

    await syncNowOnTv(tester);
    expect(
        messageOnTv(tester),
        endsWith('\nAI Sinhala: Gemini and Groq keys copied to this device. '
            'Engine V2 now translates with Groq.'));
    if (!realFont) return;
    final paragraph = tester.renderObject<RenderParagraph>(find.descendant(
        of: find.byKey(const ValueKey('tv-account-message')),
        matching: find.byType(RichText)));
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(paragraph.localToGlobal(Offset(0, paragraph.size.height)).dy,
        lessThanOrEqualTo(540));
  });

  testWidgets('an account that does not keep the key is named, not hidden',
      (tester) async {
    // Production's save function is not in this repository. If it only knew
    // the debrid names, this is what the app would see.
    cloud.keeps = (name) => !name.startsWith('orvix_ai_');
    await addGeminiKeyInSettings(tester, _key);
    await pumpUntilText(tester, 'It did not reach your Orvix account yet');

    await showPage(tester, AccountScreen(onAuthChanged: () {}));
    await pumpUntilText(tester, 'Sync now');
    await tester.tap(find.text('Sync now'));
    await pumpUntilText(
        tester,
        'AI Sinhala: Your account did not keep the Gemini key, so your other '
        'devices cannot get it.');

    // It is sent again as soon as the account can keep it.
    cloud.keeps = (_) => true;
    await tester.tap(find.text('Sync now'));
    await pumpUntilText(
        tester, 'AI Sinhala: Gemini key saved to your account.');
    expect(cloud.credentials,
        {AiTranslationCredentialsService.accountKey: _key});
  });

  test('a V2 key the account did not keep is not called synced either',
      () async {
    cloud.keeps = (name) => !name.startsWith('orvix.ai_subtitles');
    final settings = AiSubtitleV2SettingsController();
    addTearDown(settings.dispose);
    await settings.load();
    await settings.selectProvider('groq');
    await settings.saveKey('made-up-groq-key');
    expect(settings.message, isNot(contains('synced to your Orvix account')));

    cloud.keeps = (_) => true;
    await phone.start();
    expect(cloud.credentials.keys, {
      _groqKeyName,
      'orvix.ai_subtitles.v2.provider_choice',
    });
  });

  test('a key this device cannot save or read is named', () async {
    cloud.credentials = {_groqKeyName: 'made-up-groq-key'};
    final vault = _StuckVault();
    OrvixAccountService.aiSubtitleCredentialStore = vault;
    addTearDown(() => OrvixAccountService.aiSubtitleCredentialStore =
        KeyVaultCredentialStore());

    Future<String> aiLine() async {
      final result = await OrvixAccountService.mergeCloudIntoLocal();
      return result.providers!.describe().split('\n').last;
    }

    expect(await aiLine(),
        'AI Sinhala: Groq key could not be saved on this device.');
    vault.readable = false;
    expect(await aiLine(),
        'AI Sinhala: A key saved on this device could not be read.');
    expect(cloud.credentials, {_groqKeyName: 'made-up-groq-key'});
  });

  test('a credential sync that failed says so for the AI keys too', () {
    const result = OrvixSyncResult(
      credentials: OrvixSyncStatus.failed,
      state: OrvixSyncStatus.synced,
    );
    expect(result.problem, contains('AI Sinhala keys did not sync either.'));
  });
}

class _StuckVault implements AiSubtitleCredentialStore {
  bool readable = true;

  @override
  List<String> get keys => KeyVaultCredentialStore().keys;

  @override
  Future<Map<String, String>> readAll() async =>
      readable ? const {} : throw StateError('locked');

  @override
  Future<void> write(String key, String value) async =>
      throw StateError('full');
}
