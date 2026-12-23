import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/source_identity.dart';
import '../secrets/key_vault.dart';
import '../translate/provider.dart';
import '../translate/redactor.dart';
import '../translate/validation/error_taxonomy.dart';

/// Where an AI subtitle session is in its life.
enum AiSubtitleSessionPhase {
  /// No session, or a session that has not been given a transcript yet.
  idle,

  /// A session was started and is waiting for its English transcript.
  acquiring,

  /// Sinhala is ready at and ahead of the playhead.
  ready,

  /// Sinhala is behind the playhead: dimmed English is shown where Sinhala
  /// is still missing, with a loading chip.
  catchingUp,

  /// Translation stopped for a reason the user may need to act on (key,
  /// quota, network). Cues already translated stay on screen.
  degraded,

  /// The session was stopped; nothing more will be translated.
  stopped,
}

/// An immutable view of a session, for the subtitle layer, the HUD chip and
/// diagnostics. It never holds cue text or secrets.
class AiSubtitleSessionSnapshot {
  const AiSubtitleSessionSnapshot({
    this.phase = AiSubtitleSessionPhase.idle,
    this.degradedReason,
    this.readyAhead = Duration.zero,
    this.translatedCueCount = 0,
    this.totalCueCount = 0,
    this.sessionGen = 0,
    this.timelineGen = 0,
    this.timingTrust,
    this.isUsingFallbackEnglish = false,
    this.lacksSinhala = false,
    this.activeProviderKind,
    this.activeStorageBackend,
    this.bitmapTrackDetected = false,
    this.acquisitionExhausted = false,
  });

  static const AiSubtitleSessionSnapshot initial = AiSubtitleSessionSnapshot();

  final AiSubtitleSessionPhase phase;

  /// Why the session is [AiSubtitleSessionPhase.degraded]; null otherwise,
  /// and for an unexpected error.
  final ErrorClass? degradedReason;

  /// How much media time, from the playhead on, already has Sinhala.
  final Duration readyAhead;

  /// Cues with an accepted Sinhala translation.
  final int translatedCueCount;

  /// Cues in the transcript.
  final int totalCueCount;

  /// Increases for every new session (new title or episode).
  final int sessionGen;

  /// Increases for every settled seek within a session.
  final int timelineGen;

  /// How far the transcript's timing can be trusted; null before one is set.
  final TimingTrust? timingTrust;

  /// Whether English is on screen right now because Sinhala is missing.
  final bool isUsingFallbackEnglish;

  /// Whether the line on screen, or else the next one, has no Sinhala.
  final bool lacksSinhala;

  final ProviderKind? activeProviderKind;

  /// The video's own subtitle track is a picture format (PGS, VobSub, DVB),
  /// so an online English transcript is used instead.
  final bool bitmapTrackDetected;

  /// Every transcript source finished without an English transcript.
  final bool acquisitionExhausted;

  /// Where the active provider's key is stored, when it needs one.
  final KeyStorageBackend? activeStorageBackend;

  /// Share of cues translated, 0.0 to 1.0.
  double get translatedShare =>
      totalCueCount == 0 ? 0 : translatedCueCount / totalCueCount;

  bool get isActive =>
      phase != AiSubtitleSessionPhase.idle &&
      phase != AiSubtitleSessionPhase.stopped;

  /// The transcript's timing could not be verified (D5): the user may need
  /// the manual Sync control.
  bool get needsManualSync => isActive && timingTrust == TimingTrust.unverified;

