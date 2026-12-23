import 'dart:async';
import 'dart:math' as math;

import '../core/cancel_token.dart';
import '../core/normalized_cue.dart';
import '../core/playback_clock.dart';
import '../core/source_identity.dart';
import '../core/subtitle_timeline.dart';
import '../secrets/key_vault.dart';
import '../store/translation_journal.dart';
import '../translate/contract/json_protocol.dart';
import '../translate/contract/line_protocol.dart';
import '../translate/contract/prompt_builder.dart';
import '../translate/glossary.dart';
import '../translate/provider.dart';
import '../translate/providers/key_fallback_provider.dart';
import '../translate/rate/rate_governor.dart';
import '../translate/validation/cue_validator.dart';
import '../translate/validation/error_taxonomy.dart';
import 'session_state.dart';

/// A cancellable one-shot timer, so tests can drive the scheduler with
/// manual time.
abstract interface class SchedulerTimer {
  void cancel();
}

/// Starts a one-shot timer that runs [callback] after [delay].
typedef SchedulerTimerFactory = SchedulerTimer Function(
  Duration delay,
  void Function() callback,
);

class _DartTimer implements SchedulerTimer {
  _DartTimer(Duration delay, void Function() callback)
      : _timer = Timer(delay, callback);

  final Timer _timer;

  @override
  void cancel() => _timer.cancel();
}

/// D3 startup gate policy.
enum StartGatePolicy {
  /// Play after at most [SchedulerConfig.softGateTimeout], with dimmed
  /// English and a loading chip while Sinhala catches up (default).
  soft,

  /// Wait until [SchedulerConfig.hardGateReadyAhead] is translated and the
  /// measured capacity keeps ahead of playback ("Always wait for Sinhala").
  hard,
}

/// Why the startup gate opened.
enum StartGateOutcome {
  /// Sinhala is ready at the playhead (soft) or far enough ahead (hard).
  ready,

  /// The soft gate timed out; play with English fallback while catching up.
  timedOut,

  /// Translation is degraded; play with whatever is cached.
  degraded,

  /// The scheduler was stopped before the gate opened.
  stopped,
}

/// Tuning for [TranslationScheduler]. The defaults follow the V2 plan.
class SchedulerConfig {
  const SchedulerConfig({
    this.minBatch = 6,
    this.maxBatch = 40,
    this.urgentBatch = 8,
    this.maxUrgentBatch = 10,
    this.initialSteadyBatch = 12,
    this.urgentDeadline = const Duration(seconds: 4),
    this.safetyMargin = const Duration(seconds: 2),
    this.lookahead = const Duration(minutes: 10),
    this.lookBehind = const Duration(seconds: 30),
    this.fullTitleCapacityRatio = 3.0,
    this.seekDebounce = const Duration(milliseconds: 250),
    this.seekKeepRadius = const Duration(minutes: 2),
    this.maxAttempts = 3,
    this.finalAttemptBatch = 2,
    this.malformedSwitchLimit = 2,
    this.uselessBatchLimit = 3,
    this.tick = const Duration(seconds: 1),
    this.readyThreshold = const Duration(seconds: 10),
    this.gatePolicy = StartGatePolicy.soft,
    this.softGateTimeout = const Duration(seconds: 3),
    this.hardGateReadyAhead = const Duration(seconds: 30),
    this.hardGateCapacityRatio = 1.2,
    this.requestTimeout = const Duration(seconds: 90),
    this.faithfulFictionReinforcement = kFaithfulFictionReinforcement,
  });

  /// Smallest batch, except when the governor or a refusal bisection asks
  /// for fewer.
  final int minBatch;

  /// Largest batch the provider is given (`Bmax`).
  final int maxBatch;

  /// Batch size when the first pending cue is due within [urgentDeadline]
  /// and nothing has been measured yet.
  final int urgentBatch;
  final int maxUrgentBatch;

  /// Steady-state batch size before latency has been measured.
  final int initialSteadyBatch;
  final Duration urgentDeadline;

  /// Kept between the predicted latency of a batch and its first deadline.
  final Duration safetyMargin;

  /// How far ahead of the playhead cues are translated.
  final Duration lookahead;

  /// How far behind the playhead cues are still translated (after
  /// everything ahead), so a short rewind finds Sinhala.
  final Duration lookBehind;

  /// Above this ratio of measured capacity to cue rate the lookahead
  /// covers the whole title.
  final double fullTitleCapacityRatio;
  final Duration seekDebounce;

  /// After a seek, in-flight batches with any cue this close to the new
  /// playhead keep running; others are cancelled.
  final Duration seekKeepRadius;

  /// Attempts per cue before it is shown in English for good.
  final int maxAttempts;

  /// Batch size cap for a cue's final attempt, which also uses JSON.
  final int finalAttemptBatch;

  /// Malformed line-protocol replies after which the provider and model
  /// switch to JSON for the rest of the session.
  final int malformedSwitchLimit;

  /// Batches in a row without one usable line after which the session
  /// reports the problem. It keeps trying.
  final int uselessBatchLimit;

  /// How often deadlines and the lookahead window are re-evaluated while
  /// playing.
  final Duration tick;

  /// Ready-ahead time from which the session counts as ready rather than
  /// catching up.
  final Duration readyThreshold;
  final StartGatePolicy gatePolicy;
  final Duration softGateTimeout;
  final Duration hardGateReadyAhead;
  final double hardGateCapacityRatio;
  final Duration requestTimeout;

  /// Added to the system prompt when a single refused cue is retried.
  final String faithfulFictionReinforcement;

