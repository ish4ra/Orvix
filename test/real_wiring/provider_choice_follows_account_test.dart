// Engine V2's provider has to follow the account together with its key.
//
// It used to travel with the app preferences, which only fill in what a
// device does not have yet: a TV on which any V2 setting had been changed
// kept Orvix Managed, got a Groq key it never used, and showed no Sinhala.
// The same channel handed "a model on this computer" to other devices.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/secrets/provider_choice_store.dart';
import 'package:orvix/ai_subtitles/ui/desktop/ai_subtitle_v2_desktop_settings.dart';
import 'package:orvix/ai_subtitles/ui/phone/ai_subtitle_v2_phone_settings.dart';
import 'package:orvix/ai_subtitles/ui/shared/ai_subtitle_v2_settings_controller.dart';
import 'package:orvix/ai_subtitles/ui/tv/ai_subtitle_v2_tv_settings.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:orvix/screens/account_screen.dart';
import 'package:orvix/services/orvix_account_service.dart';

import '../support/local_ai_hosts.dart';
import '../support/real_wiring.dart';
import '../support/tv_playback.dart';

const _groqKey = 'made-up-groq-key-0001';
const _groqKeyName = 'orvix.ai_subtitles.v2.provider.groq';
const _choiceName = ProviderChoiceStore.accountKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalInternet internet;
  late LocalOrvixCloud cloud;
  late TestDevice phone;
  late TestDevice tv;

  setUp(() async {
    internet = await LocalInternet.start();
    cloud = LocalOrvixCloud(internet)..subtitleHosts();
    phone = TestDevice.phone();
    tv = TestDevice.tv();
  });

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await pumpFor(tester, rounds: 5);
  }

  Finder tvTile(String key, String value) => find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.text(value),
      );

  playbackTest('a provider set up on the phone translates on the TV',
      (tester) async {
    cloud.managedWithoutQuotaStorage();
    LocalOpenSubtitles(internet, srt: englishSrt(cues: 100));
    final groq = LocalChatCompletions(internet, 'api.groq.com', key: _groqKey);
    final playback = TvPlayback(internet);

    // The TV was used first: V2 on, and one unrelated V2 setting changed.
    await tester.runAsync(() async {
      await tv.start();
      await tv.signIn();
      await TvPlayback.turnOnAiSinhalaV2();
    });
    await showPage(tester, const AiSubtitleV2TvSettings(), tv: true);
    await pumpUntilText(tester, 'Orvix Managed');
    await tap(tester, 'ai-v2-tv-dual');

    // The phone chooses Groq and saves its key.
    await tester.runAsync(() async {
      await phone.start();
      await phone.signIn();
    });
    await showPage(tester, const AiSubtitleV2PhoneSettings());
    await pumpUntilText(tester, 'Orvix Managed');
    await tap(tester, 'ai-v2-provider-groq');
    await tester.enterText(
        find.byKey(const ValueKey('ai-v2-key-field')), _groqKey);
    await tap(tester, 'ai-v2-save-key');
    await pumpUntilText(tester, 'Key saved and synced to your Orvix account.');
    expect(cloud.credentials[_groqKeyName], _groqKey);

    // On the way to the Account page the TV uploads its own preferences.
    await tester.runAsync(() async {
      await tv.start();
      await OrvixAccountService.pushLocalStateIfSignedIn();
    });
    await showPage(tester, AccountScreen(onAuthChanged: () {}), tv: true);
    await tester.pump();
    await tap(tester, 'tv-account-sync');
    await pumpUntilText(tester, 'Sync complete');

    await showPage(tester, const AiSubtitleV2TvSettings(), tv: true);
    await pumpFor(tester);
    expect(tvTile('ai-v2-tv-provider', 'Groq'), findsOneWidget);
    expect(tvTile('ai-v2-tv-key', 'Saved'), findsOneWidget);
    // Its own unrelated setting is still there.
    expect((await tester.runAsync(V2EnginePreferences().load))!.dualSubtitles,
        isTrue);

    await playback.open(tester);
    await pumpUntilText(tester, sinhalaFor(1), rounds: 600);
    expect(groq.requests, isNotEmpty);
  });

  testWidgets('an open V2 page on the TV shows what the sync brought',
      (tester) async {
    cloud.credentials = {
      _groqKeyName: _groqKey,
      _choiceName: '{"provider":"groq","model":"llama-3.1-8b-instant"}',
    };
    await tester.runAsync(tv.start);
    await showPage(tester, const AiSubtitleV2TvSettings(), tv: true);
    await pumpUntilText(tester, 'Orvix Managed');
    await tester.runAsync(tv.signIn);
    await pumpFor(tester);
    expect(tvTile('ai-v2-tv-provider', 'Groq'), findsOneWidget);
    // A later change on this page keeps the model from the account.
    await tap(tester, 'ai-v2-tv-dual');
    final settings = await tester.runAsync(V2EnginePreferences().load);
    expect(settings!.providerId, 'groq');
    expect(settings.model, 'llama-3.1-8b-instant');
  });

  for (final (surface, page) in const [
    ('phone', AiSubtitleV2PhoneSettings()),
    ('desktop', AiSubtitleV2DesktopSettings()),
  ]) {
    testWidgets('an open $surface page shows the endpoint a sync brought',
        (tester) async {
      await tester.runAsync(() async {
        await phone.start();
        await phone.signIn();
        await V2EnginePreferences().saveProvider(
          providerId: 'custom',
          model: 'model-a',
          endpoint: 'https://a.example.com/v1',
        );
        await OrvixAccountService.aiSubtitleProviderChanged();
      });
      await showPage(tester, page);
      await pumpUntilText(tester, 'https://a.example.com/v1');

      // Changed on another device; saving a key here syncs.
      cloud.credentials[_choiceName] = '{"provider":"custom",'
          '"model":"model-b","endpoint":"https://b.example.com/v1"}';
      await tester.enterText(
          find.byKey(const ValueKey('ai-v2-key-field')), 'made-up-key');
      await tap(tester, 'ai-v2-save-key');
      await pumpUntilText(tester, 'synced to your Orvix account');
      expect(find.text('https://b.example.com/v1'), findsOneWidget);
      expect(find.text('model-b'), findsOneWidget);
    });
  }

  group('one account, several devices', () {
    Future<AiSubtitleV2SettingsController> settingsOf(TestDevice device) async {
      await device.start();
      final controller = AiSubtitleV2SettingsController();
      addTearDown(controller.dispose);
      await controller.load();
      return controller;
    }

    Map<String, dynamic>? choice() {
      final stored = cloud.credentials[_choiceName];
      return stored == null ? null : jsonDecode(stored) as Map<String, dynamic>;
    }

    setUp(() async {
      await tv.start();
      await tv.signIn();
      await phone.start();
      await phone.signIn();
    });

    test('the last provider chosen wins, on every device', () async {
      await (await settingsOf(phone)).selectProvider('gemini');
      expect(choice(), {'provider': 'gemini'});

      final onTv = await settingsOf(tv);
      expect(onTv.providerId, 'gemini');
      await onTv.selectProvider('groq');
      expect(choice(), {'provider': 'groq'});

      expect((await settingsOf(phone)).providerId, 'groq');
    });

    test('a custom endpoint and its model travel together', () async {
      final onPhone = await settingsOf(phone);
      await onPhone.selectProvider('custom');
      // Nothing to share before there is an endpoint.
      expect(choice(), isNull);
      await onPhone.setEndpointAndModel(
          endpoint: 'http://192.168.1.20:11434/v1/', model: 'gemma3:27b');

      final onTv = await settingsOf(tv);
      expect(onTv.providerId, 'custom');
      expect(onTv.settings.endpoint, 'http://192.168.1.20:11434/v1');
      expect(onTv.settings.model, 'gemma3:27b');
    });

    test('going back to Orvix Managed takes the choice out of the account',
        () async {
      await (await settingsOf(phone)).selectProvider('gemini');
      await (await settingsOf(phone)).selectProvider('orvix');
      expect(choice(), isNull);
      // It is not brought back by the next sync.
      expect((await settingsOf(phone)).providerId, 'orvix');
      // The TV never chose anything.
      expect((await settingsOf(tv)).providerId, 'orvix');
    });

    test('a model on this computer stays there, and is not replaced', () async {
      await (await settingsOf(phone)).selectProvider('gemini');

      final computer = TestDevice.phone();
      await computer.start();
      await computer.signIn();
      final onComputer = await settingsOf(computer);
      expect(onComputer.providerId, 'gemini');
      await onComputer.selectProvider('ollama');
      await onComputer.setEndpointAndModel(model: 'gemma3');
      await OrvixAccountService.pushLocalStateIfSignedIn();
      expect(choice(), {'provider': 'gemini'});

      // Every start syncs; the computer keeps its own model.
      expect((await settingsOf(computer)).providerId, 'ollama');
      expect((await settingsOf(tv)).providerId, 'gemini');

      final fresh = TestDevice.tv();
      await fresh.start();
      await fresh.signIn();
      expect((await settingsOf(fresh)).providerId, 'gemini');
    });

    test('a custom endpoint on this computer stays there too', () async {
      final onPhone = await settingsOf(phone);
      await onPhone.selectProvider('custom');
      await onPhone.setEndpointAndModel(
          endpoint: 'http://localhost:1234/v1', model: 'gemma3');
      expect(choice(), isNull);
      expect((await settingsOf(tv)).providerId, 'orvix');
    });

    test('what v0.7.10-beta.6 left in the app preferences is not applied',
        () async {
      cloud.userState = {
        'preferences': {
          V2EnginePreferences.providerKey: 'ollama',
          V2EnginePreferences.modelKey: 'gemma3',
          V2EnginePreferences.dualSubtitlesKey: true,
        },
      };
      final onTv = await settingsOf(tv);
      expect(onTv.providerId, 'orvix');
      expect(onTv.settings.model, isNull);
      // The other V2 settings still arrive that way.
      expect(onTv.settings.dualSubtitles, isTrue);
      expect(cloud.preferences.keys,
          isNot(contains(V2EnginePreferences.providerKey)));
    });

    test('a provider this version cannot use is left alone', () async {
      for (final unusable in [
        '{"provider":"from-a-later-version"}',
        '{"provider":"ollama","model":"gemma3"}',
        '{"provider":"custom","endpoint":"http://example.com/v1"}',
        '{"provider":"custom","model":"no-endpoint"}',
        '["not","a","choice"]',
        'not json',
      ]) {
        cloud.credentials = {_choiceName: unusable};
        final onTv = await settingsOf(tv);
        expect(onTv.providerId, 'orvix', reason: unusable);
        expect(cloud.credentials, {_choiceName: unusable});
      }
    });
  });
}