  AiSubtitleSessionSnapshot copyWith({
    AiSubtitleSessionPhase? phase,
    ErrorClass? degradedReason,
    bool clearDegradedReason = false,
    Duration? readyAhead,
    int? translatedCueCount,
    int? totalCueCount,
    int? sessionGen,
    int? timelineGen,
    TimingTrust? timingTrust,
    bool? isUsingFallbackEnglish,
    bool? lacksSinhala,
    ProviderKind? activeProviderKind,
    KeyStorageBackend? activeStorageBackend,
    bool? bitmapTrackDetected,
    bool? acquisitionExhausted,
  }) =>
      AiSubtitleSessionSnapshot(
        phase: phase ?? this.phase,
        degradedReason: clearDegradedReason
            ? null
            : (degradedReason ?? this.degradedReason),
        readyAhead: readyAhead ?? this.readyAhead,
        translatedCueCount: translatedCueCount ?? this.translatedCueCount,
        totalCueCount: totalCueCount ?? this.totalCueCount,
        sessionGen: sessionGen ?? this.sessionGen,
        timelineGen: timelineGen ?? this.timelineGen,
        timingTrust: timingTrust ?? this.timingTrust,
        isUsingFallbackEnglish:
            isUsingFallbackEnglish ?? this.isUsingFallbackEnglish,
        lacksSinhala: lacksSinhala ?? this.lacksSinhala,
        activeProviderKind: activeProviderKind ?? this.activeProviderKind,
        activeStorageBackend: activeStorageBackend ?? this.activeStorageBackend,
        bitmapTrackDetected: bitmapTrackDetected ?? this.bitmapTrackDetected,
        acquisitionExhausted: acquisitionExhausted ?? this.acquisitionExhausted,
      );

  @override
  bool operator ==(Object other) =>
      other is AiSubtitleSessionSnapshot &&
      other.phase == phase &&
      other.degradedReason == degradedReason &&
      other.readyAhead == readyAhead &&
      other.translatedCueCount == translatedCueCount &&
      other.totalCueCount == totalCueCount &&
      other.sessionGen == sessionGen &&
      other.timelineGen == timelineGen &&
      other.timingTrust == timingTrust &&
      other.isUsingFallbackEnglish == isUsingFallbackEnglish &&
      other.lacksSinhala == lacksSinhala &&
      other.activeProviderKind == activeProviderKind &&
      other.activeStorageBackend == activeStorageBackend &&
      other.bitmapTrackDetected == bitmapTrackDetected &&
      other.acquisitionExhausted == acquisitionExhausted;

  @override
  int get hashCode => Object.hash(
        phase,
        degradedReason,
        readyAhead,
        translatedCueCount,
        totalCueCount,
        sessionGen,
        timelineGen,
        timingTrust,
        isUsingFallbackEnglish,
        lacksSinhala,
        activeProviderKind,
        activeStorageBackend,
        bitmapTrackDetected,
        acquisitionExhausted,
      );

  @override
  String toString() => 'AiSubtitleSessionSnapshot(${phase.name}'
      '${degradedReason == null ? '' : ' ${degradedReason!.name}'}, '
      '$translatedCueCount/$totalCueCount, '
      'ahead ${readyAhead.inMilliseconds} ms, '
      'gen $sessionGen.$timelineGen)';
}

/// Session milestones measured by [AiSubtitleMetrics] (T0 to T5, plus
/// degradation).
enum AiSubtitleMetricEvent {
  /// T0: playback of the title started.
  playStart,

  /// T1: the English transcript is known.
  sourceResolved,

  /// T2: the first Sinhala cue became available.
  firstSinhalaCue,

  /// T3: the user seeked.
  seekStart,

  /// T4: Sinhala is available again at the new playhead.
  seekRecovered,

  /// T5: a translation batch finished.
  batchDone,

  /// Translation stopped for a reason the user may need to act on.
  degraded,
}

/// Receives one JSONL record per call, without the line break.
typedef AiSubtitleMetricsSink = void Function(String line);

/// A small local event and latency log for AI subtitle sessions, one JSON
/// object per line.
///
/// Every record passes through a [Redactor] before it reaches the sink.
/// Field values are restricted to numbers, booleans, null and short
/// identifier-like strings (letters, digits, `_ . : -`); any other string,
/// such as cue text or a URL, is replaced with `[omitted]`. So no API key
/// and no subtitle text can be written, whatever a caller passes in.
class AiSubtitleMetrics {
  AiSubtitleMetrics({
    AiSubtitleMetricsSink? sink,
    Redactor? redactor,
    Duration Function()? monotonicNow,
    int Function()? epochMs,
  })  : _sink = sink,
        redactor = redactor ?? Redactor(),
        _now = monotonicNow ?? _stopwatch(),
        _epochMs = epochMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// Metrics that measure latencies but write nothing.
  factory AiSubtitleMetrics.disabled() => AiSubtitleMetrics();

