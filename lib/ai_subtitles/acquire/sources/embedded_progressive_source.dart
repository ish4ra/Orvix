import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import '../../core/cancel_token.dart';
import '../../core/coverage_set.dart';
import '../../core/normalized_cue.dart';
import '../../core/source_identity.dart';
import '../extraction/extraction_backend.dart';
import '../media_context.dart';
import 'transcript_source.dart';

class EmbeddedExtractionConfig {
  const EmbeddedExtractionConfig({
    this.window = const Duration(seconds: 30),
    this.longestWindow = const Duration(minutes: 2),
    this.timePerWindow = const Duration(seconds: 15),
    this.lookahead = const Duration(seconds: 90),
    this.longestLookahead = const Duration(minutes: 5),
    this.preroll = const Duration(seconds: 3),
    this.headStart = const Duration(seconds: 10),
    this.idlePoll = const Duration(seconds: 1),
    this.firstRetry = const Duration(seconds: 2),
    this.longestRetry = const Duration(seconds: 15),
    this.patience = 3,
    this.probeRetries = const <Duration>[
      Duration(seconds: 10),
      Duration(minutes: 1),
      Duration(minutes: 5),
    ],
    this.minEnglishScore = 1,
  });

  /// Media time read by one extraction run, until it is known how fast the
  /// video can be read.
  final Duration window;
  final Duration longestWindow;

  /// How long one run should take. Every run opens the video again, so a
  /// fast connection reads more of it at once.
  final Duration timePerWindow;

  /// Bandwidth cap: how far ahead of the playhead the video is read at
  /// first. The cap grows with the time spent on the title, up to
  /// [longestLookahead]. A title that is given up soon costs little, and in
  /// one that is watched a few minutes are in hand when the connection drops
  /// or slows down.
  final Duration lookahead;
  final Duration longestLookahead;

  /// Start this much before the playhead, so the cue on screen is read.
  final Duration preroll;

  /// When the video cannot be read as fast as it plays, the next run starts
  /// far enough ahead to have its last line this long before it is spoken.
  final Duration headStart;

  /// How often the playhead is checked.
  final Duration idlePoll;

  /// Pause after a run that failed. It doubles up to [longestRetry].
  final Duration firstRetry;
  final Duration longestRetry;

  /// Failures in a row after which a video that never gave a line is left to
  /// the next backend, and after which the resolver hears that there is
  /// trouble with one that did.
  final int patience;

  /// When no backend could open the video, how long until they are all asked
  /// again. The first time is the busiest moment, while the player fills its
  /// buffer.
  final List<Duration> probeRetries;

  /// Tracks scoring below this are used only when they are safely unlabeled.
  final int minEnglishScore;
}

/// The video's own English text track, extracted while it plays: exact
/// timing, delivered as [CueChunk]s from the playhead on.
///
/// Backends are tried in order. The first one that can open the video reads
/// on until the whole track is known or the session ends: it follows the
/// playhead after a seek and starts over after a lost connection. A backend
/// that has to download the video for its lines stays within
/// [EmbeddedExtractionConfig.lookahead]; one that reads the lines alone (see
/// [ProbedTracks.readsOnlySubtitles]) goes straight through. On iOS it never
/// applies (D8: external text subtitles only).
class EmbeddedProgressiveSource implements TranscriptSource {
  EmbeddedProgressiveSource({
    required List<ProgressiveExtractionBackend> backends,
    required this.playhead,
    this.config = const EmbeddedExtractionConfig(),
    this.wantsWholeTrack,
    CancellableDelay? delay,
    Duration Function()? monotonicNow,
    bool Function()? isIos,
  })  : backends = List<ProgressiveExtractionBackend>.unmodifiable(backends),
        _delay = delay ?? cancellableDelay,
        _now = monotonicNow ?? _stopwatch(),
        _isIos = isIos ?? (() => Platform.isIOS);

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final List<ProgressiveExtractionBackend> backends;

  /// The player's position.
  final Duration Function() playhead;
  final EmbeddedExtractionConfig config;

  /// Whether all of the track is needed now, however much of the video has to
  /// be read for it. Null: never.
  final bool Function()? wantsWholeTrack;
  final CancellableDelay _delay;
  final Duration Function() _now;
  final bool Function() _isIos;

  /// The parts of the title whose lines are known.
  final CoverageSet coverage = CoverageSet();

  /// The whole track was delivered.
  bool _knowsAll = false;

  /// How many times faster than it plays the video is read, opening it
  /// included. Null until that was measured.
  double? _speed;

  /// The backend in use, once one probed successfully.
  ProgressiveExtractionBackend? activeBackend;

