import 'dart:async';

import '../core/cancel_token.dart';
import '../core/coverage_set.dart';
import '../core/normalized_cue.dart';
import '../core/source_identity.dart';
import '../core/subtitle_timeline.dart';
import '../store/source_cache.dart';
import 'alignment/anchor_aligner.dart';
import 'media_context.dart';
import 'sources/transcript_source.dart';

/// Schedules [callback] after [delay]; returns a function that cancels it.
typedef ResolverTimerFactory = void Function() Function(
  Duration delay,
  void Function() callback,
);

/// Why a timeline was (re)issued.
enum ResolveReason {
  /// The first usable transcript of the session.
  initial,

  /// A source with better timing trust finished.
  upgrade,

  /// An external transcript was anchor-aligned (D5).
  aligned,

  /// New anchors moved a later segment of an aligned transcript.
  drift,

  /// More cues of the progressively extracted embedded track.
  growth,
}

/// What the resolver reports.
sealed class ResolverEvent {
  const ResolverEvent();
}

/// A timeline to translate and show. Later events replace earlier ones;
/// translations are keyed by text, so nothing already translated is lost.
final class TranscriptResolved extends ResolverEvent {
  const TranscriptResolved({
    required this.timeline,
    required this.source,
    required this.reason,
    required this.sourceId,
    this.alignment = AlignmentParams.identity,
    this.isProgressive = false,
    this.wasUsedForThisFile = false,
  });

  final SubtitleTimeline timeline;
  final SourceIdentity source;
  final ResolveReason reason;
  final String sourceId;
  final AlignmentParams alignment;

  /// The timeline is the part of an embedded track extracted so far; more
  /// will follow. Not worth caching yet.
  final bool isProgressive;

  /// See [FullTranscript.wasUsedForThisFile].
  final bool wasUsedForThisFile;

  TimingTrust get trust => source.timingTrust;

  @override
  String toString() => 'TranscriptResolved(${reason.name}, $sourceId, '
      '${trust.name}, ${timeline.length} cues'
      '${isProgressive ? ', progressive' : ''})';
}

/// The video's subtitle track is a picture format; an online transcript is
/// being used (or looked for) instead.
final class BitmapOnlyDetected extends ResolverEvent {
  const BitmapOnlyDetected(this.codec);

  final String codec;

  @override
  String toString() => 'BitmapOnlyDetected($codec)';
}

/// Every source finished and none produced a transcript.
final class AcquisitionExhausted extends ResolverEvent {
  const AcquisitionExhausted();

  @override
  String toString() => 'AcquisitionExhausted';
}

class SourceResolverConfig {
  const SourceResolverConfig({
    this.addonGrace = const Duration(milliseconds: 600),
    this.growthInterval = const Duration(seconds: 1),
    this.switchLead = const Duration(seconds: 20),
    this.coverageShare = 0.8,
    this.stopEmbeddedOnAligned = true,
    this.leadSourceId,
    this.leadPatience = const Duration(seconds: 20),
  });

  /// How long online (fallback) sources wait for an exact source.
  final Duration addonGrace;

  /// Minimum wall time between two growth re-issues of the progressive
  /// embedded timeline (the first one, and the final one, go at once).
  final Duration growthInterval;

  /// How far ahead of the playhead the embedded lines have to be known
  /// before they replace an online transcript that is on screen already.
  final Duration switchLead;

  /// A full transcript ending after this share of the known media length
  /// covers the episode.
  final double coverageShare;

  /// Stop embedded extraction once an external transcript is aligned
  /// (saves bandwidth). Off, anchors keep arriving for drift updates.
  final bool stopEmbeddedOnAligned;

  /// The exact source that is asked first and alone. The others start when it
  /// has nothing, cannot deliver the whole transcript soon, or is silent for
  /// [leadPatience]. Null: every exact source starts at once.
  final String? leadSourceId;
  final Duration leadPatience;

