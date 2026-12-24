// Watches a whole film in simulated time with the real V2 engine: controller,
// transcript resolver, embedded reader and scheduler. Only the file (how fast
// it can be read), the translation service and the player's clock are
// simulated, so a test can say what a viewer saw from the first line to the
// last.
//
// Use it in a plain `test`: under `testWidgets` a cancelled stream never
// finishes, because its future belongs to the real zone.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/acquire/extraction/extraction_backend.dart';
import 'package:orvix/ai_subtitles/acquire/media_context.dart';
import 'package:orvix/ai_subtitles/acquire/sources/transcript_source.dart';
import 'package:orvix/ai_subtitles/ai_subtitle_controller.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/translate/provider.dart';
import 'package:orvix/ai_subtitles/translate/provider_config.dart';
import 'package:orvix/ai_subtitles/translate/provider_registry.dart';
import 'package:orvix/ai_subtitles/translate/providers/stall_guard.dart';

import 'fake_playback_clock.dart';
import 'manual_time_source.dart';
import 'scripted_provider.dart';

/// Waits in simulated time, or until [cancel] fires.
Future<void> simulatedWait(
    ManualTimeSource time, Duration delay, CancelToken cancel) {
  final done = Completer<void>();
  final timer = time.schedule(delay, done.complete);
  return Future.any(<Future<void>>[done.future, cancel.whenCancelled])
      .whenComplete(timer.cancel);
}

/// Reads the text track out of a film that has to be read in full for it, the
/// way FFmpeg does: line by line, [speed] times as fast as it plays, and on
/// to the first line past the window. A run that gets no data for 15 seconds
/// ends there (`-rw_timeout`).
class FilmReader implements ProgressiveExtractionBackend {
  FilmReader(this.time, this.film, {required this.speed});

  final ManualTimeSource time;
  final List<NormalizedCue> film;

  /// How fast the file is read at a moment of the evening, in film time per
  /// real time. Zero while the connection delivers nothing.
  final double Function(Duration now) speed;

  int runs = 0;

  Duration get _length => film.last.end + const Duration(seconds: 30);

  @override
  String get id => 'reader';

  @override
  bool isSupported(MediaContext context) => true;

  @override
  Future<ProbedTracks?> probeTracks(
          MediaContext context, CancelToken cancel) async =>
      ProbedTracks(
        tracks: const <EmbeddedSubtitleTrack>[
          EmbeddedSubtitleTrack(trackIndex: 2, language: 'eng', codec: 'subrip')
        ],
        duration: _length,
      );

  /// Reads on for [amount] of film. False when the connection gave up.
  Future<bool> _read(Duration amount, CancelToken cancel) async {
    var left = amount.inMilliseconds.toDouble();
    var silent = Duration.zero;
    while (left > 0 && !cancel.isCancelled) {
      final rate = speed(time.now);
      final step = rate <= 0 ? 1000.0 : (left / rate).clamp(1.0, 1000.0);
      final waited = Duration(microseconds: (step * 1000).round());
      await simulatedWait(time, waited, cancel);
      silent = rate <= 0 ? silent + waited : Duration.zero;
      if (silent >= const Duration(seconds: 15)) return false;
      left -= step * rate;
    }
    return !cancel.isCancelled;
  }

  @override
  Stream<ExtractedChunk> extractWindow(
    MediaContext context,
    EmbeddedSubtitleTrack track, {
    required Duration from,
    required Duration window,
    required ProbedTracks probe,
    required CancelToken cancel,
  }) async* {
    runs++;
    var at = from;
    for (final line in film.where((line) => line.start >= from)) {
      if (!await _read(line.start - at, cancel)) return;
      at = line.start;
      final done = at >= from + window;
      yield ExtractedChunk(
        cues: <NormalizedCue>[line],
        coveredFrom: from,
        coveredTo: at,
        windowDone: done,
      );
      if (done) return;
    }
    if (!await _read(_length - at, cancel)) return;
    yield ExtractedChunk(
      cues: const <NormalizedCue>[],
      coveredFrom: from,
      coveredTo: _length,
      windowDone: true,
    );
  }
}

/// What a viewer saw of a film.
class FilmReview {
  /// Seconds of film (when a line starts) without any subtitle at all,
  /// neither from V2 nor from the player.
  final Set<int> blank = <int>{};

  /// Lines that were never in Sinhala.
  final Set<int> notSinhala = <int>{};
  final Set<int> spoken = <int>{};

  /// Every time the status chip appeared, with its text.
  final List<(Duration, String)> chips = <(Duration, String)>[];
  int requests = 0;

