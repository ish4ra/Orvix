// Finding out on a real TV which stage of AI Sinhala V2 failed: the player's
// "Playback info" and the report it copies name the transcript, the
// translation service and the error, and nothing private.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/services/ai_translation_credentials_service.dart';

import '../support/local_ai_hosts.dart';
import '../support/real_wiring.dart';
import '../support/tv_playback.dart';

const _key = 'made-up-gemini-key-0001';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalInternet internet;
  late LocalOrvixCloud cloud;
  late LocalOpenSubtitles openSubtitles;
  late TvPlayback playback;

  setUp(() async {
    internet = await LocalInternet.start();
    cloud = LocalOrvixCloud(internet)..subtitleHosts();
    openSubtitles = LocalOpenSubtitles(internet, srt: englishSrt(cues: 100));
    LocalGemini(internet, key: _key);
    playback = TvPlayback(internet);
  });

  Future<void> start(WidgetTester tester, {bool withKey = false}) =>
      tester.runAsync(() async {
        await TestDevice.tv().start();
        await TestDevice.tv().signIn();
        if (withKey)
          await AiTranslationCredentialsService.setGeminiApiKey(_key);
        await TvPlayback.turnOnAiSinhalaV2();
      });

  /// Opens Playback info the way a viewer does and returns its rows.
  Future<Map<String, String>> openInfo(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await pumpFor(tester, rounds: 15);
    await tester.tap(find.bySemanticsLabel('Player settings'));
    await pumpFor(tester, rounds: 15);
    await tester.tap(find.text('Playback info'));
    await pumpUntilText(tester, 'Copy playback report');
    final texts =
        tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList();
    return {
      for (var i = 0; i + 1 < texts.length; i++)
        if ('${texts[i]}'.startsWith('AI ')) '${texts[i]}': '${texts[i + 1]}',
    };
  }

  Future<String> copyReport(WidgetTester tester) async {
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.tap(find.text('Copy playback report'));
    await pumpUntil(tester, () => copied != null, reason: 'it was copied');
    return copied!;
  }

  void expectNothingPrivate(String report) {
    for (final private in [
      _key,
      LocalOrvixCloud.host,
      LocalOrvixCloud.email,
      'cdn.example.org',
      'strem.io',
      'This is what they say',
      'eyJ',
    ]) {
      expect(report, isNot(contains(private)));
    }
  }

  playbackTest('Orvix Managed is not set up and there is no key',
      (tester) async {
    cloud.managedWithoutQuotaStorage();
    await start(tester);
    await playback.open(tester);
    await pumpUntilText(tester, 'add your own AI key', rounds: 600);
    expect(await openInfo(tester), {
      'AI Sinhala': 'trouble (config), 0 of 100 lines',
      'AI transcript': 'Online subtitle, timing not checked',
      'AI translator': 'Orvix Managed',
      'AI problem': 'transient, HTTP 503, quota_unavailable',
    });
    final report = await copyReport(tester);
    expect(report, contains('translator=Orvix Managed'));
    expect(report, contains('problem=transient, HTTP 503, quota_unavailable'));
    expectNothingPrivate(report);
  });

  playbackTest('the own key works instead of Orvix Managed', (tester) async {
    cloud.managedWithoutQuotaStorage();
    await start(tester, withKey: true);
    await playback.open(tester);
    await pumpUntilText(tester, sinhalaFor(1), rounds: 600);
    final info = await openInfo(tester);
    expect(info['AI Sinhala'],
        matches(RegExp(r'^translating, \d+ of 100 lines$')));
    expect(
        info['AI translator'],
        'Google Gemini (your key), because Orvix Managed failed: '
        'transient, HTTP 503, quota_unavailable');
    expect(info.keys, isNot(contains('AI problem')));
    expectNothingPrivate(await copyReport(tester));
  });

  playbackTest('Google refuses the key', (tester) async {
    await start(tester, withKey: true);
    LocalGemini(internet, key: 'another-key');
    await playback.open(tester);
    await pumpUntilText(tester, 'check your AI key', rounds: 600);
    final info = await openInfo(tester);
    expect(info['AI translator'], startsWith('Google Gemini (your key)'));
    expect(info['AI problem'], startsWith('auth, HTTP 400'));
    expectNothingPrivate(await copyReport(tester));
  });

  playbackTest('there are no English lines', (tester) async {
    openSubtitles.srt = null;
    await start(tester, withKey: true);
    await playback.open(tester);
    await pumpUntilText(tester, 'no English subtitles found', rounds: 600);
    final info = await openInfo(tester);
    expect(info['AI Sinhala'], 'no English lines found');
    expect(info['AI transcript'], contains('addon: no online transcript'));
    expect(info['AI transcript'], contains('embedded: '));
    expect(info['AI translator'], 'None yet');
    expect(await copyReport(tester), contains('addon: no online transcript'));
  });
}