  SourceResolverConfig withLead(String sourceId) => SourceResolverConfig(
        addonGrace: addonGrace,
        growthInterval: growthInterval,
        switchLead: switchLead,
        coverageShare: coverageShare,
        stopEmbeddedOnAligned: stopEmbeddedOnAligned,
        leadSourceId: sourceId,
        leadPatience: leadPatience,
      );
}

/// Races transcript sources and turns their results into timelines.
///
/// 1. [SourceTier.cache] sources are read first; an `exact` or `aligned`
///    hit ends the race.
/// 2. Every applicable [SourceTier.exact] source (movie hash, sibling
///    files, progressive embedded extraction) starts at once.
/// 3. [SourceTier.fallback] sources (online addons) start after
///    [SourceResolverConfig.addonGrace], or at once when no exact source
///    applies, when they all finish empty, or when the embedded track is a
///    bitmap.
///
/// The first usable transcript is issued straight away so translation can
/// start; better timing replaces it as it arrives (`exact` > `aligned` >
/// `unverified`, and a full transcript over a growing embedded one, unless
/// the rest of that one is only moments away).
class SourceResolver {
  SourceResolver({
    required List<TranscriptSource> sources,
    this.aligner = const AnchorAligner(),
    this.config = const SourceResolverConfig(),
    this.playhead,
    ResolverTimerFactory? timerFactory,
    Duration Function()? monotonicNow,
  })  : sources = List<TranscriptSource>.unmodifiable(sources),
        _timer = timerFactory ?? _dartTimer,
        _now = monotonicNow ?? _stopwatch();

  static void Function() _dartTimer(Duration delay, void Function() cb) =>
      Timer(delay, cb).cancel;

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final List<TranscriptSource> sources;
  final AnchorAligner aligner;
  final SourceResolverConfig config;

  /// The player's position.
  final Duration Function()? playhead;
  final ResolverTimerFactory _timer;
  final Duration Function() _now;

  final StreamController<ResolverEvent> _events =
      StreamController<ResolverEvent>.broadcast();
  final CancelTokenSource _cancel = CancelTokenSource();
  final Map<String, CancelTokenSource> _running = <String, CancelTokenSource>{};
  final Map<String, StreamSubscription<TranscriptUpdate>> _subs =
      <String, StreamSubscription<TranscriptUpdate>>{};
  final Set<String> _started = <String>{};

  MediaContext? _context;
  TranscriptResolved? _current;
  bool _started0 = false;
  bool _fallbackStarted = false;
  bool _settled = false;
  bool _alignedCovering = false;
  bool _exhaustedReported = false;

  /// Sources that found nothing. One that is still running tries again now
  /// and then, but nobody waits for it.
  final Set<String> _foundNothing = <String>{};
  bool _disposed = false;
  bool _bitmapReported = false;
  void Function()? _graceTimer;
  void Function()? _leadTimer;

  /// The exact sources that wait for [SourceResolverConfig.leadSourceId].
  List<TranscriptSource>? _waiting;
  void Function()? _growthTimer;

  // Unverified full transcripts waiting for anchors.
  final List<FullTranscript> _candidates = <FullTranscript>[];
  // Exactly timed cues from the embedded track, keyed by start + text.
  final Map<String, NormalizedCue> _anchors = <String, NormalizedCue>{};
  // The parts of the title they were read from.
  final CoverageSet _read = CoverageSet();
  SourceIdentity? _embeddedIdentity;
  String? _embeddedSourceId;
  bool _embeddedFinal = false;
  Duration? _embeddedDuration;

  /// Every embedded line will be here soon (see
  /// [CueChunk.wholeTrackIsComing]).
  bool _embeddedIsComing = false;
  Duration? _lastGrowthAt;

  /// Something was read that no issued timeline has.
  bool _hasUnissued = false;
  AlignmentResult? _alignment;
  FullTranscript? _alignedCandidate;

  /// Timelines and notices, in order. Broadcast; listen before [start].
  Stream<ResolverEvent> get events => _events.stream;