  /// Items sent to the translator, repeats included.
  int items = 0;

  @override
  String toString() =>
      '${spoken.length} lines spoken, ${blank.length} without any subtitle, '
      '${notSinhala.length} never in Sinhala, chip shown ${chips.length} '
      'times, $requests requests for $items items';
}

/// [provider] the way the app uses every one: with an eye on silent replies.
SubtitleTranslationProvider guarded(
        ManualTimeSource time, SubtitleTranslationProvider provider) =>
    StallGuard(
      provider,
      startTimer: (delay, callback) => time.schedule(delay, callback).cancel,
      monotonicNow: () => time.now,
    );

/// Plays [film] for [length] and reports what was on screen.
///
/// The controller translates with [through], or with [translator] when there
/// is nothing in between; the review counts the requests to [translator].
/// [statusOnScreen] says what the layer shows as a status at a moment, or
/// null for nothing.
Future<FilmReview> watchFilm({
  required ManualTimeSource time,
  required FakePlaybackClock clock,
  required List<NormalizedCue> film,
  required ScriptedProvider translator,
  required List<TranscriptSource> Function(Duration Function() playhead)
      sources,
  required Duration length,
  required String? Function(AiSubtitleController controller, Duration now)
      statusOnScreen,
  SubtitleTranslationProvider? through,
  ProviderConfig config = ProviderRegistry.orvixManaged,
  void Function(Duration now)? each,
  Duration step = const Duration(milliseconds: 500),
}) async {
  final controller = AiSubtitleController(
    providerResolver: (_) async => ResolvedProvider(
        provider: through ?? guarded(time, translator), config: config),
    storeRoot: () async => null,
    timerFactory: manualTimers(time),
    monotonicNow: () => time.now,
    resolverTimerFactory: (delay, callback) =>
        time.schedule(delay, callback).cancel,
    transcriptSources: (request) => sources(request.playhead),
  )..attachClock(clock);
  await controller.startSession(
    mediaIdentity: 'film',
    media: MediaContext(
      mediaUrl: 'https://cdn.example.invalid/film.mkv',
      title: 'Film',
    ),
  );

  final review = FilmReview();
  final bySecond = <int, List<NormalizedCue>>{};
  for (final line in film) {
    for (var s = line.start.inSeconds; s <= line.end.inSeconds; s++) {
      (bySecond[s] ??= <NormalizedCue>[]).add(line);
    }
  }
  final inSinhala = <int>{};
  // One look of two is not a gap: the simulation looks twice a second, so a
  // line that is late by a blink is not counted.
  final looksWithout = <int, int>{};
  String? status;
  while (time.now < length) {
    each?.call(time.now);
    time.advance(step);
    await pumpEventQueue(times: 2);
    final at = clock.position;
    final owns = controller.ownsSubtitles;
    final showing = controller.displayAt(at);
    for (final line in bySecond[at.inSeconds] ?? const <NormalizedCue>[]) {
      if (!line.contains(at)) continue;
      final second = line.start.inSeconds;
      review.spoken.add(second);
      final mine = showing.where((cue) => cue.source.text == line.text);
      if (mine.any((cue) => cue.isTranslated)) inSinhala.add(second);
      if (owns && mine.isEmpty) {
        looksWithout[second] = (looksWithout[second] ?? 0) + 1;
      }
    }
    final now = statusOnScreen(controller, time.now);
    if (now != null && now != status) review.chips.add((time.now, now));
    status = now;
  }
  review.blank.addAll(<int>{
    for (final entry in looksWithout.entries)
      if (entry.value >= 2) entry.key,
  });
  review.notSinhala.addAll(review.spoken.difference(inSinhala));
  review.requests = translator.calls.length;
  review.items =
      translator.calls.fold<int>(0, (sum, call) => sum + call.ids.length);
  controller.dispose();
  return review;
}

/// A translation service that answers line by line, like Gemini behind Orvix
/// Managed: [firstLine] after the request, then one every [perLine].
ScriptedProvider streamingTranslator(
  ManualTimeSource time, {
  Duration firstLine = const Duration(seconds: 3),
  Duration perLine = const Duration(milliseconds: 150),
  bool Function(ScriptedCall call, Duration now)? instead,
  ProviderKind kind = ProviderKind.orvixManaged,
}) =>
    ScriptedProvider(
      kind: kind,
      onCall: (call) {
        if (instead?.call(call, time.now) ?? false) return;
        for (final (i, id) in call.ids.indexed) {
          time.schedule(firstLine + perLine * i, () {
            call.item(id);
            if (id == call.ids.last) call.close();
          });
        }
      },
    );
