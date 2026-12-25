// What AI Sinhala says over the picture while somebody watches a film.
//
// On the TV a banner reading "ready" came and went all through the film, and
// before that one that only named a problem stayed there to the end. Now the
// reason why there is no Sinhala is on screen once, long enough to read it,
// counted from when the video is there and not from the loading screen.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/screens/android_exo_player_screen.dart';

import '../support/local_ai_hosts.dart';
import '../support/real_wiring.dart';
import '../support/tv_playback.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final chip = find.byKey(const ValueKey('ai-sub-hud'));

  late LocalInternet internet;
  late LocalOrvixCloud cloud;
  late TvPlayback playback;

  setUp(() async {
    internet = await LocalInternet.start();
    cloud = LocalOrvixCloud(internet)..subtitleHosts();
    playback = TvPlayback(internet);
  });

  /// Opens the episode, leaves it loading for [seconds], then plays it.
  Future<void> playAfterLoading(WidgetTester tester,
      {String? until, int seconds = 12}) async {
    await tester.runAsync(() async {
      await TestDevice.tv().start();
      await TestDevice.tv().signIn();
      await TvPlayback.turnOnAiSinhalaV2();
    });
    await playback.open(tester, positionMs: null);
    if (until != null) await pumpUntilText(tester, until, rounds: 600);
    await watchFor(tester, seconds: seconds);
    playback.play(positionMs: 1500);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> expectNamedOnce(WidgetTester tester, String reason) async {
    expect(
        find.descendant(of: chip, matching: find.text(reason)), findsOneWidget);
    await watchFor(tester, seconds: 5);
    expect(chip, findsOneWidget, reason: 'there is time to read it');
    await watchFor(tester, seconds: 5);
    for (var minute = 0; minute < 5; minute++) {
      expect(chip, findsNothing);
      await watchFor(tester, seconds: 60);
    }
    expect(chip, findsNothing);
  }

  playbackTest('a problem is named when the video starts, and only once',
      (tester) async {
    LocalOpenSubtitles(internet, srt: englishSrt(cues: 100));
    cloud.managedWithoutV2();
    const reason = 'සිංහල paused • add your own AI key in Settings';
    await playAfterLoading(tester, until: reason);
    await expectNamedOnce(tester, reason);
  });

  playbackTest('so is a title without English subtitles', (tester) async {
    LocalOpenSubtitles(internet, srt: null);
    const reason = 'සිංහල • no English subtitles found';
    await playAfterLoading(tester, until: reason);
    await expectNamedOnce(tester, reason);
  });

  playbackTest('with Sinhala on screen nothing is said', (tester) async {
    LocalOpenSubtitles(internet, srt: englishSrt(cues: 100));
    LocalGemini(internet, key: 'made-up-gemini-key-0001');
    cloud
      ..credentials = {'orvix_ai_gemini_api_key_v1': 'made-up-gemini-key-0001'}
      ..managedWithoutV2();
    await playAfterLoading(tester);
    await pumpUntilText(tester, sinhalaFor(1));
    expect(find.byType(AndroidExoPlayerScreen), findsOneWidget);
    for (var minute = 0; minute < 5; minute++) {
      expect(chip, findsNothing);
      expect(find.textContaining('ready'), findsNothing);
      await watchFor(tester, seconds: 60);
    }
    expect(find.text(sinhalaFor(1)), findsOneWidget);
  });
}