  /// The timeline in use, if any.
  TranscriptResolved? get current => _current;

  /// The newest alignment of an external transcript, if any.
  AlignmentResult? get alignment => _alignment;

  /// Whether an `exact` transcript covering the title has been issued:
  /// nothing better can come and every source has been stopped.
  bool get isSettled => _settled;

  /// Whether a transcript with `exact` or `aligned` timing covers the
  /// title. Embedded extraction and online sources are stopped then; other
  /// exact sources may still upgrade an aligned one.
  bool get isCovered => _settled || _alignedCovering;

  bool get isDisposed => _disposed;

  /// Ids of sources still running.
  Set<String> get runningSourceIds => Set<String>.unmodifiable(_running.keys);

  /// Ids of sources started so far, in start order.
  List<String> get startedSourceIds => List<String>.unmodifiable(_started);

  final Map<String, String> _outcomes = <String, String>{};

  /// What every source came to so far, by source id, in fixed words.
  Map<String, String> get outcomes => <String, String>{
        for (final source in sources)
          source.id: _outcomes[source.id] ??
              (_running.containsKey(source.id)
                  ? 'searching'
                  : _started.contains(source.id)
                      ? 'nothing'
                      : 'not used'),
      };

  /// Starts the race for [context]. Calling it again does nothing.
  void start(MediaContext context) {
    if (_started0 || _disposed) return;
    _started0 = true;
    _context = context;
    unawaited(_run(context));
  }

  /// Every line of the video's own track is on its way and will be here soon.
  bool get isEmbeddedTrackComing =>
      _embeddedFinal || _embeddedIsComing && _embeddedDuration != null;

  /// Whether the rest of an incomplete [current] can still be expected: a
  /// source is at work, or about to start. Without the length of the title its
  /// own track never counts as complete.
  bool get isRestComing =>
      isSearchingElsewhere ||
      _running.isNotEmpty &&
          !((_current?.isProgressive ?? false) && _embeddedDuration == null);

  /// How long the title is, once its own track was opened.
  Duration? get embeddedDuration => _embeddedDuration;

  /// Whether a source other than the one behind [current] may still find
  /// something.
  bool get isSearchingElsewhere =>
      _waiting != null ||
      _graceTimer != null ||
      _running.keys.any((id) => id != _current?.sourceId && _isLooking(id));

  /// Stops one running source (for example embedded extraction once an
  /// external transcript covers the title).
  void stopSource(String id, [String reason = 'not needed']) {
    final cancel = _running.remove(id);
    cancel?.cancel(reason);
    final sub = _subs.remove(id);
    if (sub != null) unawaited(sub.cancel());
  }