  /// The track being extracted.
  EmbeddedSubtitleTrack? activeTrack;

  @override
  String get id => 'embedded';

  @override
  TimingTrust get trust => TimingTrust.exact;

  @override
  SourceTier get tier => SourceTier.exact;

  @override
  bool appliesTo(MediaContext context) =>
      !_isIos() && backends.any((backend) => backend.isSupported(context));

  @override
  Stream<TranscriptUpdate> open(
    MediaContext context,
    CancelToken cancel,
  ) async* {
    if (_isIos()) {
      yield SourceFailed(id, reason: 'not on iOS', notFound: true);
      return;
    }
    for (var round = 0; round <= config.probeRetries.length; round++) {
      if (round > 0) await _delay(config.probeRetries[round - 1], cancel);
      for (final backend in backends) {
        if (cancel.isCancelled) return;
        if (!backend.isSupported(context)) continue;
        ProbedTracks? probe;
        try {
          probe = await backend.probeTracks(context, cancel);
        } catch (_) {
          probe = null;
        }
        if (cancel.isCancelled) return;
        if (probe == null) continue;

        final choice = chooseTrack(probe.tracks,
            preferredLanguage: context.preferredTrackLang,
            minScore: config.minEnglishScore,
            duration: probe.duration ?? context.mediaDuration ?? Duration.zero);
        if (choice == null) {
          final bitmap = bitmapEnglishTrack(probe.tracks);
          if (bitmap != null) {
            yield BitmapTrackDetected(id,
                codec: bitmap.codec,
                trackIndex: bitmap.trackIndex,
                language: bitmap.language);
          } else {
            yield SourceFailed(id,
                reason: 'no English text track', notFound: true);
          }
          return;
        }
        activeBackend = backend;
        activeTrack = choice;
        yield* _extract(context, backend, choice, probe, cancel);
        if (cancel.isCancelled || _knowsAll) return;
        // It cannot read this video after all: try the next backend.
        activeBackend = null;
        activeTrack = null;
      }
      if (cancel.isCancelled) return;
      // Whoever waits for these lines should not wait any longer. But the
      // film is a long one, and a server that is too busy now may answer
      // later.
      if (round == math.min(1, config.probeRetries.length)) {
        yield SourceFailed(id, reason: 'no extraction backend', notFound: true);
      }
    }
  }

  /// Reads [track] until all of it is known. Ends early only when [cancel]
  /// fires, or when [backend] turns out not to work for this video.
  Stream<TranscriptUpdate> _extract(
    MediaContext context,
    ProgressiveExtractionBackend backend,
    EmbeddedSubtitleTrack track,
    ProbedTracks probe,
    CancelToken cancel,
  ) async* {
    final identity = SourceIdentity(
      kind: 'embedded',
      locator: 'track:${track.trackIndex}',
      language: 'en',
      timingTrust: TimingTrust.exact,
      label: track.title.isEmpty ? 'embedded' : track.title,
    );
    var duration = probe.duration ?? context.mediaDuration;
    CueChunk chunkOf(List<NormalizedCue> cues, Duration from, Duration to,
            {bool isFinal = false}) =>
        CueChunk(id,
            cues: cues,
            identity: identity,
            coveredFrom: from,
            coveredTo: to,
            isFinal: isFinal,
            wholeTrackIsComing: probe.readsOnlySubtitles,
            mediaDuration: duration);

    final opened = _now();
    _speed = null;
    // Runs in a row that brought nothing.
    var failures = 0;
    while (!cancel.isCancelled) {
      final now = _playheadNow(context);
      final part = _nextPart(
        now,
        duration,
        lookahead: duration != null &&
                (probe.readsOnlySubtitles || (wantsWholeTrack?.call() ?? false))
            ? null
            : _between(
                config.lookahead, _now() - opened, config.longestLookahead),
        // Now and then it is only this place that cannot be read.
        skip: failures >= config.patience && failures.isOdd
            ? config.window
            : Duration.zero,
      );
      if (part == null) {
        if (duration != null &&
            coverage.coveredUntil(Duration.zero) >= duration) {
          _knowsAll = true;
          yield chunkOf(const [], Duration.zero, duration, isFinal: true);
          return;
        }
        await _delay(config.idlePoll, cancel);
        continue;
      }

      final (from, to) = part;
      final run = CancelTokenSource(parent: cancel);
      unawaited(_endAfterSeek(run, context, now, from, to));
      final started = _now();
      var reached = from;
      var windowDone = false;
      var usable = true;
      try {
        await for (final chunk in backend.extractWindow(
          context,
          track,
          from: from,
          window: to - from,
          probe: probe,
          cancel: run.token,
        )) {
          if (run.isCancelled) break;
          duration ??= chunk.mediaDuration;
          windowDone = chunk.windowDone;
          if (chunk.coveredTo > reached) reached = chunk.coveredTo;
          final further = coverage.add(from, reached);
          if (further || chunk.cues.isNotEmpty) {
            yield chunkOf(chunk.cues, from, reached);
          }
        }
      } on ExtractionUnavailable {
        usable = false;
      } catch (_) {
        // Like a run that ended early.
      }
      final elsewhere = run.isCancelled;
      run.cancel('done');
      if (cancel.isCancelled || !usable) return;
      _measure(reached - from, _now() - started);
      if (windowDone || elsewhere) {
        failures = 0;
        continue;
      }
      // Cut short, mostly by the connection.
      failures = reached > from ? 1 : failures + 1;
      if (failures >= config.patience) {
        if (coverage.isEmpty) return;
        yield SourceFailed(id, reason: 'the video cannot be read right now');
      }
      await _delay(_retryAfter(failures), cancel);
    }
  }