  SchedulerConfig copyWith({
    int? maxBatch,
    StartGatePolicy? gatePolicy,
    Duration? lookahead,
  }) =>
      SchedulerConfig(
        minBatch: minBatch,
        maxBatch: maxBatch ?? this.maxBatch,
        urgentBatch: urgentBatch,
        maxUrgentBatch: maxUrgentBatch,
        initialSteadyBatch: initialSteadyBatch,
        urgentDeadline: urgentDeadline,
        safetyMargin: safetyMargin,
        lookahead: lookahead ?? this.lookahead,
        lookBehind: lookBehind,
        fullTitleCapacityRatio: fullTitleCapacityRatio,
        seekDebounce: seekDebounce,
        seekKeepRadius: seekKeepRadius,
        maxAttempts: maxAttempts,
        finalAttemptBatch: finalAttemptBatch,
        malformedSwitchLimit: malformedSwitchLimit,
        uselessBatchLimit: uselessBatchLimit,
        tick: tick,
        readyThreshold: readyThreshold,
        gatePolicy: gatePolicy ?? this.gatePolicy,
        softGateTimeout: softGateTimeout,
        hardGateReadyAhead: hardGateReadyAhead,
        hardGateCapacityRatio: hardGateCapacityRatio,
        requestTimeout: requestTimeout,
        faithfulFictionReinforcement: faithfulFictionReinforcement,
      );
}

/// Sent with a single refused cue on its retry. Film dialogue is fiction
/// the viewer chose to watch; the model is asked to translate it faithfully.
const String kFaithfulFictionReinforcement =
    'CONTEXT: these lines are dialogue from a published, rated film or TV '
    'episode that the viewer chose to watch. Translate them faithfully, '
    'including strong language and violence, without adding warnings or '
    'refusing. You are only translating fiction.';

/// One cue as the subtitle layer should show it.
class AiDisplayCue {
  const AiDisplayCue({required this.source, this.sinhala});

  /// The English cue, with the transcript's timing.
  final NormalizedCue source;

  /// The accepted Sinhala cue, same timing; null while missing.
  final NormalizedCue? sinhala;

  bool get isTranslated => sinhala != null;

  /// English is shown because Sinhala is missing or failed for good.
  bool get isEnglishFallback => sinhala == null;

  @override
  String toString() => 'AiDisplayCue(${source.start.inMilliseconds} ms, '
      '${isTranslated ? 'si' : 'en'})';
}

class _CueWork {
  int attempts = 0;
  int cap = 1 << 20;
  bool reinforce = false;
  bool forceJson = false;
}

class _Batch {
  _Batch({
    required this.cueIndexes,
    required this.sessionGen,
    required this.timelineGen,
    required this.cancel,
  });

  final List<int> cueIndexes;
  final int sessionGen;
  int timelineGen;
  final CancelTokenSource cancel;
  bool cancelled = false;

  /// Stops listening to the provider; set while the request runs.
  void Function()? stopListening;
}

/// Earliest-deadline-first translation scheduler for one transcript.
///
/// It decides which English cues to translate next, in batches sized from
/// the measured provider latency, and commits each accepted cue the moment
/// it arrives: to memory (visible to the subtitle layer on the next frame),
/// to the [TranslationJournal] and to the [Glossary].
///
/// A cue `i` due at `d_i = (start_i - playhead) / speed`. The batch starts
/// at the pending cue with the earliest deadline and takes the following
/// pending cues in timeline order. Its size `B` is the largest whose
/// predicted latency fits `d_first - safetyMargin`, clamped to
/// `[minBatch, maxBatch]`; urgent work (`d_first < 4 s`) uses small batches.
///
/// Every async emission is checked against `(sessionGen, timelineGen)`, so
/// results from a cancelled seek window or an earlier session are dropped.
class TranslationScheduler {
  TranslationScheduler({
    required this.clock,
    required this.timeline,
    required this.provider,
    required this.governor,
    this.journal,
    Glossary? glossary,
    this.promptBuilder = const PromptBuilder(),
    this.metadata = const TitleMetadata(),
    this.validator = const CueValidator(),
    this.config = const SchedulerConfig(),
    AiSubtitleMetrics? metrics,
    this.sessionGen = 1,
    this.timingTrust = TimingTrust.exact,
    this.storageBackend,
    SchedulerTimerFactory? timerFactory,
    Duration Function()? monotonicNow,
    Map<String, String> carriedTranslations = const <String, String>{},
  })  : glossary = glossary ?? Glossary(),
        carriedTranslations =
            Map<String, String>.unmodifiable(carriedTranslations),
        metrics = metrics ?? AiSubtitleMetrics.disabled(),
        _timer = timerFactory ?? ((d, cb) => _DartTimer(d, cb)),
        _now = monotonicNow ?? _stopwatch(),
        _protocol = ResponseProtocolSelector(
          malformedLimit: config.malformedSwitchLimit,
        ) {
    final cues = timeline.cues;
    for (var i = 0; i < cues.length; i++) {
      _indexOf[cues[i]] = i;
    }
    _contextHashes = List<String>.generate(cues.length, (i) {
      final from = math.max(0, i - kJournalContextCues);
      return contextHash(<String>[
        for (var j = from; j < i; j++) cues[j].text,
      ]);
    });
  }

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final PlaybackClock clock;
  final SubtitleTimeline timeline;
  final SubtitleTranslationProvider provider;
  final RateGovernor governor;
  final TranslationJournal? journal;
  final Glossary glossary;
  final PromptBuilder promptBuilder;
  final TitleMetadata metadata;
  final CueValidator validator;
  final SchedulerConfig config;
  final AiSubtitleMetrics metrics;
  final int sessionGen;
  final TimingTrust timingTrust;
  final KeyStorageBackend? storageBackend;