  /// Cancels every source and timer. Safe to call more than once.
  ///
  /// It does not wait for a source that is busy with something it cannot
  /// interrupt, like FFprobe on a slow server or an online search. Whatever
  /// such a source still finds is dropped.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _graceTimer?.call();
    _leadTimer?.call();
    _growthTimer?.call();
    _cancel.cancel('resolver disposed');
    final subs = List<StreamSubscription<TranscriptUpdate>>.of(_subs.values);
    _subs.clear();
    _running.clear();
    for (final sub in subs) {
      unawaited(sub.cancel().catchError((Object _) {}));
    }
    await _events.close();
  }

  Future<void> _run(MediaContext context) async {
    final applicable = <TranscriptSource>[
      for (final source in sources)
        if (_applies(source, context)) source,
    ];

    // Tier 0: the cache, read before anything else starts.
    for (final source in applicable) {
      if (source.tier != SourceTier.cache) continue;
      await _runToEnd(source, context);
      // A cached exact or aligned transcript for this very file is final.
      if (_disposed || _settled || _alignedCovering) return;
    }

    final exact = applicable
        .where((source) => source.tier == SourceTier.exact)
        .toList(growable: false);
    final lead = config.leadSourceId;
    if (lead != null && exact.any((source) => source.id == lead)) {
      _waiting = <TranscriptSource>[
        for (final source in exact)
          if (source.id != lead) source,
      ];
      _leadTimer = _timer(config.leadPatience, _endLead);
      _launch(exact.firstWhere((source) => source.id == lead), context);
      return;
    }
    _startExact(exact, context);
  }

  /// Starts the sources that let the lead go first.
  void _endLead() {
    final waiting = _waiting;
    if (waiting == null) return;
    _waiting = null;
    _leadTimer?.call();
    _leadTimer = null;
    if (_disposed || _settled) return;
    _startExact(waiting, _context!);
  }

  void _startExact(List<TranscriptSource> exact, MediaContext context) {
    for (final source in exact) {
      _launch(source, context);
    }
    if (exact.isEmpty) {
      _startFallback();
    } else {
      _graceTimer = _timer(config.addonGrace, () {
        _graceTimer = null;
        _startFallback();
      });
    }
    _checkExhausted();
  }

  bool _applies(TranscriptSource source, MediaContext context) {
    try {
      return source.appliesTo(context);
    } catch (_) {
      return false;
    }
  }

  Future<void> _runToEnd(TranscriptSource source, MediaContext context) {
    final done = Completer<void>();
    _launch(source, context, onDone: () {
      if (!done.isCompleted) done.complete();
    });
    return done.future;
  }

  void _startFallback() {
    if (_fallbackStarted || _disposed || _settled) return;
    _fallbackStarted = true;
    _graceTimer?.call();
    _graceTimer = null;
    final context = _context!;
    for (final source in sources) {
      if (source.tier != SourceTier.fallback) continue;
      if (!_applies(source, context)) continue;
      _launch(source, context);
    }
    _checkExhausted();
  }

  void _launch(
    TranscriptSource source,
    MediaContext context, {
    void Function()? onDone,
  }) {
    if (_disposed || _started.contains(source.id)) {
      onDone?.call();
      return;
    }
    _started.add(source.id);
    final cancel = CancelTokenSource(parent: _cancel.token);
    _running[source.id] = cancel;
    void finish() {
      _running.remove(source.id);
      _subs.remove(source.id);
      cancel.dispose();
      onDone?.call();
      _afterSourceDone(source);
    }

    void failed(Object error) =>
        _outcomes[source.id] = 'unexpected ${error.runtimeType}';

    Stream<TranscriptUpdate> stream;
    try {
      stream = source.open(context, cancel.token);
    } catch (error) {
      failed(error);
      finish();
      return;
    }
    _subs[source.id] = stream.listen(
      (update) {
        if (_disposed || cancel.isCancelled) return;
        _onUpdate(source, update);
      },
      onError: failed,
      onDone: finish,
      cancelOnError: false,
    );
  }

  void _afterSourceDone(TranscriptSource source) {
    if (_disposed || _settled) return;
    if (source.id == config.leadSourceId) _endLead();
    _afterExact(source);
    if (source.id == _embeddedSourceId && !_embeddedFinal) {
      // Extraction stopped: issue what there is.
      _embeddedIsComing = false;
      if (!_tryAlign()) _issueGrowth(force: true);
    }
    _checkExhausted();
  }

  /// The fallback starts early when no better source is still looking.
  void _afterExact(TranscriptSource source) {
    if (source.tier != SourceTier.exact || _current != null) return;
    if (!sources.any((s) => s.tier == SourceTier.exact && _isLooking(s.id))) {
      _startFallback();
    }
  }

  bool _isLooking(String id) =>
      _running.containsKey(id) && !_foundNothing.contains(id);

  void _checkExhausted() {
    if (_disposed || _current != null || _settled || _exhaustedReported) {
      return;
    }
    if (!_fallbackStarted && _graceTimer != null) return;
    if (_running.keys.any(_isLooking)) return;
    if (!_fallbackStarted) return;
    _exhaustedReported = true;
    _emit(const AcquisitionExhausted());
  }

  void _onUpdate(TranscriptSource source, TranscriptUpdate update) {
    _outcomes[source.id] = switch (update) {
      FullTranscript() || CueChunk() => 'found',
      BitmapTrackDetected(:final codec) => 'pictures, not text ($codec)',
      SourceFailed(:final reason) => reason,
    };
    if (source.id == config.leadSourceId) {
      if (update is CueChunk &&
          update.wholeTrackIsComing &&
          update.mediaDuration != null) {
        // It delivers. If it stops doing so, it says so.
        _leadTimer?.call();
        _leadTimer = null;
      } else if (update is! CueChunk || !update.isFinal) {
        _endLead();
      }
    }
    switch (update) {
      case FullTranscript():
        _onFull(source, update);
      case CueChunk():
        _onChunk(source, update);
      case BitmapTrackDetected():
        if (!_bitmapReported) {
          _bitmapReported = true;
          _emit(BitmapOnlyDetected(update.codec));
        }
        _startFallback();
      case SourceFailed():
        _foundNothing.add(source.id);
        if (source.id == _embeddedSourceId) {
          // The rest is not coming after all, or not soon.
          _embeddedIsComing = false;
          _tryAlign();
        }
        _afterExact(source);
        _checkExhausted();
    }
  }

  void _onFull(TranscriptSource source, FullTranscript update) {
    if (update.cues.isEmpty) return;
    final trust = update.identity.timingTrust;
    if (trust == TimingTrust.unverified) {
      _candidates.add(update);
      if (_current == null) {
        _issue(_unverifiedTimeline(update), update.identity, update.sourceId,
            ResolveReason.initial,
            wasUsedForThisFile: update.wasUsedForThisFile);
      }
      _tryAlign();
      return;
    }
    final current = _current;
    final better = current == null ||
        _rank(trust) > _rank(current.trust) ||
        (current.isProgressive && _rank(trust) >= _rank(TimingTrust.aligned));
    if (!better) return;
    _issue(
      SubtitleTimeline(update.cues),
      update.identity,
      update.sourceId,
      current == null ? ResolveReason.initial : ResolveReason.upgrade,
      alignment: update.alignment ?? AlignmentParams.identity,
    );
    if (!_covers(update.cues)) return;
    if (trust == TimingTrust.exact) {
      _settle();
    } else {
      _coverAligned();
    }
  }

  void _onChunk(TranscriptSource source, CueChunk update) {
    _embeddedIdentity ??= update.identity;
    _embeddedSourceId ??= update.sourceId;
    _embeddedIsComing = update.wholeTrackIsComing;
    _embeddedDuration ??= update.mediaDuration;
    final known = _anchors.length;
    for (final cue in update.cues) {
      // The same object for the same cue, so nothing has to be compared to
      // tell that an issued line is still there.
      _anchors.putIfAbsent(
          '${cue.start.inMicroseconds}|${cue.textKey}', () => cue);
    }
    final further = _read.add(update.coveredFrom, update.coveredTo);
    if (further || _anchors.length > known) _hasUnissued = true;
    if (update.isFinal) _embeddedFinal = true;
    if (_tryAlign()) return;
    final current = _current;
    _issueGrowth(force: current == null || !current.isProgressive);
  }

  /// Whether the embedded lines alone can carry the title from here on, so
  /// that no online transcript has to be fitted to it.
  bool get _embeddedIsEnough {
    if (_embeddedFinal) return true;
    if (!_embeddedIsComing) return false;
    if (_current?.isProgressive ?? true) return true;
    final at = playhead?.call() ?? Duration.zero;
    return _read.coveredUntil(at) - at >= config.switchLead;
  }

  /// Aligns waiting unverified transcripts against the anchors. Returns
  /// true when an aligned timeline was issued.
  bool _tryAlign() {
    if (_anchors.isEmpty || _candidates.isEmpty || _disposed) return false;
    if (_embeddedIsEnough) return false;
    final anchors = _sortedAnchors();
    AlignmentResult? best;
    FullTranscript? bestCandidate;
    for (final candidate in List<FullTranscript>.of(_candidates)) {
      final result = aligner.align(candidate.cues, anchors);
      if (result.verdict == AlignmentVerdict.rejected) {
        _candidates.remove(candidate);
        continue;
      }
      if (result.verdict != AlignmentVerdict.aligned) continue;
      if (best == null ||
          result.anchorCount > best.anchorCount ||
          (result.anchorCount == best.anchorCount &&
              result.medianResidual! < best.medianResidual!)) {
        best = result;
        bestCandidate = candidate;
      }
    }
    if (best == null || bestCandidate == null) {
      final current = _current;
      // The transcript on screen was rejected: show the exact embedded cues.
      if (current != null &&
          current.trust == TimingTrust.unverified &&
          !current.isProgressive &&
          !_candidates.any((c) => c.identity == current.source)) {
        _issueGrowth(force: true);
        return true;
      }
      return false;
    }
    final previous = _alignment;
    final sameCandidate = identical(_alignedCandidate, bestCandidate);
    _alignment = best;
    _alignedCandidate = bestCandidate;
    final current = _current;
    final ResolveReason reason;
    if (current != null &&
        current.trust == TimingTrust.aligned &&
        sameCandidate) {
      if (previous != null && _sameSegments(previous, best)) {
        _afterAligned(bestCandidate);
        return true;
      }
      reason = ResolveReason.drift;
    } else if (current != null &&
        !current.isProgressive &&
        _rank(current.trust) > _rank(TimingTrust.aligned)) {
      return false;
    } else {
      reason = ResolveReason.aligned;
    }
    _issue(
      SubtitleTimeline(best.apply(bestCandidate.cues)),
      bestCandidate.identity.copyWith(timingTrust: TimingTrust.aligned),
      bestCandidate.sourceId,
      reason,
      alignment: best.params,
    );
    _afterAligned(bestCandidate);
    return true;
  }

  void _afterAligned(FullTranscript transcript) {
    // The video's own lines are better still, and will be there in moments.
    if (_embeddedIsComing) return;
    if (config.stopEmbeddedOnAligned && _covers(transcript.cues)) {
      _coverAligned();
    }
  }

  static bool _sameSegments(AlignmentResult a, AlignmentResult b) {
    if (a.segments.length != b.segments.length) return false;
    for (var i = 0; i < a.segments.length; i++) {
      final x = a.segments[i];
      final y = b.segments[i];
      if ((x.offset - y.offset).abs() > const Duration(milliseconds: 40) ||
          (x.scale - y.scale).abs() > 1e-6) {
        return false;
      }
    }
    return true;
  }

  void _issueGrowth({bool force = false}) {
    final identity = _embeddedIdentity;
    if (identity == null ||
        _anchors.isEmpty ||
        _disposed ||
        _settled ||
        _alignedCovering) {
      return;
    }
    if (!_hasUnissued && !force && !_embeddedFinal) return;
    final current = _current;
    if (current != null &&
        !current.isProgressive &&
        !_embeddedIsEnough &&
        _rank(current.trust) >= _rank(TimingTrust.aligned)) {
      return;
    }
    if (current != null &&
        current.trust == TimingTrust.unverified &&
        !current.isProgressive &&
        !_embeddedIsEnough &&
        _candidates.any((c) => c.identity == current.source)) {
      // Keep the full (still unverified) transcript on screen while
      // anchors are collected; it can be translated far ahead.
      return;
    }
    final now = _now();
    final last = _lastGrowthAt;
    if (!force && !_embeddedFinal && last != null) {
      final left = config.growthInterval - (now - last);
      if (left > Duration.zero) {
        _growthTimer ??= _timer(left, () {
          _growthTimer = null;
          _issueGrowth();
        });
        return;
      }
    }
    if (!_hasUnissued &&
        current != null &&
        current.isProgressive &&
        !_embeddedFinal) {
      return;
    }
    _growthTimer?.call();
    _growthTimer = null;
    _lastGrowthAt = now;
    _hasUnissued = false;
    _issue(
      SubtitleTimeline(_sortedAnchors(), read: _embeddedFinal ? null : _read),
      identity.copyWith(timingTrust: TimingTrust.exact),
      _embeddedSourceId ?? 'embedded',
      current == null
          ? ResolveReason.initial
          : (current.isProgressive
              ? ResolveReason.growth
              : ResolveReason.upgrade),
      isProgressive: !_embeddedFinal,
    );
    if (_embeddedFinal) _settle();
  }

  List<NormalizedCue> _sortedAnchors() =>
      _anchors.values.toList()..sort((a, b) => a.start.compareTo(b.start));

  SubtitleTimeline _unverifiedTimeline(FullTranscript update) {
    final duration = _context?.mediaDuration;
    if (duration == null || update.cues.isEmpty) {
      return SubtitleTimeline(update.cues);
    }
    var end = Duration.zero;
    for (final cue in update.cues) {
      if (cue.end > end) end = cue.end;
    }
    final scale = AnchorAligner.fpsScaleHint(
      transcriptEnd: end,
      mediaDuration: duration,
    );
    if (scale == null) return SubtitleTimeline(update.cues);
    final hinted = AlignmentResult(
      verdict: AlignmentVerdict.unverified,
      scale: scale,
      offset: Duration.zero,
      medianResidual: null,
      pairs: const <AnchorPair>[],
    );
    return SubtitleTimeline(hinted.apply(update.cues));
  }

  bool _covers(List<NormalizedCue> cues) {
    final duration = _context?.mediaDuration;
    if (duration == null || duration <= Duration.zero) return true;
    var end = Duration.zero;
    for (final cue in cues) {
      if (cue.end > end) end = cue.end;
    }
    return end.inMicroseconds >= duration.inMicroseconds * config.coverageShare;
  }

  /// An aligned external transcript covers the title: stop embedded
  /// extraction (bandwidth) and online sources. Other exact sources keep
  /// running and may still upgrade it.
  void _coverAligned() {
    if (_alignedCovering || _settled) return;
    _alignedCovering = true;
    _growthTimer?.call();
    _growthTimer = null;
    _graceTimer?.call();
    _graceTimer = null;
    _fallbackStarted = true;
    final embedded = _embeddedSourceId;
    if (embedded != null) stopSource(embedded, 'aligned transcript covers');
    for (final source in sources) {
      if (source.tier == SourceTier.fallback) {
        stopSource(source.id, 'aligned transcript covers');
      }
    }
  }

  /// Nothing better can come: stop every other source.
  void _settle() {
    if (_settled) return;
    _settled = true;
    _waiting = null;
    _leadTimer?.call();
    _leadTimer = null;
    _graceTimer?.call();
    _graceTimer = null;
    _growthTimer?.call();
    _growthTimer = null;
    for (final id in List<String>.of(_running.keys)) {
      stopSource(id, 'settled');
    }
  }

  void _issue(
    SubtitleTimeline timeline,
    SourceIdentity identity,
    String sourceId,
    ResolveReason reason, {
    AlignmentParams alignment = AlignmentParams.identity,
    bool isProgressive = false,
    bool wasUsedForThisFile = false,
  }) {
    if (_disposed) return;
    final event = TranscriptResolved(
      timeline: timeline,
      source: identity,
      reason: reason,
      sourceId: sourceId,
      alignment: alignment,
      isProgressive: isProgressive,
      wasUsedForThisFile: wasUsedForThisFile,
    );
    _current = event;
    _emit(event);
  }

  void _emit(ResolverEvent event) {
    if (_disposed || _events.isClosed) return;
    _events.add(event);
  }

  static int _rank(TimingTrust trust) => switch (trust) {
        TimingTrust.exact => 3,
        TimingTrust.aligned => 2,
        TimingTrust.unverified => 1,
      };
}