  /// Metrics appended to [file], one record per line. Writes are queued in
  /// order; failures are ignored so logging never breaks playback.
  factory AiSubtitleMetrics.toFile(File file, {Redactor? redactor}) {
    final writer = _FileLineWriter(file);
    return AiSubtitleMetrics(sink: writer.write, redactor: redactor)
      .._fileWriter = writer;
  }

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final AiSubtitleMetricsSink? _sink;

  /// Applied to every record before it is written.
  final Redactor redactor;
  final Duration Function() _now;
  final int Function() _epochMs;
  _FileLineWriter? _fileWriter;

  final Map<AiSubtitleMetricEvent, Duration> _last =
      <AiSubtitleMetricEvent, Duration>{};

  static const String omitted = '[omitted]';
  static final RegExp _safeString = RegExp(r'^[A-Za-z0-9_.:\-]{0,64}$');

  /// The latest time [event] was marked, on the monotonic clock.
  Duration? lastMark(AiSubtitleMetricEvent event) => _last[event];

  /// Time from the latest [from] mark to the latest [to] mark, when both
  /// exist and [to] is not earlier.
  Duration? latency(AiSubtitleMetricEvent from, AiSubtitleMetricEvent to) {
    final a = _last[from];
    final b = _last[to];
    if (a == null || b == null || b < a) return null;
    return b - a;
  }

  /// Records [event] and writes one line. A latency is added where it is
  /// meaningful: since `playStart` for `sourceResolved` and
  /// `firstSinhalaCue`, and since `seekStart` for `seekRecovered`.
  void mark(
    AiSubtitleMetricEvent event, {
    int? sessionGen,
    int? timelineGen,
    Map<String, Object?> fields = const <String, Object?>{},
  }) {
    final now = _now();
    _last[event] = now;
    final since = switch (event) {
      AiSubtitleMetricEvent.sourceResolved ||
      AiSubtitleMetricEvent.firstSinhalaCue =>
        _last[AiSubtitleMetricEvent.playStart],
      AiSubtitleMetricEvent.seekRecovered =>
        _last[AiSubtitleMetricEvent.seekStart],
      _ => null,
    };
    final sink = _sink;
    if (sink == null) return;
    final record = <String, Object?>{
      't': _epochMs(),
      'ev': event.name,
      'mono': now.inMilliseconds,
      if (sessionGen != null) 'sg': sessionGen,
      if (timelineGen != null) 'tg': timelineGen,
      if (since != null && now >= since)
        'latencyMs': (now - since).inMilliseconds,
    };
    fields.forEach((key, value) {
      if (record.containsKey(key)) return;
      record[_safeKey(key)] = _safeValue(value);
    });
    final String line;
    try {
      line = redactor.redact(jsonEncode(record));
    } catch (_) {
      return;
    }
    try {
      sink(line);
    } catch (_) {
      // Logging must never break a session.
    }
  }

  /// Waits for queued file writes, when writing to a file.
  Future<void> flush() => _fileWriter?.flush() ?? Future<void>.value();

  static String _safeKey(String key) =>
      _safeString.hasMatch(key) && key.isNotEmpty ? key : 'field';

  static Object? _safeValue(Object? value) {
    if (value == null || value is bool || value is int) return value;
    if (value is double) return value.isFinite ? value : null;
    if (value is Duration) return value.inMilliseconds;
    if (value is Enum) return value.name;
    if (value is String && _safeString.hasMatch(value)) return value;
    return omitted;
  }
}

class _FileLineWriter {
  _FileLineWriter(this.file);

  final File file;
  Future<void> _pending = Future<void>.value();

  void write(String line) {
    _pending = _pending.then((_) async {
      try {
        await file.parent.create(recursive: true);
        await file.writeAsString('$line\n', mode: FileMode.append);
      } catch (_) {}
    });
  }

  Future<void> flush() => _pending;
}
