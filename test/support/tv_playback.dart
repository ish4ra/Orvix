// An episode in the TV's real ExoPlayer screen, with a native video player
// that reports whatever a test tells it to.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/ai_subtitle_controller.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:orvix/models/media_item.dart';
import 'package:orvix/screens/android_exo_player_screen.dart';
import 'package:orvix/services/ai_sinhala_preferences_service.dart';
import 'package:orvix/services/orvix_exo_player.dart';

import 'fake_exo_backend.dart';
import 'real_wiring.dart';

/// A widget test that plays something, and leaves the player at the end the
/// way Back does. Requests still under way end with it; on the older Flutter
/// of the legacy iOS build that takes a few more network events.
void playbackTest(
  String description,
  Future<void> Function(WidgetTester tester) body,
) =>
    testWidgets(description, (tester) async {
      final start = tester.binding.clock.now();
      AiSubtitleController.debugMonotonicNow =
          () => tester.binding.clock.now().difference(start);
      addTearDown(() => AiSubtitleController.debugMonotonicNow = null);
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      await pumpFor(tester, rounds: 5);
    });

class TvPlayback {
  TvPlayback(LocalInternet internet) {
    // Nothing downloads the video itself; the app may look at its headers.
    internet.host(
        'cdn.example.org', (request, response) => response.statusCode = 404);
    final previous = OrvixExoController.defaultBackend;
    OrvixExoController.defaultBackend = native;
    addTearDown(() => OrvixExoController.defaultBackend = previous);
  }

  final FakeExoBackend native = FakeExoBackend();

  /// What the two switches in Settings store.
  static Future<void> turnOnAiSinhalaV2() async {
    await AiSinhalaPreferencesService.setEnabled(true);
    await V2EnginePreferences().setV2EngineEnabled(true);
  }

  /// Opens the episode and starts playing it at [positionMs]; null leaves
  /// it on the loading screen until [play].
  Future<void> open(WidgetTester tester, {int? positionMs = 1500}) async {
    await showPage(
      tester,
      const AndroidExoPlayerScreen(
        url: 'https://cdn.example.org/breaking.bad.s01e01.1080p.mkv',
        title: 'Breaking Bad • S01E01',
        item: exoTestMovie,
        episode: EpisodeItem(
          id: 'tt0903747:1:1',
          season: 1,
          episode: 1,
          title: 'Pilot',
        ),
        releaseHint: 'Breaking.Bad.S01E01.1080p.WEB-DL',
        allowAiSinhalaV2: true,
      ),
      tv: true,
    );
    await pumpUntil(tester, () => native.created.isNotEmpty,
        reason: 'the native player was created');
    if (positionMs != null) play(positionMs: positionMs);
  }

  /// The video is on screen, at [positionMs].
  void play({required int positionMs}) =>
      native.state(native.lastId, positionMs: positionMs);
}
