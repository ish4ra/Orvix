import 'dart:async';
import 'dart:io';

import '../../core/cancel_token.dart';
import '../../core/source_identity.dart';
import '../extraction/extraction_backend.dart';
import '../media_context.dart';
import 'transcript_source.dart';

/// Media-time intervals already extracted, merged and sorted.
class CoverageSet {
  final List<(Duration, Duration)> _ranges = <(Duration, Duration)>[];

  List<(Duration, Duration)> get ranges =>
      List<(Duration, Duration)>.unmodifiable(_ranges);

  bool get isEmpty => _ranges.isEmpty;

  void add(Duration from, Duration to) {
    if (to <= from) return;
    var start = from;
    var end = to;
    final kept = <(Duration, Duration)>[];
    for (final range in _ranges) {
      if (range.$2 < start || range.$1 > end) {
        kept.add(range);
      } else {
        if (range.$1 < start) start = range.$1;
        if (range.$2 > end) end = range.$2;
      }
    }
    kept.add((start, end));
    kept.sort((a, b) => a.$1.compareTo(b.$1));
    _ranges
      ..clear()
      ..addAll(kept);
  }

  bool covers(Duration at) =>
      _ranges.any((range) => range.$1 <= at && at < range.$2);

  /// The end of the covered run containing [at], or [at] when uncovered.
  Duration coveredUntil(Duration at) {
    for (final range in _ranges) {
      if (range.$1 <= at && at < range.$2) return range.$2;
    }
    return at;
  }
}

class EmbeddedExtractionConfig {
  const EmbeddedExtractionConfig({
    this.window = const Duration(seconds: 30),
    this.lookahead = const Duration(seconds: 90),
    this.preroll = const Duration(seconds: 3),
    this.idlePoll = const Duration(seconds: 1),
    this.minEnglishScore = 1,
  });

  /// Media time read by one extraction run.
  final Duration window;

  /// Bandwidth cap: never read more than this far ahead of the playhead.
  final Duration lookahead;

  /// Start this much before the playhead, so the cue on screen is read.
  final Duration preroll;

  /// How often the playhead is checked while the lookahead is full.
  final Duration idlePoll;

  /// Tracks scoring below this are used only when they are safely unlabeled.
  final int minEnglishScore;
}

/// Waits [delay] or until [cancel] fires, whichever is first.
typedef CancellableDelay = Future<void> Function(
  Duration delay,
  CancelToken cancel,
);

Future<void> _defaultDelay(Duration delay, CancelToken cancel) =>
    Future.any(<Future<void>>[
      Future<void>.delayed(delay),
      cancel.whenCancelled,
    ]);

/// The video's own English text track, extracted while it plays: exact
/// timing, delivered as [CueChunk]s from the playhead on.
///
/// Backends are tried in order (stream server route, then FFmpegKit). The
/// extractor stays at most [EmbeddedExtractionConfig.lookahead] ahead of the
/// playhead, keeps track of what it covered, and restarts at the playhead
/// after a seek into an uncovered part. On iOS it never applies (D8:
/// external text subtitles only).
class EmbeddedProgressiveSource implements TranscriptSource {
  EmbeddedProgressiveSource({
    required List<ProgressiveExtractionBackend> backends,
    required this.playhead,
    this.config = const EmbeddedExtractionConfig(),
    CancellableDelay? delay,
    bool Function()? isIos,
  })  : backends = List<ProgressiveExtractionBackend>.unmodifiable(backends),
        _delay = delay ?? _defaultDelay,
        _isIos = isIos ?? (() => Platform.isIOS);

  final List<ProgressiveExtractionBackend> backends;

  /// The player's position.
  final Duration Function() playhead;
  final EmbeddedExtractionConfig config;
  final CancellableDelay _delay;
  final bool Function() _isIos;