  /// What to read next, or null when there is nothing (more) to read now.
  /// Without a [lookahead] that is the whole title, from [now] on first.
  (Duration, Duration)? _nextPart(
    Duration now,
    Duration? duration, {
    required Duration? lookahead,
    required Duration skip,
  }) {
    final speed = _speed;
    var window = lookahead == null ? config.longestWindow : config.window;
    if (lookahead != null && speed != null) {
      // Several windows have to fit into the lookahead, or it would sit idle
      // until the viewer has caught up with it.
      window = _between(window, config.timePerWindow * speed,
          _between(window, lookahead ~/ 3, config.longestWindow));
    }
    var start = coverage.covers(now) ? now : _clampZero(now - config.preroll);
    var reach = lookahead;
    if (reach != null && speed != null && speed < 1) {
      // The viewer is faster. Lines that come too late help nobody, so leave
      // some to the player's own subtitles and get the next ones in time.
      final lag = window * (1 / math.max(speed, 0.2) - 1) + config.headStart;
      start = now + lag;
      reach += lag;
    }
    var from = coverage.coveredUntil(start);
    if (skip > Duration.zero) from = coverage.coveredUntil(from + skip);
    if (duration != null && from >= duration) {
      if (reach != null) return null;
      from = coverage.coveredUntil(Duration.zero);
      if (from >= duration) return null;
    }
    var to = from + window;
    if (duration != null && to > duration) to = duration;
    final known = coverage.nextCoveredAfter(from);
    if (known != null && known < to) to = known;
    // Every run opens the video again, so it waits until all of it fits.
    if (reach != null && to > now + reach) return null;
    const shortest = Duration(seconds: 1);
    return (from, to - from < shortest ? from + shortest : to);
  }

  /// Ends [run], which reads [from] to [to], once the viewer has jumped to a
  /// place that is not known yet and that it will not get to.
  Future<void> _endAfterSeek(
    CancelTokenSource run,
    MediaContext context,
    Duration playhead,
    Duration from,
    Duration to,
  ) async {
    var before = playhead;
    var jumped = false;
    while (!run.isCancelled) {
      await _delay(config.idlePoll, run.token);
      if (run.isCancelled) return;
      final now = _playheadNow(context);
      if ((now - before).abs() > config.idlePoll * 5) jumped = true;
      before = now;
      if (jumped && !coverage.covers(now) && (now < from || now > to)) {
        run.cancel('the viewer is elsewhere');
      }
    }
  }

  void _measure(Duration read, Duration took) {
    if (read < const Duration(seconds: 5)) return;
    final speed = read.inMicroseconds / math.max(1, took.inMicroseconds);
    final before = _speed;
    _speed = before == null ? speed : (before + speed) / 2;
  }

  Duration _retryAfter(int failures) {
    final wait = config.firstRetry * math.pow(2, math.min(failures, 8) - 1);
    return wait < config.longestRetry ? wait : config.longestRetry;
  }

  static Duration _between(Duration low, Duration value, Duration high) =>
      value < low ? low : (value > high ? high : value);

  Duration _playheadNow(MediaContext context) {
    try {
      return playhead();
    } catch (_) {
      return context.initialPlayhead;
    }
  }

  static Duration _clampZero(Duration value) =>
      value < Duration.zero ? Duration.zero : value;