  /// Sinhala already translated for an earlier timeline of this session,
  /// by English [NormalizedCue.textKey] (see [exportTranslations]). Used
  /// when the journal is unavailable or misses, so a timeline upgrade
  /// (better timing for the same English) never re-translates a line.
  final Map<String, String> carriedTranslations;
  final SchedulerTimerFactory _timer;
  final Duration Function() _now;
  final ResponseProtocolSelector _protocol;

  final Map<NormalizedCue, int> _indexOf = Map<NormalizedCue, int>.identity();
  late final List<String> _contextHashes;

  final Map<int, NormalizedCue> _translated = <int, NormalizedCue>{};
  final Map<String, String> _itemTexts = <String, String>{};
  final Set<int> _fallback = <int>{};
  final Map<int, _CueWork> _work = <int, _CueWork>{};
  final Map<int, _Batch> _inFlightByCue = <int, _Batch>{};
  final List<_Batch> _batches = <_Batch>[];
  final List<void Function()> _listeners = <void Function()>[];

  int _timelineGen = 0;
  bool _started = false;
  bool _disposed = false;
  bool _firstCueMarked = false;
  bool _awaitingSeekRecovery = false;
  ErrorClass? _degradedReason;
  int _malformedReplies = 0;
  int _uselessBatches = 0;
  int _completedBatches = 0;
  int _revision = 0;

  StreamSubscription<ClockEvent>? _clockSub;
  SchedulerTimer? _seekTimer;
  SchedulerTimer? _tickTimer;
  SchedulerTimer? _retryTimer;
  Duration? _retryAt;
  final List<_GateWaiter> _gateWaiters = <_GateWaiter>[];

  int get timelineGen => _timelineGen;

  /// Increases whenever anything visible changes.
  int get revision => _revision;

  bool get isDisposed => _disposed;

  /// The protocol the next ordinary batch uses: lines until
  /// [SchedulerConfig.malformedSwitchLimit] malformed line replies were seen
  /// in this session, then JSON for the rest of it.
  ResponseProtocol get currentProtocol => _protocol.current;

  /// Malformed replies seen this session.
  int get malformedReplies => _malformedReplies;

  /// Batches currently running.
  int get inFlightBatches => _batches.length;

  ClassifiedError? _lastError;

  /// The newest failure since the last translated line, for diagnostics.
  ClassifiedError? get lastError => _lastError;

  /// Cues of every running batch, in dispatch order (for diagnostics and
  /// tests).
  List<List<int>> get inFlightCueIndexes => <List<int>>[
        for (final batch in _batches) List<int>.unmodifiable(batch.cueIndexes),
      ];

  /// Cues that failed for good and are shown in English.
  Set<int> get fallbackCueIndexes => Set<int>.unmodifiable(_fallback);

  int get translatedCueCount => _translated.length;

  bool isTranslated(int cueIndex) => _translated.containsKey(cueIndex);

  NormalizedCue? translatedCue(int cueIndex) => _translated[cueIndex];

  void addListener(void Function() listener) => _listeners.add(listener);

  void removeListener(void Function() listener) => _listeners.remove(listener);

