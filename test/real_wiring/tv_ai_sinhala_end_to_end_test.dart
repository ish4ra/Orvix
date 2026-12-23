// The owner's evening with v0.7.10-beta.6, start to finish: a Gemini key is
// added on the phone, the TV syncs, and an episode plays in ExoPlayer with
// AI Sinhala and Engine V2 on, on their default settings. No Sinhala line
// ever appeared.
//
// Real: Settings, Account and the ExoPlayer screen, the account service, the
// Supabase client, the subtitle search, the translation providers, the
// scheduler and the subtitle layer. Local: the servers they talk to, and the
// native video player.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/screens/account_screen.dart';

import '../support/local_ai_hosts.dart';
import '../support/real_wiring.dart';
import '../support/tv_playback.dart';

const _key = 'made-up-gemini-key-0001';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalInternet internet;
  late LocalOrvixCloud cloud;
  late LocalGemini gemini;
  late TvPlayback playback;

  setUp(() async {
    internet = await LocalInternet.start();
    cloud = LocalOrvixCloud(internet)..subtitleHosts();
    LocalOpenSubtitles(internet, srt: englishSrt(cues: 100));
    gemini = LocalGemini(internet, key: _key);
    playback = TvPlayback(internet);
  });

  for (final (state, deploy) in [
    (
      'V2 is deployed without its quota storage',
      () => cloud.managedWithoutQuotaStorage(),
    ),
    (
      'only the older function is deployed',
      () => cloud.managedWithoutV2(),
    ),
    ('the function is not deployed', () {}),
  ]) {
    playbackTest('a key from the phone puts Sinhala on the TV when $state',
        (tester) async {
      deploy();
      final phone = TestDevice.phone();
      final tv = TestDevice.tv();
      await tester.runAsync(() async {
        await tv.start();
        await tv.signIn();
        await phone.start();
        await phone.signIn();
      });
      await addGeminiKeyInSettings(tester, _key);
      await pumpFor(tester);

      await tester.runAsync(() async {
        await tv.start();
        await TvPlayback.turnOnAiSinhalaV2();
      });
      await showPage(tester, AccountScreen(onAuthChanged: () {}), tv: true);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tv-account-sync')));
      await pumpUntilText(tester, 'Sync complete');

      await playback.open(tester);
      await pumpUntilText(tester, sinhalaFor(1), rounds: 600);

      // The key went to Google only.
      expect(gemini.requests, isNotEmpty);
      for (final request in internet.requests) {
        if (request.url.host == 'generativelanguage.googleapis.com') {
          expect(request.headers['x-goog-api-key'], _key);
          expect('${request.url}', isNot(contains(_key)));
        } else if (!request.url.path.endsWith('_orvix_credentials')) {
          expect('$request ${request.headers} ${request.body}',
              isNot(contains(_key)));
        }
      }
    });
  }
}
