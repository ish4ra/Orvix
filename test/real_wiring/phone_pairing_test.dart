// "Pair via Phone QR", from the phone's browser to Sinhala on the TV.
//
// Real: the TV's settings page, the pairing server and the page it serves,
// the key store, the account sync and playback. The test only picks the
// address, because the computer it runs on may have no home network.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/secrets/ai_credential_sync.dart';
import 'package:orvix/ai_subtitles/secrets/lan_key_pairing_server.dart';
import 'package:orvix/ai_subtitles/ui/shared/ai_subtitle_v2_settings_controller.dart';
import 'package:orvix/ai_subtitles/ui/tv/ai_subtitle_v2_tv_settings.dart';

import '../support/local_ai_hosts.dart';
import '../support/real_wiring.dart';
import '../support/tv_playback.dart';

const _key = 'made-up-gemini-key-0001';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalInternet internet;
  late LocalOrvixCloud cloud;

  setUp(() async {
    internet = await LocalInternet.start();
    cloud = LocalOrvixCloud(internet)..subtitleHosts();
    LocalGemini(internet, key: _key);
  });

  String shown(String key) => (find
          .descendant(
              of: find.byKey(ValueKey(key)), matching: find.byType(Text))
          .evaluate()
          .followedBy(find.byKey(ValueKey(key)).evaluate())
          .map((element) => element.widget)
          .whereType<Text>()
          .first)
      .data!;

  /// Starts pairing on the TV and returns the address it shows.
  Future<Uri> startPairing(WidgetTester tester) async {
    await showPage(
      tester,
      AiSubtitleV2TvSettings(
        controller: AiSubtitleV2SettingsController(
          pairingServer: (onPaired) => LanKeyPairingServer(
            onPaired: onPaired,
            address: () async => InternetAddress.loopbackIPv4,
          ),
        ),
      ),
      tv: true,
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ai-v2-tv-pair')));
    await pumpUntilText(tester, 'http://');
    return Uri.parse(tester.widget<Text>(find.textContaining('http://')).data!);
  }

  /// Opens [address] on the phone, then sends the page's own form with the
  /// PIN from the TV. Returns the form page.
  Future<String> pairFromPhone(WidgetTester tester, Uri address) async {
    final pin = shown('ai-v2-tv-pair-pin');
    Future<(String, String)> browse() async {
      final browser = HttpClient();
      Future<String> read(HttpClientRequest request) async =>
          (await request.close()).transform(utf8.decoder).join();
      final page = await read(await browser.getUrl(address));
      final form = await browser.postUrl(address);
      form.headers.contentType =
          ContentType('application', 'x-www-form-urlencoded');
      form.write(Uri(queryParameters: {
        'pin': pin,
        'provider': 'gemini',
        'key': _key,
        'endpoint': '',
        'model': '',
      }).query);
      final answer = await read(form);
      browser.close();
      return (page, answer);
    }

    // The phone is another device: it does not run on the TV's test clock.
    (String, String)? pages;
    unawaited(Zone.root.run(browse).then((value) => pages = value));
    await pumpUntil(tester, () => pages != null, reason: 'the phone is done');
    final (page, answer) = pages!;
    expect(answer, contains('Paired'));
    return page;
  }

  playbackTest(
      'the key reaches the account and playback, and both screens say so',
      (tester) async {
    LocalOpenSubtitles(internet, srt: englishSrt(cues: 100));
    final playback = TvPlayback(internet);
    final tv = TestDevice.tv();
    await tester.runAsync(() async {
      await tv.start();
      await tv.signIn();
      await TvPlayback.turnOnAiSinhalaV2();
    });

    final page = await pairFromPhone(tester, await startPairing(tester));
    expect(page, contains('your Orvix account'));
    expect(page, isNot(contains('Nothing passes through Orvix')));

    await pumpUntilText(tester, 'synced to your Orvix account');
    expect(
        cloud.credentials[
            AiSubtitleKeySlots.accountKey(AiSubtitleKeySlots.gemini)],
        _key);
    expect(tv.keychain.values, contains(_key));

    await playback.open(tester);
    await pumpUntilText(tester, sinhalaFor(1), rounds: 600);
  });

  playbackTest('pairing and playback need nothing from the Orvix cloud',
      (tester) async {
    LocalOpenSubtitles(internet, srt: englishSrt(cues: 100));
    final playback = TvPlayback(internet);
    final tv = TestDevice.tv();
    await tester.runAsync(() async {
      await tv.start();
      await tv.signIn();
      await TvPlayback.turnOnAiSinhalaV2();
    });
    internet.offline.add(LocalOrvixCloud.host);

    await pairFromPhone(tester, await startPairing(tester));
    await pumpUntilText(tester, 'Key received from your phone.');
    expect(tv.keychain.values, contains(_key));

    await playback.open(tester);
    await pumpUntilText(tester, sinhalaFor(1), rounds: 600);
    expect(cloud.credentials, isEmpty);
  });

  testWidgets('an account that does not keep the key does not matter here',
      (tester) async {
    cloud.keeps = (name) => !name.startsWith('orvix.ai_subtitles');
    final tv = TestDevice.tv();
    await tester.runAsync(() async {
      await tv.start();
      await tv.signIn();
    });
    await pairFromPhone(tester, await startPairing(tester));
    await pumpUntilText(tester, 'Key received from your phone.');
    await pumpFor(tester);
    expect(tv.keychain.values, contains(_key));
    expect(find.textContaining('did not keep'), findsNothing);
  });

  testWidgets('a TV without an account keeps the key to itself',
      (tester) async {
    final tv = TestDevice.tv();
    await tester.runAsync(tv.start);
    await pairFromPhone(tester, await startPairing(tester));
    await pumpUntilText(tester, 'Key received from your phone.');
    await pumpFor(tester);
    expect(tv.keychain.values, contains(_key));
    expect(cloud.credentials, isEmpty);
    expect(find.textContaining('Orvix account.'), findsNothing);
  });
}
