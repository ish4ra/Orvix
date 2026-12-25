import 'dart:async';
import 'dart:collection';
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

/// The [SchedulerTimerFactory] outside of tests: a plain [Timer].
SchedulerTimer dartSchedulerTimer(Duration delay, void Function() callback) =>
    _DartTimer(delay, callback);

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
    this.wholeTitleAfter = const Duration(minutes: 10),
    this.wholeTitle = false,
    this.lookBehind = const Duration(seconds: 30),
    this.patience = const Duration(seconds: 25),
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
    this.haltRetry = const Duration(minutes: 10),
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

  /// How far ahead of the playhead cues are translated at first. Not the
  /// whole title: one that is given up after a few minutes would use up the
  /// day's quota for nothing.
  final Duration lookahead;

  /// Watched time after which the rest of the title is translated ahead of
  /// need as well. From then on neither a slow service nor a lost connection
  /// can catch up with the film. Zero: the whole title from the start.
  final Duration wholeTitleAfter;

  /// Every line of the title is wanted, wherever the playhead is: first the
  /// ones from there on, then the ones before it.
  final bool wholeTitle;

  /// How far behind the playhead cues are still translated (after
  /// everything ahead), so a short rewind finds Sinhala.
  final Duration lookBehind;

  /// While the transcript still grows, a batch that is not full yet waits
  /// for more lines unless its first one is due within this time.
  final Duration patience;
  final Duration seekDebounce;

  /// A running batch with any cue this close to the playhead is never given
  /// up for another one.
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

  /// Longest time for one request, first byte to last.
  final Duration requestTimeout;

  /// After an error that stops the provider (quota, sign-in, settings), how
  /// long until one more request finds out whether it is over.
  final Duration haltRetry;

  /// Added to the system prompt when a single refused cue is retried.
  final String faithfulFictionReinforcement;

  SchedulerConfig copyWith({
    int? maxBatch,
    StartGatePolicy? gatePolicy,
    Duration? lookahead,
    Duration? wholeTitleAfter,
    bool? wholeTitle,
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
        wholeTitleAfter: wholeTitleAfter ?? this.wholeTitleAfter,
        wholeTitle: wholeTitle ?? this.wholeTitle,
        lookBehind: lookBehind,
        patience: patience,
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
        haltRetry: haltRetry,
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

/// What the scheduler knows about one line of the transcript.
///
/// All of it belongs to the line, not to its number. When the transcript
/// grows or gets better timing the line may move, and its translation, its
/// failed attempts and even the request that is running for it move along.
class _Line {
  _Line(this.cue, this.index);

  /// The English line with its current timing.
  NormalizedCue cue;

  /// Its place in the transcript, or -1 once the transcript has lost it.
  int index;

  NormalizedCue? sinhala;

  /// Failed for good; it is shown in English.
  bool gaveUp = false;

  /// Accepted parts of the line, one per speaker, by position.
  final Map<int, String> parts = <int, String>{};

  /// The running request that includes it.
  _Batch? batch;

  int attempts = 0;

  /// Most lines in the next batch with this one.
  int cap = 1 << 20;
  bool reinforce = false;
  bool forceJson = false;

  bool get isDone => sinhala != null || gaveUp;

  bool get isPending => !isDone && batch == null && !cue.isEmpty;

  /// A cancelled or failed request that was not this line's fault.
  void forgiveAttempt() => attempts = math.max(0, attempts - 1);

  void moveTo(NormalizedCue to, int at) {
    index = at;
    if (identical(cue, to)) return;
    cue = to;
    sinhala = sinhala?.copyWith(start: to.start, end: to.end, flags: to.flags);
  }
}

/// One item of a request: a line, or one speaker's part of it.
class _Item {
  const _Item(this.line, this.part, this.prompt);

  final _Line line;
  final int part;
  final PromptItem prompt;

  String get id => prompt.id.toLowerCase();

  SourceItem get source => SourceItem(
        id: id,
        english: prompt.english,
        duration: line.cue.duration,
        flags: line.cue.flags,
      );
}

/// A prompt with the lines its item ids stand for.
class _Request {
  const _Request(this.prompt, this.items);

  final PromptBundle prompt;
  final List<_Item> items;
}

class _Batch {
  _Batch({required this.lines, required this.cancel});

  final List<_Line> lines;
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
/// The transcript may change while it runs (see [updateTimeline]): requests
/// are tied to lines, not to line numbers, so a paid answer is never thrown
/// away. Results of a cancelled request or an earlier session are dropped.
class TranslationScheduler {
  TranslationScheduler({
    required this.clock,
    required SubtitleTimeline timeline,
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
    TimingTrust timingTrust = TimingTrust.exact,
    this.storageBackend,
    SchedulerTimerFactory? timerFactory,
    Duration Function()? monotonicNow,
    Map<String, String> carriedTranslations = const <String, String>{},
    bool preparing = false,
  })  : glossary = glossary ?? Glossary(),
        metrics = metrics ?? AiSubtitleMetrics.disabled(),
        _timer = timerFactory ?? dartSchedulerTimer,
        _now = monotonicNow ?? _stopwatch(),
        _timingTrust = timingTrust,
        _preparing = preparing,
        _protocol = ResponseProtocolSelector(
          malformedLimit: config.malformedSwitchLimit,
        ) {
    _known.addAll(carriedTranslations);
    _setLines(timeline);
  }

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final PlaybackClock clock;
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
  final KeyStorageBackend? storageBackend;
  final SchedulerTimerFactory _timer;
  final Duration Function() _now;
  final ResponseProtocolSelector _protocol;

  SubtitleTimeline _timeline = SubtitleTimeline.empty;
  TimingTrust _timingTrust;

  /// One entry per cue of [timeline], in the same order.
  List<_Line> _lines = <_Line>[];
  Map<NormalizedCue, int> _indexOf = Map<NormalizedCue, int>.identity();

  /// Every Sinhala line of this session by its English
  /// [NormalizedCue.textKey], for transcripts that bring the same English
  /// again when the journal is unavailable or misses.
  final Map<String, String> _known = <String, String>{};
  final List<_Batch> _batches = <_Batch>[];
  final List<void Function()> _listeners = <void Function()>[];

  /// How long the title has been playing.
  Duration _watched = Duration.zero;
  Duration? _haltedAt;

  int _timelineGen = 0;
  bool _started = false;

  /// The video waits for the translation, so no line is due yet.
  bool _preparing;

  /// See [setRestIsComing].
  bool _restIsComing = true;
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

  /// The transcript in use.
  SubtitleTimeline get timeline => _timeline;

  TimingTrust get timingTrust => _timingTrust;

  /// How long the title has been playing.
  Duration get watched => _watched;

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
        for (final batch in _batches)
          <int>[
            for (final line in batch.lines)
              if (line.index >= 0) line.index,
          ],
      ];

  /// Cues that failed for good and are shown in English.
  Set<int> get fallbackCueIndexes => <int>{
        for (final line in _lines)
          if (line.gaveUp) line.index,
      };

  int get translatedCueCount =>
      _lines.where((line) => line.sinhala != null).length;

  /// Lines with words in them, which is all there is to translate.
  int get spokenCueCount => _lines.where((line) => !line.cue.isEmpty).length;

  /// The whole transcript is known and nothing of it is left to translate.
  /// Lines that failed for good count as finished: they stay in English.
  bool get isWholeTitleDone => timeline.isComplete && isKnownPartDone;

  /// Nothing of what is known so far is left to translate.
  bool get isKnownPartDone =>
      _lines.every((line) => line.isDone || line.cue.isEmpty);

  /// Whether the rest of an incomplete transcript can still be expected. If
  /// not, the last few lines do not wait for more to share a request with.
  void setRestIsComing(bool isComing) {
    if (_restIsComing == isComing) return;
    _restIsComing = isComing;
    if (!isComing) _pump();
  }

  /// Whether [other] has only lines of this session, so that going on with
  /// it (for its timing) needs no further request.
  bool hasLinesOf(SubtitleTimeline other) {
    // A line without a translation can be moved, but not doubled.
    final mine = <String, int>{};
    for (final line in _lines) {
      mine.update(line.cue.textKey, (count) => count + 1, ifAbsent: () => 1);
    }
    for (final cue in other.cues) {
      final key = cue.textKey;
      if (cue.isEmpty || _known.containsKey(key)) continue;
      final left = mine[key] ?? 0;
      if (left == 0) return false;
      mine[key] = left - 1;
    }
    return true;
  }

  /// The video starts now: from here on the lines have deadlines.
  void endPreparation() {
    if (!_preparing) return;
    _preparing = false;
    _restIsComing = true;
    _pump();
  }

  bool isTranslated(int cueIndex) => translatedCue(cueIndex) != null;

  NormalizedCue? translatedCue(int cueIndex) =>
      cueIndex < 0 || cueIndex >= _lines.length
          ? null
          : _lines[cueIndex].sinhala;

  void addListener(void Function() listener) => _listeners.add(listener);

  void removeListener(void Function() listener) => _listeners.remove(listener);

  /// Starts translating: loads journal hits, listens to the clock and
  /// dispatches the first batches. Calling it again does nothing.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _recall(_lines);
    _clockSub = clock.events.listen(_onClockEvent);
    _scheduleTick();
    _pump();
    _changed();
  }

  /// Goes on with a better or longer transcript.
  ///
  /// Nothing is lost: every line that is still there keeps its translation,
  /// its attempts and the request running for it, whatever its new number
  /// and timing are. Lines are recognised by their words, in order. The
  /// glossary, the rate limits and the watched time carry on as well.
  void updateTimeline(SubtitleTimeline next, {TimingTrust? timingTrust}) {
    if (_disposed) return;
    if (timingTrust != null) _timingTrust = timingTrust;
    final fresh = _setLines(next);
    if (!_started) return;
    _recall(fresh);
    for (final batch in List<_Batch>.of(_batches)) {
      // Nothing of it is in the film any more.
      if (batch.lines.every((line) => line.index < 0)) {
        _cancelBatch(batch, 'transcript changed');
      }
    }
    _checkSeekRecovered();
    _pump();
    _changed();
  }

  /// Makes [next] the transcript and returns the lines it had not before.
  List<_Line> _setLines(SubtitleTimeline next) {
    final cues = next.cues;
    final lines = List<_Line?>.filled(cues.length, null);
    // The very same cue: a transcript that grew.
    final kept = Set<_Line>.identity();
    for (var i = 0; i < cues.length; i++) {
      final at = _indexOf[cues[i]];
      if (at != null && kept.add(_lines[at])) lines[i] = _lines[at];
    }
    // The same words elsewhere: better timing, or another transcript.
    final byText = <String, Queue<_Line>>{};
    for (final line in _lines) {
      if (kept.contains(line)) continue;
      line.index = -1;
      (byText[line.cue.textKey] ??= Queue<_Line>()).add(line);
    }
    final fresh = <_Line>[];
    final indexOf = Map<NormalizedCue, int>.identity();
    for (var i = 0; i < cues.length; i++) {
      final cue = cues[i];
      indexOf[cue] = i;
      var line = lines[i];
      if (line == null && byText.isNotEmpty) {
        final same = byText[cue.textKey];
        if (same != null && same.isNotEmpty) line = same.removeFirst();
      }
      if (line == null) {
        line = _Line(cue, i);
        fresh.add(line);
      } else {
        line.moveTo(cue, i);
      }
      lines[i] = line;
    }
    _timeline = next;
    _indexOf = indexOf;
    _lines = lines.cast<_Line>().toList(growable: false);
    return fresh;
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
        AiDisplayCue(source: cue, sinhala: _lineOf(cue)?.sinhala),
    ];
  }

  _Line? _lineOf(NormalizedCue cue) {
    final index = _indexOf[cue];
    return index == null ? null : _lines[index];
  }

  /// The current state.
  AiSubtitleSessionSnapshot get snapshot {
    final playhead = clock.position;
    final ahead = readyAheadAt(playhead);
    final showing = timeline.cuesAt(playhead);
    final fallbackShowing = showing.any((cue) => _lineOf(cue)?.sinhala == null);
    final AiSubtitleSessionPhase phase;
    if (_disposed) {
      phase = AiSubtitleSessionPhase.stopped;
    } else if (_degradedReason != null) {
      phase = AiSubtitleSessionPhase.degraded;
    } else if (ahead >= config.readyThreshold ||
        timeline.isComplete && _remainingAhead(playhead) == 0) {
      phase = AiSubtitleSessionPhase.ready;
    } else {
      phase = AiSubtitleSessionPhase.catchingUp;
    }
    return AiSubtitleSessionSnapshot(
      phase: phase,
      degradedReason: _degradedReason,
      readyAhead: ahead,
      translatedCueCount: translatedCueCount,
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
    if (timeline.knownUntil(playhead) == playhead) return true;
    for (var i = math.max(0, timeline.lastStartingAtOrBefore(playhead));
        i < _lines.length;
        i++) {
      final line = _lines[i];
      if (line.cue.end <= playhead || line.cue.isEmpty) continue;
      return line.sinhala == null;
    }
    return false;
  }

  /// Media time from [playhead] covered by Sinhala without a gap. Cues that
  /// failed for good do not break the run; the end of the transcript
  /// counts as covered, the end of what has been read of it does not.
  Duration readyAheadAt(Duration playhead) {
    if (_lines.isEmpty) return Duration.zero;
    for (final cue in timeline.cuesAt(playhead)) {
      if (!_lineOf(cue)!.isDone) return Duration.zero;
    }
    var until = timeline.knownUntil(playhead) ?? timeline.endTime;
    for (var i = timeline.lastStartingAtOrBefore(playhead) + 1;
        i < _lines.length;
        i++) {
      final line = _lines[i];
      if (line.isDone || line.cue.isEmpty) continue;
      if (line.cue.start < until) until = line.cue.start;
      break;
    }
    return until > playhead ? until - playhead : Duration.zero;
  }

  int _remainingAhead(Duration playhead) =>
      _lines.where((line) => line.cue.end > playhead && !line.isDone).length;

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
        return _lineOf(first)!.isDone ? StartGateOutcome.ready : null;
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
    _awaitingSeekRecovery = true;
    _checkSeekRecovered();
    _makeRoom();
    _pump();
    _changed();
  }

  /// Lets the lines needed now start at once.
  ///
  /// A seek cancels nothing by itself: the running requests are paid for,
  /// and a viewer who skips around often comes back to those lines. Only
  /// when every slot is taken does the request farthest from the playhead
  /// give way, unless it is close enough to be needed too.
  void _makeRoom() {
    if (governor.inFlight < governor.concurrency) return;
    final pending = _pendingLines();
    if (pending.isEmpty || !_isDueSoon(pending.first)) return;
    final playhead = clock.position;
    _Batch? farthest;
    var distance = config.seekKeepRadius;
    for (final batch in _batches) {
      final away = batch.lines
          .map((line) => line.cue.contains(playhead)
              ? Duration.zero
              : (line.cue.start - playhead).abs())
          .reduce((a, b) => a < b ? a : b);
      if (away > distance) {
        farthest = batch;
        distance = away;
      }
    }
    if (farthest != null) _cancelBatch(farthest, 'seek');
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
    if (_lineOf(next)?.sinhala != null) {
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
      if (clock.playing) {
        _watched += config.tick;
        _askAgainAfterHalt();
        _pump();
      }
      _checkGates();
      _scheduleTick();
    });
  }

  /// A daily quota starts over and a sign-in comes back while a film plays.
  /// One more try now and then finds out; if the reason is still there,
  /// nothing changes on screen.
  void _askAgainAfterHalt() {
    final since = _haltedAt;
    if (since == null || _now() - since < config.haltRetry) return;
    _haltedAt = null;
    governor.resume();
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

  /// Fills in [lines] whose Sinhala is known already, from an earlier
  /// session or from the same words elsewhere in this one.
  void _recall(List<_Line> lines) {
    final memory = journal;
    if (memory == null && _known.isEmpty) return;
    var found = false;
    for (final line in lines) {
      if (line.isDone) continue;
      final key = line.cue.textKey;
      final text =
          memory?.lookup(key, _contextHashOf(line))?.sinhala ?? _known[key];
      final cue = text == null ? null : _cueFromStoredText(line.cue, text);
      if (cue == null) continue;
      line.sinhala = cue;
      _known[key] = cue.text;
      found = true;
    }
    if (found) _markFirstCue();
  }

  String _contextHashOf(_Line line) => contextHash(<String>[
        for (var i = math.max(0, line.index - kJournalContextCues);
            i < line.index;
            i++)
          _lines[i].cue.text,
      ]);

  /// Every line of this session, English text key to Sinhala text, for a
  /// scheduler that has to take over from this one.
  Map<String, String> exportTranslations() => Map<String, String>.of(_known);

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

  /// See [SchedulerConfig.lookahead].
  Duration get _horizon =>
      _watched >= config.wholeTitleAfter ? timeline.endTime : config.lookahead;

  /// Pending cue indexes in EDF order: cues still to show (by deadline),
  /// then recently passed cues within the look-behind (nearest first).
  List<int> pendingInDeadlineOrder() =>
      <int>[for (final line in _pendingLines()) line.index];

  List<_Line> _pendingLines() {
    final playhead = clock.position;
    if (config.wholeTitle) {
      final before = <_Line>[];
      final after = <_Line>[];
      for (final line in _lines) {
        if (!line.isPending) continue;
        (line.cue.end > playhead ? after : before).add(line);
      }
      return after..addAll(before);
    }
    final horizonEnd = playhead + _horizon;
    final behindStart = playhead - config.lookBehind;
    final ahead = <_Line>[];
    final behind = <_Line>[];
    for (final line in _lines) {
      if (!line.isPending) continue;
      final cue = line.cue;
      if (cue.end > playhead) {
        if (cue.start <= horizonEnd) ahead.add(line);
      } else if (cue.end > behindStart) {
        behind.add(line);
      }
    }
    // Timeline order is start order, which is deadline order for cues still
    // to show. Look-behind cues go nearest-first after them.
    return <_Line>[...ahead, ...behind.reversed];
  }

  /// Seconds until cue [index] is due at the current speed (zero or less
  /// when it is already showing).
  double deadlineSeconds(int index) {
    final delta = _lines[index].cue.start - clock.position;
    return delta.inMicroseconds / 1e6 / _speed;
  }

  bool _isDueSoon(_Line line) =>
      deadlineSeconds(line.index) <= config.patience.inMicroseconds / 1e6;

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

  /// Nobody waits for [line] at the moment: the video has not started, or is
  /// past it already.
  bool _hasNoDeadline(_Line line) =>
      config.wholeTitle && (_preparing || line.cue.end <= clock.position);

  void _pump() {
    if (_disposed || !_started) return;
    if (_degradedReason != null && governor.haltedBy != null) return;
    while (true) {
      final order = _pendingLines();
      if (order.isEmpty) return;
      final first = order.first;
      var size = batchSizeFor(_hasNoDeadline(first)
          ? config.requestTimeout.inSeconds / 2
          : deadlineSeconds(first.index));
      if (first.attempts >= config.maxAttempts - 1) {
        size = math.min(size, config.finalAttemptBatch);
      }
      size = math.min(size, first.cap);
      final picked = _pickBatch(order, first, size);
      if (_canWait(picked, size)) return;
      final request = _buildRequest(picked);
      final prompt = request.prompt;
      if (prompt.items.isEmpty) {
        picked.forEach(_giveUp);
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
          final maxCues = result.maxCues;
          if (maxCues != null && picked.length > maxCues) {
            final fewer = picked.sublist(0, math.max(1, maxCues));
            _launch(fewer, _buildRequest(fewer), result);
          } else {
            _launch(picked, request, result);
          }
      }
    }
  }

  /// Whether [picked] is better sent later: more lines are on their way, it
  /// already takes the last ones known, and none of it is needed soon. A
  /// handful of lines costs as much of a rate limit as a full batch, and
  /// gives the model less to go by.
  bool _canWait(List<_Line> picked, int size) =>
      !timeline.isComplete &&
      _restIsComing &&
      picked.length <
          (_hasNoDeadline(picked.first)
              ? size
              : math.min(size, config.initialSteadyBatch)) &&
      (_hasNoDeadline(picked.first) || !_isDueSoon(picked.first)) &&
      _lines
          .skip(picked.last.index + 1)
          .every((line) => line.isDone || line.cue.isEmpty);

  List<_Line> _pickBatch(List<_Line> order, _Line first, int size) {
    final picked = <_Line>[first];
    final eligible = Set<_Line>.identity()..addAll(order);
    var limit = size;
    for (var i = first.index + 1;
        i < _lines.length && picked.length < limit;
        i++) {
      final line = _lines[i];
      if (line.batch != null) break;
      if (!line.isPending) continue;
      if (!eligible.contains(line)) break;
      if (line.reinforce != first.reinforce) break;
      var lineLimit = line.cap;
      if (line.attempts >= config.maxAttempts - 1) {
        lineLimit = math.min(lineLimit, config.finalAttemptBatch);
      }
      if (picked.length + 1 > lineLimit) break;
      limit = math.min(limit, lineLimit);
      picked.add(line);
    }
    return picked;
  }

  /// What is still missing of [line], as items for a request.
  static List<_Item> _itemsOf(_Line line) {
    final all = SpeakerDashDecomposer.decompose(line.index + 1, line.cue);
    return <_Item>[
      for (var part = 0; part < all.length; part++)
        if (!line.parts.containsKey(part)) _Item(line, part, all[part]),
    ];
  }

  _Request _buildRequest(List<_Line> lines) {
    final wanted = <_Item>[for (final line in lines) ..._itemsOf(line)];
    final items = <PromptItem>[for (final item in wanted) item.prompt];
    final before = <ContextPair>[];
    for (var i = lines.first.index - 1;
        i >= 0 && before.length < PromptBuilder.maxBefore;
        i--) {
      final si = _lines[i].sinhala;
      if (si == null) continue;
      before.insert(0, ContextPair(_lines[i].cue.text, si.text));
    }
    final last = lines.last.index;
    final after = <String>[
      for (var i = last + 1;
          i < _lines.length && i <= last + PromptBuilder.maxAfter;
          i++)
        _lines[i].cue.text,
    ];
    final english = items.map((item) => item.english);
    final context = PromptContext(
      metadata: metadata,
      glossary: glossary.relevantTo(english),
      before: before,
      after: after,
    );
    final forceJson = lines.any((line) => line.forceJson);
    final protocol = forceJson ? ResponseProtocol.json : _protocol.current;
    final bundle =
        promptBuilder.build(items: items, context: context, protocol: protocol);
    if (!lines.any((line) => line.reinforce)) return _Request(bundle, wanted);
    return _Request(
      PromptBundle(
        system: '${bundle.system}\n\n${config.faithfulFictionReinforcement}',
        user: bundle.user,
        items: bundle.items,
        context: bundle.context,
        protocol: bundle.protocol,
        tone: bundle.tone,
        sourceLanguage: bundle.sourceLanguage,
      ),
      wanted,
    );
  }

  void _launch(List<_Line> lines, _Request request, GovernorPermit permit) {
    final batch = _Batch(lines: lines, cancel: CancelTokenSource());
    _batches.add(batch);
    for (final line in lines) {
      line.batch = batch;
      line.attempts++;
    }
    unawaited(_run(batch, request, permit));
  }

  void _cancelBatch(_Batch batch, String reason) {
    if (batch.cancelled) return;
    batch.cancelled = true;
    _batches.remove(batch);
    for (final line in batch.lines) {
      if (!identical(line.batch, batch)) continue;
      line.batch = null;
      line.forgiveAttempt();
    }
    _stopRequest(batch, reason);
  }

  static void _stopRequest(_Batch batch, String reason) {
    try {
      batch.cancel.cancel(reason);
    } catch (_) {}
    final stop = batch.stopListening;
    batch.stopListening = null;
    stop?.call();
  }

  Future<void> _run(
    _Batch batch,
    _Request request,
    GovernorPermit permit,
  ) async {
    final started = _now();
    final prompt = request.prompt;
    final items = <String, _Item>{
      for (final item in request.items) item.id: item,
    };
    final sources = <String, SourceItem>{
      for (final item in request.items) item.id: item.source,
    };
    final accepted = <String, String>{};
    ClassifiedError? failure;
    var received = 0;
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    void onEvent(TranslatedItem event) {
      // Results of a cancelled request or an earlier session are dropped.
      if (_disposed || batch.cancelled || done.isCompleted) return;
      switch (event) {
        case ItemOk():
          received++;
          final id = event.id.toLowerCase();
          final item = items[id];
          if (item == null || accepted.containsKey(id)) return;
          final si = _validateOne(sources[id]!, event, sources, accepted);
          if (si == null) return;
          accepted[id] = si;
          _commit(item, si);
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

    if (_disposed || batch.cancelled) {
      permit.release();
      // The freed slot can take the work that replaced this batch.
      _pump();
      return;
    }

    _batches.remove(batch);
    for (final line in batch.lines) {
      if (identical(line.batch, batch)) line.batch = null;
    }

    final latency = _now() - started;
    final missing = <_Item>[
      for (final item in request.items)
        if (!accepted.containsKey(item.id)) item,
    ];
    final failed = Set<_Line>.identity()
      ..addAll(missing.map((item) => item.line));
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
        cues: batch.lines.length - failed.length,
        latency: latency,
      );
      _completedBatches++;
    } else {
      switch (error.errorClass) {
        case ErrorClass.cancelled:
          permit.release();
        case ErrorClass.transient when accepted.isNotEmpty:
          // Cut off half-way: the service works, so it is not held back.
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
        'cues': batch.lines.length,
        'accepted': accepted.length,
        'missing': missing.length,
        'latencyMs': latency.inMilliseconds,
        'protocol': prompt.protocol.name,
        'error': error?.errorClass.name,
      },
    );

    _handleFailedLines(failed, error);
    if (accepted.isEmpty) _reportTrouble(error);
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

  void _commit(_Item item, String si) {
    final line = item.line;
    final source = line.cue;
    line.parts[item.part] = si;
    glossary.observe(item.prompt.english, si);
    final ids = SpeakerDashDecomposer.idsFor(1, source);
    final cue = SpeakerDashDecomposer.reassemble(1, source, <String, String>{
      for (final entry in line.parts.entries)
        if (entry.key < ids.length) ids[entry.key]: entry.value,
    });
    if (cue == null) return;
    _lastError = null;
    line.sinhala = cue;
    _known[source.textKey] = cue.text;
    _endTrouble();
    final memory = journal;
    if (memory != null) {
      unawaited(memory.commitBatch(<JournalEntry>[
        JournalEntry(
          textKey: source.textKey,
          contextHash: _contextHashOf(line),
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

  void _handleFailedLines(Set<_Line> failed, ClassifiedError? error) {
    if (failed.isEmpty) return;
    final errorClass = error?.errorClass;
    switch (errorClass) {
      case ErrorClass.auth:
      case ErrorClass.dailyQuota:
      case ErrorClass.config:
        for (final line in failed) {
          line.forgiveAttempt();
        }
        _haltedAt = _now();
        _degrade(errorClass!);
        return;
      case ErrorClass.offline:
        for (final line in failed) {
          line.forgiveAttempt();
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
        for (final line in failed) {
          line.forgiveAttempt();
        }
        final pause = governor.pauseRemaining;
        _scheduleRetry(pause > Duration.zero ? pause : config.tick);
        return;
      case ErrorClass.refusal:
        _bisect(failed);
        return;
      case ErrorClass.malformed:
      case null:
        for (final line in failed) {
          if (line.attempts >= config.maxAttempts) {
            _giveUp(line);
          } else if (line.attempts >= config.maxAttempts - 1) {
            // The final attempt: a small batch in strict JSON.
            line.forceJson = true;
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
  void _bisect(Set<_Line> failed) {
    final count = failed.length;
    for (final line in failed) {
      // A refusal is not the cue's fault until it is down to one cue.
      if (count > 1) {
        line.forgiveAttempt();
        line.cap = math.max(1, (count + 1) ~/ 2);
      } else if (line.cap > 1) {
        line.forgiveAttempt();
        line.cap = 1;
      } else if (!line.reinforce) {
        line.reinforce = true;
      } else {
        _giveUp(line);
      }
    }
  }

  static void _giveUp(_Line line) => line.gaveUp = true;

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
