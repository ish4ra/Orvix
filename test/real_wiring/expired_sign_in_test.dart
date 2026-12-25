// Orvix Managed on a TV that was in standby for longer than its access token
// lasts, which is an hour.
//
// The Supabase client renews a token before its own requests and while the
// app is open. Engine V2 makes its own requests and sent the old token, so
// the server refused the first lines after standby, and that ends a session.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/ui/tv/ai_subtitle_v2_tv_settings.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/local_ai_hosts.dart';
import '../support/real_wiring.dart';
import '../support/tv_playback.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalInternet internet;
  late LocalOrvixCloud cloud;

  setUp(() async {
    internet = await LocalInternet.start();
    cloud = LocalOrvixCloud(internet)
      ..subtitleHosts()
      ..managedWorking();
    LocalOpenSubtitles(internet, srt: englishSrt(cues: 100));
  });

  /// A signed-in TV that wakes up with a token that has run out.
  Future<void> wakeTv(WidgetTester tester) => tester.runAsync(() async {
        await TestDevice.tv().start();
        await TestDevice.tv().signIn();
        await TvPlayback.turnOnAiSinhalaV2();
        cloud.tokenLife = Duration.zero;
        await Supabase.instance.client.auth.refreshSession();
        cloud.tokenLife = const Duration(hours: 1);
      });

  playbackTest('translates with a new token', (tester) async {
    final playback = TvPlayback(internet);
    await wakeTv(tester);
    await playback.open(tester);
    await pumpUntilText(tester, sinhalaFor(1), rounds: 600);
  });

  playbackTest('translates when the TV\'s clock is hours behind',
      (tester) async {
    final playback = TvPlayback(internet);
    await tester.runAsync(() async {
      await TestDevice.tv().start();
      await TestDevice.tv().signIn();
      await TvPlayback.turnOnAiSinhalaV2();
    });
    // By that clock the token is still good for hours.
    cloud.runOutTokens();
    expect(Supabase.instance.client.auth.currentSession!.isExpired, isFalse);
    await playback.open(tester);
    await pumpUntilText(tester, sinhalaFor(1), rounds: 600);
  });

  playbackTest('goes on once the network is back', (tester) async {
    final playback = TvPlayback(internet);
    await wakeTv(tester);
    var translations = 0;
    final translate = cloud.functions['translate-subtitle-si']!;
    cloud.functions['translate-subtitle-si'] = (request, response) {
      translations++;
      return translate(request, response);
    };
    internet.offline.add(LocalOrvixCloud.host);
    await playback.open(tester);
    await pumpUntilText(tester, 'This is what they say', rounds: 600);
    await watchUntilText(tester, 'offline', seconds: 60);
    expect(translations, 0);

    internet.offline.clear();
    await watchUntilText(tester, sinhalaFor(1), seconds: 60);
  });

  playbackTest('asks to sign in when the account signed out everywhere',
      (tester) async {
    final playback = TvPlayback(internet);
    await wakeTv(tester);
    cloud.renewsSignIns = false;
    await playback.open(tester);
    await pumpUntilText(tester, 'sign in to Orvix', rounds: 600);
    expect(Supabase.instance.client.auth.currentSession, isNull);
  });

  testWidgets('passes Test Connection', (tester) async {
    await wakeTv(tester);
    await showPage(tester, const AiSubtitleV2TvSettings(), tv: true);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ai-v2-tv-test')));
    await pumpUntilText(tester, ' ms');
  });
}