  final CoverageSet coverage = CoverageSet();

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
          minScore: config.minEnglishScore);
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
      final identity = SourceIdentity(
        kind: 'embedded',
        locator: 'track:${choice.trackIndex}',
        language: 'en',
        timingTrust: TimingTrust.exact,
        label: choice.title.isEmpty ? 'embedded' : choice.title,
      );
      var unavailable = false;
      await for (final update
          in _extract(context, backend, choice, probe, identity, cancel, () {
        unavailable = true;
      })) {
        yield update;
      }
      if (!unavailable || cancel.isCancelled) return;
      // The route disappeared under us: try the next backend.
      activeBackend = null;
      activeTrack = null;
    }
    if (!cancel.isCancelled) {
      yield SourceFailed(id, reason: 'no extraction backend', notFound: true);
    }
  }

  Stream<TranscriptUpdate> _extract(
    MediaContext context,
    ProgressiveExtractionBackend backend,
    EmbeddedSubtitleTrack track,
    ProbedTracks probe,
    SourceIdentity identity,
    CancelToken cancel,
    void Function() markUnavailable,
  ) async* {
    var duration = probe.duration ?? context.mediaDuration;
    var cursor = _clampZero(_playheadNow(context) - config.preroll);
    while (!cancel.isCancelled) {
      if (duration != null && cursor >= duration) {
        yield CueChunk(id,
            cues: const [],
            identity: identity,
            coveredFrom: cursor,
            coveredTo: duration,
            isFinal: true);
        return;
      }
      final now = _playheadNow(context);
      if (_seekedAway(now, cursor)) {
        cursor = _clampZero(now - config.preroll);
      } else if (coverage.covers(cursor)) {
        cursor = coverage.coveredUntil(cursor);
        continue;
      }
      // Every window opens the video again, so it waits until a whole one
      // (or the rest of the video) fits into the lookahead.
      var end = cursor + config.window;
      if (duration != null && end > duration) end = duration;
      if (end > now + config.lookahead) {
        await _delay(config.idlePoll, cancel);
        continue;
      }
      var window = end - cursor;
      if (window < const Duration(seconds: 1))
        window = const Duration(seconds: 1);

      var windowDone = false;
      var seekedAway = false;
      var reached = cursor;
      try {
        await for (final chunk in backend.extractWindow(
          context,
          track,
          from: cursor,
          window: window,
          probe: probe,
          cancel: cancel,
        )) {
          if (cancel.isCancelled) return;
          duration ??= chunk.mediaDuration;
          if (chunk.coveredTo > reached) reached = chunk.coveredTo;
          windowDone = chunk.windowDone;
          coverage.add(cursor, reached);
          final isFinal = windowDone && duration != null && reached >= duration;
          if (chunk.cues.isEmpty && !isFinal && !windowDone) continue;
          yield CueChunk(id,
              cues: chunk.cues,
              identity: identity,
              coveredFrom: cursor,
              coveredTo: reached,
              isFinal: isFinal);
          if (isFinal) return;
          // The rest of this window can wait; the viewer is elsewhere.
          seekedAway =
              !windowDone && _seekedAway(_playheadNow(context), cursor);
          if (seekedAway) break;
        }
      } on ExtractionUnavailable {
        markUnavailable();
        return;
      } catch (_) {
        if (cancel.isCancelled) return;
        yield SourceFailed(id, reason: 'extraction failed');
        return;
      }
      if (cancel.isCancelled) return;
      if (seekedAway) continue;
      if (!windowDone && reached <= cursor) {
        // Nothing could be read here (network error): give up rather than
        // spin; the resolver falls back to online transcripts.
        yield SourceFailed(id, reason: 'extraction stopped');
        return;
      }
      cursor = windowDone ? cursor + window : reached;
    }
  }

  /// Whether a seek took the playhead [now] to a part that has not been
  /// read, away from the window at [cursor].
  bool _seekedAway(Duration now, Duration cursor) =>
      !coverage.covers(now) &&
      (now < cursor - config.window || now > cursor + config.window);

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
  /// that say English, a matching preferred label, minus forced, commentary,
  /// signs/songs and (slightly) SDH tracks. Tracks tagged with another
  /// language are never used; an unlabeled, generic track is used only when
  /// nothing scores.
  static EmbeddedSubtitleTrack? chooseTrack(
    List<EmbeddedSubtitleTrack> tracks, {
    String preferredLanguage = 'en',
    int minScore = 1,
  }) {
    EmbeddedSubtitleTrack? best;
    var bestScore = -1 << 30;
    EmbeddedSubtitleTrack? unlabeled;
    for (final track in tracks) {
      if (track.isBitmap) continue;
      if (_knownNonEnglish(track)) continue;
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
    if (track.isForced || title.contains('forced')) score -= 400;
    if (title.contains('commentary')) score -= 220;
    if (title.contains('foreign') ||
        title.contains('signs') ||
        title.contains('songs')) {
      score -= 100;
    }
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
    return unknownLanguage && genericTitle && !track.isForced;
  }
}
