// The embedded track is read while the video plays. When a title has no
// other transcript, a line is in Sinhala in time only if it was read in time
// AND handed on in time. Where nothing was read yet, the player shows its own
// English subtitles. This runs the real controller, resolver and embedded
// source; the speed of the file and of the translator is simulated.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/acquire/extraction/extraction_backend.dart';
import 'package:orvix/ai_subtitles/acquire/media_context.dart';
import 'package:orvix/ai_subtitles/acquire/sources/embedded_progressive_source.dart';
import 'package:orvix/ai_subtitles/ai_subtitle_controller.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/translate/provider_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_playback_clock.dart';
import 'fakes/manual_time_source.dart';
import 'fakes/scripted_provider.dart';

/// Two hours with a line every three seconds, two seconds long.
final List<NormalizedCue> _film = dialogueCues(2400);

/// Reads the film [speed] times faster than it plays, line by line.
class _FilmReader implements ProgressiveExtractionBackend {
  _FilmReader(this.time, {required this.speed});

  final ManualTimeSource time;
  final int speed;

  @override
  String get id => 'reader';

  @override
  bool isSupported(MediaContext context) => true;

  @override
  Future<ProbedTracks?> probeTracks(
          MediaContext context, CancelToken cancel) async =>
      const ProbedTracks(
        tracks: <EmbeddedSubtitleTrack>[
          EmbeddedSubtitleTrack(trackIndex: 2, language: 'eng', codec: 'subrip')
        ],
        duration: Duration(hours: 2),
      );

  @override
  Stream<ExtractedChunk> extractWindow(
    MediaContext context,
    EmbeddedSubtitleTrack track, {
    required Duration from,
    required Duration window,
    required ProbedTracks probe,
    required CancelToken cancel,
  }) async* {
    var at = from;
    for (final line in _film
        .where((line) => line.start >= from && line.start < from + window)) {
      await _wait(time, (line.end - at) ~/ speed, cancel);
      if (cancel.isCancelled) return;
      at = line.end;
      yield ExtractedChunk(
          cues: <NormalizedCue>[line], coveredFrom: from, coveredTo: at);
    }
    yield ExtractedChunk(
      cues: const <NormalizedCue>[],
      coveredFrom: from,
      coveredTo: from + window,
      windowDone: true,
    );
  }
}

Future<void> _wait(ManualTimeSource time, Duration delay, CancelToken cancel) {
  final done = Completer<void>();
  time.schedule(delay, done.complete);
  return Future.any(<Future<void>>[done.future, cancel.whenCancelled]);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  /// Plays for [seconds], jumping to [seekTo] after [seekAfter] seconds.
  /// Returns the lines (by the second they start at) that never appeared,
  /// not even in the player's own English, those that were never in Sinhala,
  /// and the number of requests to the translator.
  Future<({List<int> missing, List<int> notSinhala, int requests})> play({
    required int readingSpeed,
    required int seconds,
    int? seekAfter,
    Duration seekTo = Duration.zero,
  }) async {
    final time = ManualTimeSource();
    final clock = FakePlaybackClock(time: time, playing: true);
    // The first line comes after a second, the others in quick succession.
    final translator = ScriptedProvider(onCall: (call) {
      for (final (i, id) in call.ids.indexed) {
        time.schedule(Duration(milliseconds: 1000 + 150 * i), () {
          call.item(id);
          if (id == call.ids.last) call.close();
        });
      }
    });
    final controller = AiSubtitleController(
      providerResolver: (_) async => ResolvedProvider(
          provider: translator, config: ProviderRegistry.gemini),
      storeRoot: () async => null,
      timerFactory: manualTimers(time),
      monotonicNow: () => time.now,
      resolverTimerFactory: (delay, callback) =>
          time.schedule(delay, callback).cancel,
      transcriptSources: (request) => [
        EmbeddedProgressiveSource(
          backends: <ProgressiveExtractionBackend>[
            _FilmReader(time, speed: readingSpeed)
          ],
          playhead: request.playhead,
          delay: (delay, cancel) => _wait(time, delay, cancel),
          monotonicNow: () => time.now,
          isIos: () => false,
        ),
      ],
    )..attachClock(clock);
    await controller.startSession(
      mediaIdentity: 'film',
      media: MediaContext(
        mediaUrl: 'https://cdn.example.invalid/film.mkv',
        title: 'Film',
      ),
    );

    final played = <int>{}, shown = <int>{}, sinhala = <int>{};
    for (var tenth = 0; tenth < seconds * 10; tenth++) {
      if (tenth == (seekAfter ?? -1) * 10) clock.seek(seekTo);
      final at = clock.position;
      for (final line in _film.where((line) => line.contains(at))) {
        played.add(line.start.inSeconds);
        if (!controller.ownsSubtitles) shown.add(line.start.inSeconds);
      }
      for (final cue in controller.displayAt(at)) {
        shown.add(cue.source.start.inSeconds);
        if (cue.isTranslated) sinhala.add(cue.source.start.inSeconds);
      }
      time.advance(const Duration(milliseconds: 100));
      await pumpEventQueue();
    }
    controller.dispose();
    return (
      missing: played.difference(shown).toList()..sort(),
      notSinhala: played.difference(sinhala).toList()..sort(),
      requests: translator.calls.length,
    );
  }

  test('from the start of the film', () async {
    final result = await play(readingSpeed: 4, seconds: 120);
    expect(result.missing, isEmpty);
    expect(result.notSinhala, isEmpty);
    expect(result.requests, lessThan(20));
  });

  test('after a jump', () async {
    final result = await play(
        readingSpeed: 4,
        seconds: 120,
        seekAfter: 60,
        seekTo: const Duration(hours: 1));
    expect(result.missing, isEmpty);
    // The line that is spoken there, while the first request is on its way.
    expect(result.notSinhala, everyElement(3600));
    expect(result.requests, lessThan(35));
  });

  test('after a jump while a slow file is being read', () async {
    final result = await play(
        readingSpeed: 2,
        seconds: 60,
        seekAfter: 5,
        seekTo: const Duration(hours: 1));
    expect(result.missing, isEmpty);
    expect(result.notSinhala.where((s) => s >= 3600),
        everyElement(lessThan(3606)));
    expect(result.requests, lessThan(35));
  });
}