  /// The best English text track, or null when there is none worth using.
  ///
  /// Ported from the legacy extractor's scoring: language tags and titles
  /// that say English, a matching preferred label, minus forced and
  /// (slightly) SDH tracks. Tracks tagged with another language are never
  /// used, nor those with only a part of the lines of a film of [duration];
  /// an unlabeled, generic track is used only when nothing scores.
  static EmbeddedSubtitleTrack? chooseTrack(
    List<EmbeddedSubtitleTrack> tracks, {
    String preferredLanguage = 'en',
    int minScore = 1,
    Duration duration = Duration.zero,
  }) {
    // What this film has in any language. A picture is shown and removed.
    final most = tracks.fold(
        0,
        (most, track) =>
            math.max(most, (track.lines ?? 0) ~/ (track.isBitmap ? 2 : 1)));
    EmbeddedSubtitleTrack? best;
    var bestScore = -1 << 30;
    EmbeddedSubtitleTrack? unlabeled;
    for (final track in tracks) {
      if (track.isBitmap) continue;
      if (_knownNonEnglish(track)) continue;
      if (_isPartial(track, most, duration)) continue;
      final score = englishScore(track);
      if (score >= minScore && score > bestScore) {
        best = track;
        bestScore = score;
      }
      if (unlabeled == null && _safelyUnlabeled(track)) unlabeled = track;
    }
    return best ?? unlabeled;
  }

  /// An English (or unlabeled) bitmap track, for [BitmapTrackDetected].
  static EmbeddedSubtitleTrack? bitmapEnglishTrack(
      List<EmbeddedSubtitleTrack> tracks) {
    for (final track in tracks) {
      if (track.isBitmap && !_knownNonEnglish(track) && !track.isForced) {
        return track;
      }
    }
    return null;
  }

  /// Whether a track has another text than the dialogue, or only a few lines
  /// of it, such as the ones in a foreign language: nearly all of the film
  /// would stay without a subtitle. How many lines there are decides, where
  /// that is known. "Forced" is also said of whole tracks, and some of the
  /// others do not say it.
  static bool _isPartial(
    EmbeddedSubtitleTrack track,
    int most,
    Duration duration,
  ) {
    final title = track.title.toLowerCase();
    if (title.contains('commentary')) return true;
    if (!title.contains('full') &&
        !title.contains('dialog') &&
        const ['signs', 'songs', 'foreign'].any(title.contains)) {
      return true;
    }
    final lines = track.lines;
    if (lines == null) return title.contains('forced');
    // A film has about ten lines a minute, a quiet one still five. The
    // songs of an anime alone can be thousands in another language's track.
    final minutes = duration.inMinutes;
    return lines * 2 < minutes || lines * 4 < most && lines < minutes * 5;
  }

  static bool _isForced(EmbeddedSubtitleTrack track) =>
      track.isForced || track.title.toLowerCase().contains('forced');

  static int englishScore(EmbeddedSubtitleTrack track) {
    final language = track.language;
    final title = track.title.toLowerCase();
    final combined = '$language $title ${track.codec}';
    var score = 0;
    if (language == 'eng' || language == 'en' || language == 'english') {
      score += 180;
    }
    if (title.contains('english')) score += 150;
    if (RegExp(r'(^|[^a-z])eng([^a-z]|$)').hasMatch(combined)) score += 120;
    if (RegExp(r'(^|[^a-z])en([^a-z]|$)').hasMatch(combined)) score += 80;
    // With all of the lines it is only the second choice.
    if (_isForced(track)) score -= track.lines == null ? 400 : 200;
    if (track.isSdh || title.contains('sdh') || title.contains('hearing')) {
      score -= 15;
    }
    return score;
  }

  static bool _knownNonEnglish(EmbeddedSubtitleTrack track) {
    final language = track.language.trim().toLowerCase();
    if (language.isEmpty ||
        language == 'und' ||
        language == 'unknown' ||
        language == 'undefined') {
      return false;
    }
    return language != 'eng' &&
        language != 'en' &&
        language != 'english' &&
        !language.startsWith('en-');
  }

  static bool _safelyUnlabeled(EmbeddedSubtitleTrack track) {
    final language = track.language.trim().toLowerCase();
    final title = track.title.trim().toLowerCase();
    final unknownLanguage = language.isEmpty ||
        language == 'und' ||
        language == 'unknown' ||
        language == 'undefined';
    final genericTitle = title.isEmpty ||
        title == 'default' ||
        title == 'subtitle' ||
        title == 'subtitles' ||
        title == 'full' ||
        RegExp(r'^track \d+ \((und|unknown)?\)$').hasMatch(title);
    return unknownLanguage &&
        genericTitle &&
        (track.lines != null || !_isForced(track));
  }
}
