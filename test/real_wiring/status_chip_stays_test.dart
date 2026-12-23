// The status chip is the only thing that says why there is no Sinhala.
//
// It hid five seconds after its text last changed, whatever it said. On the
// TV those seconds passed under the loading screen: once the video was on
// screen there were English subtitles, or none, and no reason in sight.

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
      {required String until, int seconds = 12}) async {
    await tester.runAsync(() async {
      await TestDevice.tv().start();
      await TestDevice.tv().signIn();
      await TvPlayback.turnOnAiSinhalaV2();
    });
    await playback.open(tester, positionMs: null);
    await pumpUntilText(tester, until, rounds: 600);
    for (var i = 0; i < seconds; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    playback.play(positionMs: 1500);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }

  playbackTest('a problem is still named when the video starts, and later',
      (tester) async {
    LocalOpenSubtitles(internet, srt: englishSrt(cues: 100));
    cloud.managedWithoutV2();
    const reason = 'සිංහල paused • add your own AI key in Settings';
    await playAfterLoading(tester, until: reason);
    expect(
        find.descendant(of: chip, matching: find.text(reason)), findsOneWidget);
    await tester.pump(const Duration(minutes: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(chip, findsOneWidget);
  });

  playbackTest('so is a title without English subtitles', (tester) async {
    LocalOpenSubtitles(internet, srt: null);
    const reason = 'සිංහල • no English subtitles found';
    await playAfterLoading(tester, until: reason);
    expect(
        find.descendant(of: chip, matching: find.text(reason)), findsOneWidget);
  });

  playbackTest('with Sinhala on screen the chip goes away', (tester) async {
    LocalOpenSubtitles(internet, srt: englishSrt(cues: 100));
    LocalGemini(internet, key: 'made-up-gemini-key-0001');
    cloud
      ..credentials = {'orvix_ai_gemini_api_key_v1': 'made-up-gemini-key-0001'}
      ..managedWithoutV2();
    await playAfterLoading(tester, until: 'සිංහල • ready');
    expect(find.text(sinhalaFor(1)), findsOneWidget);
    expect(find.byType(AndroidExoPlayerScreen), findsOneWidget);
    expect(chip, findsNothing);
  });
}