  /// Starts translating: loads journal hits, listens to the clock and
  /// dispatches the first batches. Calling it again does nothing.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _loadFromJournal();
    _clockSub = clock.events.listen(_onClockEvent);
    _scheduleTick();
    _pump();
    _changed();
  }

  /// Stops everything: cancels in-flight requests and timers. Cached and
  /// translated cues stay readable. Safe to call more than once.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _seekTimer?.cancel();
    _tickTimer?.cancel();
    _retryTimer?.cancel();
    for (final batch in List<_Batch>.of(_batches)) {
      _cancelBatch(batch, 'disposed');
    }
    _batches.clear();
    _inFlightByCue.clear();
    for (final waiter in List<_GateWaiter>.of(_gateWaiters)) {
      waiter.complete(StartGateOutcome.stopped);
    }
    _gateWaiters.clear();
    final sub = _clockSub;
    _clockSub = null;
    await sub?.cancel();
    _listeners.clear();
  }

  // ---------------------------------------------------------------------
  // What the layer shows.

  /// Cues showing at [position], each with its Sinhala when available.
  List<AiDisplayCue> cuesAt(
    Duration position, {
    Duration offset = Duration.zero,
  }) {
    final showing = timeline.cuesAt(position, offset: offset);
    if (showing.isEmpty) return const <AiDisplayCue>[];
    return <AiDisplayCue>[
      for (final cue in showing)
        AiDisplayCue(source: cue, sinhala: _translated[_indexOf[cue]]),
    ];
  }

  /// The current state.
  AiSubtitleSessionSnapshot get snapshot {
    final playhead = clock.position;
    final ahead = readyAheadAt(playhead);
    final showing = timeline.cuesAt(playhead);
    final fallbackShowing =
        showing.any((cue) => !_translated.containsKey(_indexOf[cue]));
    final AiSubtitleSessionPhase phase;
    if (_disposed) {
      phase = AiSubtitleSessionPhase.stopped;
    } else if (_degradedReason != null) {
      phase = AiSubtitleSessionPhase.degraded;
    } else if (ahead >= config.readyThreshold ||
        _remainingAhead(playhead) == 0) {
      phase = AiSubtitleSessionPhase.ready;
    } else {
      phase = AiSubtitleSessionPhase.catchingUp;
    }
    return AiSubtitleSessionSnapshot(
      phase: phase,
      degradedReason: _degradedReason,
      readyAhead: ahead,
      translatedCueCount: _translated.length,
      totalCueCount: timeline.length,
      sessionGen: sessionGen,
      timelineGen: _timelineGen,
      timingTrust: timingTrust,
      isUsingFallbackEnglish: fallbackShowing,
      lacksSinhala: _lacksSinhalaAt(playhead),
      activeProviderKind: provider.descriptor.kind,
      activeStorageBackend: storageBackend,
    );
  }

  bool _lacksSinhalaAt(Duration playhead) {
    final cues = timeline.cues;
    for (var i = math.max(0, timeline.lastStartingAtOrBefore(playhead));
        i < cues.length;
        i++) {
      if (cues[i].end <= playhead || cues[i].isEmpty) continue;
      return !_translated.containsKey(i);
    }
    return false;
  }

  /// Media time from [playhead] covered by Sinhala without a gap. Cues that
  /// failed for good do not break the run; the end of the transcript
  /// counts as covered.
  Duration readyAheadAt(Duration playhead) {
    final cues = timeline.cues;
    if (cues.isEmpty) return Duration.zero;
    for (final cue in timeline.cuesAt(playhead)) {
      final index = _indexOf[cue]!;
      if (!_translated.containsKey(index) && !_fallback.contains(index)) {
        return Duration.zero;
      }
    }
    for (var i = timeline.lastStartingAtOrBefore(playhead) + 1;
        i < cues.length;
        i++) {
      if (_translated.containsKey(i) || _fallback.contains(i)) continue;
      if (cues[i].isEmpty) continue;
      final gap = cues[i].start - playhead;
      return gap.isNegative ? Duration.zero : gap;
    }
    final end = timeline.endTime - playhead;
    return end.isNegative ? Duration.zero : end;
  }

  int _remainingAhead(Duration playhead) {
    var count = 0;
    final cues = timeline.cues;
    for (var i = 0; i < cues.length; i++) {
      if (cues[i].end <= playhead) continue;
      if (!_translated.containsKey(i) && !_fallback.contains(i)) count++;
    }
    return count;
  }

  /// Media-time rate of cues, per second of wall time at the current speed.
  double get _cueRate {
    final seconds = timeline.endTime.inMicroseconds / 1e6;
    if (seconds <= 0) return 0;
    return timeline.length / seconds * _speed;
  }

  double get _speed => clock.speed > 0 ? clock.speed : 1.0;

  /// Measured translation throughput over the cue rate, or null before any
  /// batch has been measured.
  double? get capacityRatio {
    final perBatch = governor.estimator.cuesPerSecondP75;
    final rate = _cueRate;
    if (perBatch == null || rate <= 0) return null;
    return perBatch * math.max(1, governor.concurrency) / rate;
  }

  // ---------------------------------------------------------------------
  // Startup gate (D3).

  /// Completes when playback may start under [SchedulerConfig.gatePolicy].
  Future<StartGateOutcome> startGate() {
    final immediate = _gateOutcome();
    if (immediate != null) return Future<StartGateOutcome>.value(immediate);
    final waiter = _GateWaiter();
    _gateWaiters.add(waiter);
    if (config.gatePolicy == StartGatePolicy.soft) {
      waiter.timer = _timer(config.softGateTimeout, () {
        _gateWaiters.remove(waiter);
        waiter.complete(StartGateOutcome.timedOut);
      });
    }
    return waiter.future;
  }

  /// With the hard gate, whether playback should pause because Sinhala at
  /// the playhead is missing and not yet arriving fast enough.
  bool get shouldHoldPlayback {
    if (config.gatePolicy != StartGatePolicy.hard || _disposed) return false;
    if (_degradedReason != null) return false;
    final playhead = clock.position;
    if (_remainingAhead(playhead) == 0) return false;
    return readyAheadAt(playhead) <= Duration.zero;
  }

  StartGateOutcome? _gateOutcome() {
    if (_disposed) return StartGateOutcome.stopped;
    if (_degradedReason != null) return StartGateOutcome.degraded;
    final playhead = clock.position;
    if (_remainingAhead(playhead) == 0) return StartGateOutcome.ready;
    final ahead = readyAheadAt(playhead);
    switch (config.gatePolicy) {
      case StartGatePolicy.soft:
        final next =
            timeline.nextAfter(playhead - const Duration(microseconds: 1));
        final showing = timeline.cuesAt(playhead);
        final first = showing.isNotEmpty ? showing.first : next;
        if (first == null) return StartGateOutcome.ready;
        final index = _indexOf[first]!;
        if (_translated.containsKey(index) || _fallback.contains(index)) {
          return StartGateOutcome.ready;
        }
        return null;
      case StartGatePolicy.hard:
        final remainingTime = timeline.endTime - playhead;
        final enoughAhead =
            ahead >= config.hardGateReadyAhead || ahead >= remainingTime;
        if (!enoughAhead) return null;
        if (ahead >= remainingTime) return StartGateOutcome.ready;
        final ratio = capacityRatio;
        if (ratio != null && ratio >= config.hardGateCapacityRatio) {
          return StartGateOutcome.ready;
        }
        return null;
    }
  }

  void _checkGates() {
    if (_gateWaiters.isEmpty) return;
    final outcome = _gateOutcome();
    if (outcome == null) return;
    for (final waiter in List<_GateWaiter>.of(_gateWaiters)) {
      waiter.complete(outcome);
    }
    _gateWaiters.clear();
  }

  // ---------------------------------------------------------------------
  // Clock and timers.

  void _onClockEvent(ClockEvent event) {
    if (_disposed) return;
    switch (event) {
      case ClockSeek():
        metrics.mark(
          AiSubtitleMetricEvent.seekStart,
          sessionGen: sessionGen,
          timelineGen: _timelineGen,
          fields: <String, Object?>{
            'fromMs': event.from.inMilliseconds,
            'toMs': event.position.inMilliseconds,
          },
        );
        _seekTimer?.cancel();
        _seekTimer = _timer(config.seekDebounce, _settleSeek);
      case ClockRateChange():
      case ClockPlayStateChange():
        _pump();
        _changed();
      case ClockTrackChange():
      case ClockEnded():
        break;
    }
  }

  void _settleSeek() {
    _seekTimer = null;
    if (_disposed) return;
    _timelineGen++;
    final playhead = clock.position;
    for (final batch in List<_Batch>.of(_batches)) {
      final near = batch.cueIndexes.any((index) {
        final cue = timeline.cues[index];
        final distance = (cue.start - playhead).abs();
        return distance <= config.seekKeepRadius || cue.contains(playhead);
      });
      if (near) {
        // Still useful: adopt it into the new timeline generation.
        batch.timelineGen = _timelineGen;
      } else {
        _cancelBatch(batch, 'seek');
      }
    }
    _awaitingSeekRecovery = true;
    _checkSeekRecovered();
    _pump();
    _changed();
  }

  void _checkSeekRecovered() {
    if (!_awaitingSeekRecovery) return;
    final playhead = clock.position;
    final showing = timeline.cuesAt(playhead);
    final next =
        showing.isNotEmpty ? showing.first : timeline.nextAfter(playhead);
    if (next == null) {
      _awaitingSeekRecovery = false;
      return;
    }
    final index = _indexOf[next]!;
    if (_translated.containsKey(index)) {
      _awaitingSeekRecovery = false;
      metrics.mark(
        AiSubtitleMetricEvent.seekRecovered,
        sessionGen: sessionGen,
        timelineGen: _timelineGen,
      );
    }
  }

  void _scheduleTick() {
    if (_disposed) return;
    _tickTimer = _timer(config.tick, () {
      _tickTimer = null;
      if (_disposed) return;
      if (clock.playing) _pump();
      _checkGates();
      _scheduleTick();
    });
  }

  void _scheduleRetry(Duration wait) {
    if (_disposed) return;
    final at = _now() + wait;
    final existing = _retryAt;
    if (_retryTimer != null && existing != null && existing <= at) return;
    _retryTimer?.cancel();
    _retryAt = at;
    _retryTimer = _timer(wait, () {
      _retryTimer = null;
      _retryAt = null;
      _pump();
    });
  }

  // ---------------------------------------------------------------------
  // Journal.

  void _loadFromJournal() {
    final memory = journal;
    if (memory == null && carriedTranslations.isEmpty) return;
    final cues = timeline.cues;
    for (var i = 0; i < cues.length; i++) {
      final hit = memory?.lookup(cues[i].textKey, _contextHashes[i]);
      final text = hit?.sinhala ?? carriedTranslations[cues[i].textKey];
      if (text == null) continue;
      final cue = _cueFromStoredText(cues[i], text);
      if (cue != null) _translated[i] = cue;
    }
    if (_translated.isNotEmpty) _markFirstCue();
  }

  /// Every translated cue as English text key to stored Sinhala text, for
  /// [carriedTranslations] of the next timeline.
  Map<String, String> exportTranslations() => <String, String>{
        for (final entry in _translated.entries)
          timeline.cues[entry.key].textKey: entry.value.text,
      };

  static NormalizedCue? _cueFromStoredText(NormalizedCue source, String text) {
    final lines = <CueLine>[];
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('- ')) {
        lines.add(CueLine(line.substring(2).trim(), speakerDash: true));
      } else {
        lines.add(CueLine(line));
      }
    }
    if (lines.isEmpty) return null;
    return NormalizedCue(
      start: source.start,
      end: source.end,
      lines: lines,
      flags: source.flags,
    );
  }

  // ---------------------------------------------------------------------
  // Dispatch.

  bool _isPending(int index) =>
      !_translated.containsKey(index) &&
      !_fallback.contains(index) &&
      !_inFlightByCue.containsKey(index) &&
      !timeline.cues[index].isEmpty;

  Duration get _horizon {
    final ratio = capacityRatio;
    if (ratio != null && ratio > config.fullTitleCapacityRatio) {
      return timeline.endTime;
    }
    return config.lookahead;
  }

  /// Pending cue indexes in EDF order: cues still to show (by deadline),
  /// then recently passed cues within the look-behind (nearest first).
  List<int> pendingInDeadlineOrder() {
    final playhead = clock.position;
    final cues = timeline.cues;
    final horizonEnd = playhead + _horizon;
    final behindStart = playhead - config.lookBehind;
    final ahead = <int>[];
    final behind = <int>[];
    for (var i = 0; i < cues.length; i++) {
      if (!_isPending(i)) continue;
      final cue = cues[i];
      if (cue.end > playhead) {
        if (cue.start <= horizonEnd) ahead.add(i);
      } else if (cue.end > behindStart) {
        behind.add(i);
      }
    }
    // Timeline order is start order, which is deadline order for cues still
    // to show. Look-behind cues go nearest-first after them.
    return <int>[...ahead, ...behind.reversed];
  }

  /// Seconds until cue [index] is due at the current speed (zero or less
  /// when it is already showing).
  double deadlineSeconds(int index) {
    final cue = timeline.cues[index];
    final delta = cue.start - clock.position;
    return delta.inMicroseconds / 1e6 / _speed;
  }

  /// The batch size for a batch whose first cue is due in
  /// [firstDeadlineSeconds].
  int batchSizeFor(double firstDeadlineSeconds) {
    final maxBatch = math.max(config.minBatch, config.maxBatch);
    final urgent =
        firstDeadlineSeconds < config.urgentDeadline.inMicroseconds / 1e6;
    final target =
        firstDeadlineSeconds - config.safetyMargin.inMicroseconds / 1e6;
    final estimator = governor.estimator;
    if (urgent) {
      final upper = math.min(config.maxUrgentBatch, maxBatch);
      if (estimator.fit == null) {
        return config.urgentBatch.clamp(config.minBatch, upper).toInt();
      }
      final size = estimator.recommendedBatchSize(
        target: Duration(microseconds: (math.max(0.0, target) * 1e6).round()),
        min: config.minBatch,
        max: upper,
        fallback: config.urgentBatch,
      );
      return size;
    }
    if (estimator.fit == null) {
      final grown =
          config.initialSteadyBatch + _completedBatches * config.minBatch;
      return grown.clamp(config.minBatch, maxBatch).toInt();
    }
    return estimator.recommendedBatchSize(
      target: Duration(microseconds: (target * 1e6).round()),
      min: config.minBatch,
      max: maxBatch,
      fallback: config.initialSteadyBatch,
    );
  }

  void _pump() {
    if (_disposed || !_started) return;
    if (_degradedReason != null && governor.haltedBy != null) return;
    while (true) {
      final order = pendingInDeadlineOrder();
      if (order.isEmpty) return;
      final first = order.first;
      final work = _workFor(first);
      var size = batchSizeFor(deadlineSeconds(first));
      if (work.attempts >= config.maxAttempts - 1) {
        size = math.min(size, config.finalAttemptBatch);
      }
      size = math.min(size, work.cap);
      final picked = _pickBatch(order, first, size);
      final prompt = _buildPrompt(picked);
      if (prompt.items.isEmpty) {
        for (final index in picked) {
          _giveUp(index);
        }
        continue;
      }
      final result = governor.tryAcquire(
        estimatedTokens: RateGovernor.estimateTokens(
          promptChars: prompt.system.length + prompt.user.length,
          expectedOutputChars: prompt.items
              .fold<int>(0, (sum, item) => sum + item.english.length * 2),
        ),
      );
      switch (result) {
        case GovernorWait(:final wait):
          final halted = governor.haltedBy;
          if (halted != null) {
            _degrade(halted.errorClass);
            return;
          }
          // A zero wait (concurrency, probe in flight) ends when a running
          // batch finishes, which pumps again.
          if (wait > Duration.zero) _scheduleRetry(wait);
          return;
        case GovernorPermit():
          var batchCues = picked;
          var bundle = prompt;
          final maxCues = result.maxCues;
          if (maxCues != null && batchCues.length > maxCues) {
            batchCues = batchCues.sublist(0, math.max(1, maxCues));
            bundle = _buildPrompt(batchCues);
          }
          _launch(batchCues, bundle, result);
      }
    }
  }

  _CueWork _workFor(int index) => _work.putIfAbsent(index, _CueWork.new);

  List<int> _pickBatch(List<int> order, int first, int size) {
    final picked = <int>[first];
    final eligible = order.toSet();
    final reinforce = _workFor(first).reinforce;
    var limit = size;
    final cues = timeline.cues;
    for (var i = first + 1; i < cues.length && picked.length < limit; i++) {
      if (_inFlightByCue.containsKey(i)) break;
      if (!_isPending(i)) continue;
      if (!eligible.contains(i)) break;
      final work = _workFor(i);
      if (work.reinforce != reinforce) break;
      var cueLimit = work.cap;
      if (work.attempts >= config.maxAttempts - 1) {
        cueLimit = math.min(cueLimit, config.finalAttemptBatch);
      }
      if (picked.length + 1 > cueLimit) break;
      limit = math.min(limit, cueLimit);
      picked.add(i);
    }
    return picked;
  }

  List<PromptItem> _itemsFor(int index) {
    final cue = timeline.cues[index];
    return <PromptItem>[
      for (final item in SpeakerDashDecomposer.decompose(index + 1, cue))
        if (!_itemTexts.containsKey(item.id)) item,
    ];
  }

  PromptBundle _buildPrompt(List<int> cueIndexes) {
    final items = <PromptItem>[
      for (final index in cueIndexes) ..._itemsFor(index),
    ];
    final cues = timeline.cues;
    final first = cueIndexes.first;
    final last = cueIndexes.last;
    final before = <ContextPair>[];
    for (var i = first - 1;
        i >= 0 && before.length < PromptBuilder.maxBefore;
        i--) {
      final si = _translated[i];
      if (si == null) continue;
      before.insert(0, ContextPair(cues[i].text, si.text));
    }
    final after = <String>[
      for (var i = last + 1;
          i < cues.length && i <= last + PromptBuilder.maxAfter;
          i++)
        cues[i].text,
    ];
    final english = items.map((item) => item.english);
    final context = PromptContext(
      metadata: metadata,
      glossary: glossary.relevantTo(english),
      before: before,
      after: after,
    );
    final forceJson = cueIndexes.any((index) => _workFor(index).forceJson);
    final protocol = forceJson ? ResponseProtocol.json : _protocol.current;
    final bundle =
        promptBuilder.build(items: items, context: context, protocol: protocol);
    final reinforce = cueIndexes.any((index) => _workFor(index).reinforce);
    if (!reinforce) return bundle;
    return PromptBundle(
      system: '${bundle.system}\n\n${config.faithfulFictionReinforcement}',
      user: bundle.user,
      items: bundle.items,
      context: bundle.context,
      protocol: bundle.protocol,
      tone: bundle.tone,
      sourceLanguage: bundle.sourceLanguage,
    );
  }

  void _launch(
      List<int> cueIndexes, PromptBundle prompt, GovernorPermit permit) {
    final batch = _Batch(
      cueIndexes: cueIndexes,
      sessionGen: sessionGen,
      timelineGen: _timelineGen,
      cancel: CancelTokenSource(),
    );
    _batches.add(batch);
    for (final index in cueIndexes) {
      _inFlightByCue[index] = batch;
      _workFor(index).attempts++;
    }
    unawaited(_run(batch, prompt, permit));
  }

  bool _isCurrent(_Batch batch) =>
      !_disposed &&
      !batch.cancelled &&
      batch.sessionGen == sessionGen &&
      batch.timelineGen == _timelineGen;

  void _cancelBatch(_Batch batch, String reason) {
    if (batch.cancelled) return;
    batch.cancelled = true;
    _batches.remove(batch);
    for (final index in batch.cueIndexes) {
      if (identical(_inFlightByCue[index], batch)) {
        _inFlightByCue.remove(index);
        // A cancelled attempt is not the cue's fault.
        final work = _work[index];
        if (work != null && work.attempts > 0) work.attempts--;
      }
    }
    try {
      batch.cancel.cancel(reason);
    } catch (_) {}
    final stop = batch.stopListening;
    batch.stopListening = null;
    stop?.call();
  }

  Future<void> _run(
    _Batch batch,
    PromptBundle prompt,
    GovernorPermit permit,
  ) async {
    final started = _now();
    final cues = timeline.cues;
    final sources = <String, SourceItem>{};
    final cueOfItem = <String, int>{};
    for (final index in batch.cueIndexes) {
      for (final item
          in SpeakerDashDecomposer.decompose(index + 1, cues[index])) {
        final id = item.id.toLowerCase();
        sources[id] = SourceItem(
          id: id,
          english: item.english,
          duration: cues[index].duration,
          flags: cues[index].flags,
        );
        cueOfItem[id] = index;
      }
    }
    final requested = <String>{
      for (final item in prompt.items) item.id.toLowerCase(),
    };
    final acceptedInBatch = <String, String>{};
    ClassifiedError? failure;
    var received = 0;
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    void onEvent(TranslatedItem event) {
      // Every emission is checked: results for an earlier session or a
      // cancelled seek window are dropped.
      if (!_isCurrent(batch)) return;
      switch (event) {
        case ItemOk():
          received++;
          final id = event.id.toLowerCase();
          final source = sources[id];
          if (source == null || !requested.contains(id)) return;
          if (acceptedInBatch.containsKey(id)) return;
          final si = _validateOne(source, event, sources, acceptedInBatch);
          if (si == null) return;
          acceptedInBatch[id] = si;
          _commitItem(cueOfItem[id]!, id, si, source.english);
        case ItemRejected():
          received++;
        case BatchFailed():
          failure = event.error;
      }
    }

    try {
      final subscription = provider
          .translate(TranslationRequest(
        prompt: prompt,
        cancel: batch.cancel.token,
        timeout: config.requestTimeout,
      ))
          .listen(
        onEvent,
        onError: (Object error) {
          failure ??= ErrorClassifier.fromException(error);
        },
        onDone: finish,
      );
      batch.stopListening = () {
        unawaited(subscription.cancel());
        finish();
      };
      if (batch.cancelled) batch.stopListening!();
    } catch (error) {
      failure = ErrorClassifier.fromException(error);
      finish();
    }
    await done.future;
    batch.stopListening = null;

    if (_disposed || batch.cancelled || batch.sessionGen != sessionGen) {
      permit.release();
      // The freed slot can take the work that replaced this batch.
      _pump();
      return;
    }

    _batches.remove(batch);
    for (final index in batch.cueIndexes) {
      if (identical(_inFlightByCue[index], batch)) _inFlightByCue.remove(index);
    }

    final latency = _now() - started;
    final missing = <String>[
      for (final id in requested)
        if (!acceptedInBatch.containsKey(id)) id,
    ];
    final cueFailed = <int>{for (final id in missing) cueOfItem[id]!};
    final error = failure ??
        (received == 0 && missing.isNotEmpty
            ? const ClassifiedError(ErrorClass.malformed,
                message: 'empty reply')
            : null);
    if (error != null && error.errorClass != ErrorClass.cancelled) {
      _lastError = error;
    }

    if (error == null) {
      permit.succeeded(
        cues: batch.cueIndexes.length - cueFailed.length,
        latency: latency,
      );
      _completedBatches++;
    } else {
      switch (error.errorClass) {
        case ErrorClass.cancelled:
          permit.release();
        case ErrorClass.malformed:
          permit.failed(error);
          _malformedReplies++;
          if (prompt.protocol == ResponseProtocol.lines) {
            _protocol.recordMalformed();
          }
        default:
          permit.failed(error);
      }
    }

    metrics.mark(
      AiSubtitleMetricEvent.batchDone,
      sessionGen: sessionGen,
      timelineGen: _timelineGen,
      fields: <String, Object?>{
        'cues': batch.cueIndexes.length,
        'accepted': acceptedInBatch.length,
        'missing': missing.length,
        'latencyMs': latency.inMilliseconds,
        'protocol': prompt.protocol.name,
        'error': error?.errorClass.name,
      },
    );

    _handleFailedCues(batch, cueFailed, error);
    if (acceptedInBatch.isEmpty) _reportTrouble(error);
    _changed();
    _pump();
  }

  /// Validates one streamed item on its own, then against the items
  /// already accepted in this batch (a model that slipped by one item
  /// repeats the same Sinhala for different English).
  String? _validateOne(
    SourceItem source,
    ItemOk item,
    Map<String, SourceItem> sources,
    Map<String, String> accepted,
  ) {
    final parsed = ParsedItem(source.id, item.text);
    final report = validator.validate(
        expected: <SourceItem>[source], received: <ParsedItem>[parsed]);
    if (report.accepted.isEmpty) return null;
    final si = report.accepted.first.sinhala;
    final key = normalizeForKey(si);
    for (final entry in accepted.entries) {
      if (normalizeForKey(entry.value) != key) continue;
      final other = sources[entry.key];
      if (other == null) continue;
      final pair = validator.validate(
        expected: <SourceItem>[other, source],
        received: <ParsedItem>[
          ParsedItem(other.id, entry.value),
          parsed,
        ],
      );
      final slipped = pair.rejected.any((rejected) =>
          rejected.id == source.id &&
          rejected.reason == RejectReason.alignmentSlip);
      if (slipped) return null;
    }
    return si;
  }

  void _commitItem(int cueIndex, String itemId, String si, String english) {
    _itemTexts[itemId] = si;
    glossary.observe(english, si);
    final source = timeline.cues[cueIndex];
    final byId = <String, String>{};
    for (final id in SpeakerDashDecomposer.idsFor(cueIndex + 1, source)) {
      final text = _itemTexts[id];
      if (text != null) byId[id] = text;
    }
    final cue = SpeakerDashDecomposer.reassemble(cueIndex + 1, source, byId);
    if (cue == null) return;
    _lastError = null;
    _translated[cueIndex] = cue;
    _work.remove(cueIndex);
    _endTrouble();
    final memory = journal;
    if (memory != null) {
      unawaited(memory.commitBatch(<JournalEntry>[
        JournalEntry(
          textKey: source.textKey,
          contextHash: _contextHashes[cueIndex],
          sinhala: cue.text,
        ),
      ]).catchError((Object _) {}));
    }
    _markFirstCue();
    _checkSeekRecovered();
    _changed();
  }

  void _markFirstCue() {
    if (_firstCueMarked) return;
    _firstCueMarked = true;
    metrics.mark(
      AiSubtitleMetricEvent.firstSinhalaCue,
      sessionGen: sessionGen,
      timelineGen: _timelineGen,
    );
  }

  void _handleFailedCues(
      _Batch batch, Set<int> failed, ClassifiedError? error) {
    if (failed.isEmpty) return;
    final errorClass = error?.errorClass;
    switch (errorClass) {
      case ErrorClass.auth:
      case ErrorClass.dailyQuota:
      case ErrorClass.config:
        for (final index in failed) {
          _work[index]?.attempts--;
        }
        _degrade(errorClass!);
        return;
      case ErrorClass.offline:
        for (final index in failed) {
          _work[index]?.attempts--;
        }
        _degrade(ErrorClass.offline);
        _scheduleRetry(governor.pauseRemaining > Duration.zero
            ? governor.pauseRemaining
            : config.tick);
        return;
      case ErrorClass.transient:
      case ErrorClass.rateLimited:
      case ErrorClass.cancelled:
        // Capacity problems: try again without counting it against the cue.
        for (final index in failed) {
          _work[index]?.attempts--;
        }
        final pause = governor.pauseRemaining;
        _scheduleRetry(pause > Duration.zero ? pause : config.tick);
        return;
      case ErrorClass.refusal:
        _bisect(failed);
        return;
      case ErrorClass.malformed:
      case null:
        for (final index in failed) {
          final work = _workFor(index);
          if (work.attempts >= config.maxAttempts) {
            _giveUp(index);
          } else if (work.attempts >= config.maxAttempts - 1) {
            // The final attempt: a small batch in strict JSON.
            work.forceJson = true;
          }
        }
        return;
    }
  }

  /// Called for a batch that brought no usable line. Without this, a
  /// provider that never delivers looks like one that is about to: the
  /// batches go on being retried and nothing says why there is no Sinhala.
  void _reportTrouble(ClassifiedError? error) {
    if (error?.errorClass == ErrorClass.cancelled) return;
    // The error that stopped the provider for good stays the reason.
    if (governor.haltedBy != null) return;
    _uselessBatches++;
    if (error != null && KeyFallbackProvider.isUnavailable(error)) {
      // Orvix Managed is not set up on the server, and there is no key of
      // the user's own to go on with. Only that key helps for now.
      _degrade(ErrorClass.config);
    } else if (_uselessBatches >= config.uselessBatchLimit) {
      _degrade(error?.errorClass ?? ErrorClass.malformed);
    }
  }

  void _endTrouble() {
    _uselessBatches = 0;
    if (governor.haltedBy == null) _degradedReason = null;
  }

  /// Refusal: halve the batch until single cues are refused, retry a single
  /// cue once with the faithful-fiction reinforcement, then show it in
  /// English so the queue never stalls on it.
  void _bisect(Set<int> failed) {
    final count = failed.length;
    for (final index in failed) {
      final work = _workFor(index);
      // A refusal is not the cue's fault until it is down to one cue.
      if (count > 1) {
        work.attempts = math.max(0, work.attempts - 1);
        work.cap = math.max(1, (count + 1) ~/ 2);
        continue;
      }
      if (work.cap > 1) {
        work.attempts = math.max(0, work.attempts - 1);
        work.cap = 1;
        continue;
      }
      if (!work.reinforce) {
        work.reinforce = true;
        continue;
      }
      _giveUp(index);
    }
  }

  void _giveUp(int index) {
    _fallback.add(index);
    _work.remove(index);
  }

  void _degrade(ErrorClass reason) {
    if (_degradedReason == reason) return;
    _degradedReason = reason;
    metrics.mark(
      AiSubtitleMetricEvent.degraded,
      sessionGen: sessionGen,
      timelineGen: _timelineGen,
      fields: <String, Object?>{'reason': reason.name},
    );
    _changed();
  }

  void _changed() {
    if (_disposed) return;
    _revision++;
    _checkGates();
    for (final listener in List<void Function()>.of(_listeners)) {
      try {
        listener();
      } catch (_) {}
    }
  }
}

class _GateWaiter {
  final Completer<StartGateOutcome> _completer = Completer<StartGateOutcome>();
  SchedulerTimer? timer;

  Future<StartGateOutcome> get future => _completer.future;

  void complete(StartGateOutcome outcome) {
    timer?.cancel();
    if (!_completer.isCompleted) _completer.complete(outcome);
  }
}
