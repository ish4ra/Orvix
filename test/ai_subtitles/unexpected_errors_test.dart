// An error nobody planned for must not look like work in progress. Three
// places caught one and went on without a word, so the status chip read
// "preparing" for the rest of the video.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/acquire/media_context.dart';
import 'package:orvix/ai_subtitles/acquire/sources/transcript_source.dart';
import 'package:orvix/ai_subtitles/ai_subtitle_controller.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/render/exo_ai_subtitle_v2.dart';
import 'package:orvix/ai_subtitles/render/sinhala_subtitle_layer.dart';
import 'package:orvix/ai_subtitles/translate/provider_registry.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/local_ai_hosts.dart';
import 'fakes/fake_playback_clock.dart';
import 'fakes/fake_transcript_source.dart';
import 'fakes/manual_time_source.dart';
import 'fakes/scripted_provider.dart';

const _stopped = 'සිංහල stopped • unexpected error, start it again';
final _media = MediaContext(
  mediaUrl: 'https://cdn.example.org/film.mkv',
  title: 'Film',
  imdbId: 'tt0000042',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final time = ManualTimeSource();
  final embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await pumpEventQueue();
    }
  }

  AiSubtitleController start({
    TranscriptSourcesFactory? sources,
    bool Function()? failing,
  }) {
    final controller = AiSubtitleController(
      providerResolver: (_) async {
        if (failing?.call() ?? false) return _Broken();
        return ResolvedProvider(
          provider: ScriptedProvider(),
          config: ProviderRegistry.gemini,
        );
      },
      storeRoot: () async => null,
      timerFactory: manualTimers(time),
      monotonicNow: () => time.now,
      transcriptSources: sources ?? (_) => [embedded],
      resolverTimerFactory: (delay, callback) =>
          time.schedule(delay, callback).cancel,
    )
      ..attachClock(FakePlaybackClock(time: time))
      ..startSession(mediaIdentity: 'tt0000042', media: _media);
    addTearDown(controller.dispose);
    return controller;
  }

  String? chip(AiSubtitleController controller) =>
      aiSubtitleHudText(controller.snapshot);

  test('the transcript sources cannot be set up', () async {
    final controller = start(sources: (_) => throw StateError('no sources'));
    await settle();
    expect(chip(controller), _stopped);
  });

  test('a transcript cannot be put to use; the next one can', () async {
    var failing = true;
    final controller = start(failing: () => failing);
    await settle();
    embedded.emit(FullTranscript(
      'embedded',
      cues: dialogueCues(30),
      identity: const SourceIdentity(kind: 'embedded', locator: '1002'),
    ));
    await settle();
    expect(chip(controller), _stopped);
    // The player's own subtitles stay on screen.
    expect(controller.ownsSubtitles, isFalse);

    failing = false;
    await controller.useChosenTranscript(utf8.encode(englishSrt(cues: 30)),
        locator: '1');
    expect(chip(controller), 'සිංහල • preparing');
    expect(controller.ownsSubtitles, isTrue);
  });

  test('the player cannot describe its file', () async {
    SharedPreferences.setMockInitialValues(
        {V2EnginePreferences.engineEnabledKey: true});
    final v2 = await ExoAiSubtitleV2.attachIfEnabled(
      aiSinhalaEnabled: () async => true,
      title: 'Film',
      mediaContext: () => throw const FormatException('bad link'),
    );
    addTearDown(v2!.dispose);
    await settle();
    expect(chip(v2.controller), _stopped);
  });
}

/// Fails once the controller uses it, after the lookup itself went well.
class _Broken implements ResolvedProvider {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('broken');
}
