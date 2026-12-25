import 'dart:async';
import 'dart:math' as math;

import '../validation/error_taxonomy.dart';

/// Monotonic time source; returns time since an arbitrary origin.
typedef MonotonicClock = Duration Function();

/// Limits for one provider.
class RateLimits {
  const RateLimits({
    this.requestsPerMinute,
    this.tokensPerMinute,
    this.initialConcurrency = 2,
    this.minConcurrency = 1,
    this.maxConcurrency = 4,
    this.cleanBatchesToIncrease = 3,
    this.breakerThreshold = 5,
    this.breakerOpenFor = const Duration(seconds: 3),
    this.breakerLongestOpen = const Duration(seconds: 30),
    this.defaultRateLimitPause = const Duration(seconds: 10),
  });

  /// Requests per minute, or null for no limit.
  final int? requestsPerMinute;

  /// Prompt plus output tokens per minute, or null for no limit.
  final int? tokensPerMinute;

  final int initialConcurrency;
  final int minConcurrency;
  final int maxConcurrency;

  /// Clean batches in a row before concurrency grows by one.
  final int cleanBatchesToIncrease;

  /// Transient failures in a row that open the circuit breaker.
  final int breakerThreshold;

  /// How long it stays open. Each failed probe doubles that, up to
  /// [breakerLongestOpen]: a short hiccup must not cost much more time than
  /// it lasted, at the start of a film above all.
  final Duration breakerOpenFor;
  final Duration breakerLongestOpen;

  /// Pause after a rate limit that came without `Retry-After`.
  final Duration defaultRateLimitPause;
}

enum CircuitState { closed, open, halfOpen }

/// What [RateGovernor.tryAcquire] returns: a [GovernorPermit] or a
/// [GovernorWait].
sealed class AcquireResult {
  const AcquireResult();
}

/// Permission to send one request. Report its outcome exactly once with
/// [succeeded] or [failed] (or [release] if it was never sent).
class GovernorPermit extends AcquireResult {
  GovernorPermit._(this._governor, this.maxCues, this.isProbe);

  final RateGovernor _governor;

  /// When not null, send at most this many cues (a half-open probe).
  final int? maxCues;
  final bool isProbe;
  bool _done = false;

  void succeeded({int cues = 0, Duration? latency}) {
    if (_done) return;
    _done = true;
    _governor._onSuccess(this, cues: cues, latency: latency);
  }

  void failed(ClassifiedError error) {
    if (_done) return;
    _done = true;
    _governor._onFailure(this, error);
  }

  /// Gives the slot back without counting an outcome.
  void release() {
    if (_done) return;
    _done = true;
    _governor._release(this);
  }
}

/// Why a request cannot start now.
class GovernorWait extends AcquireResult {
  const GovernorWait(this.wait, this.reason);

  /// How long until it is worth asking again. [Duration.zero] when the wait
  /// is for an in-flight request to finish.
  final Duration wait;
  final String reason;

  @override
  String toString() => 'GovernorWait(${wait.inMilliseconds} ms, $reason)';
}

/// Paces requests to one provider:
///
/// - token buckets for requests and tokens per minute;
/// - AIMD concurrency: halved on a rate limit, plus one after
///   [RateLimits.cleanBatchesToIncrease] clean batches;
/// - a pause window from `Retry-After` (or a default) after a rate limit;
/// - a circuit breaker: [RateLimits.breakerThreshold] transient failures in
///   a row open it for [RateLimits.breakerOpenFor]; then one probe request
///   of a single cue is allowed (half-open), which closes it on success or
///   reopens it for longer on failure;
/// - a halt on daily quota, auth and config errors, which need the user or
///   another provider.
///
/// All decisions are synchronous and use the injected clock, so tests are
/// deterministic. [acquire] waits using the injected delay function.
class RateGovernor {
  RateGovernor({
    this.limits = const RateLimits(),
    MonotonicClock? clock,
    Future<void> Function(Duration)? delay,
  })  : _clock = clock ?? _stopwatchClock(),
        _delay = delay ?? ((d) => Future<void>.delayed(d)),
        _openFor = limits.breakerOpenFor,
        _concurrency = limits.initialConcurrency
            .clamp(limits.minConcurrency, limits.maxConcurrency)
            .toInt() {
    final now = _clock();
    _lastRefill = now;
    _requestTokens = (limits.requestsPerMinute ?? 0).toDouble();
    _tokenTokens = (limits.tokensPerMinute ?? 0).toDouble();
  }

  static MonotonicClock _stopwatchClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final RateLimits limits;
  final MonotonicClock _clock;
  final Future<void> Function(Duration) _delay;

  int _concurrency;
  int _inFlight = 0;
  int _cleanStreak = 0;
  int _transientStreak = 0;
  Duration? _pausedUntil;
  Duration? _openUntil;
  Duration _openFor;
  CircuitState _circuit = CircuitState.closed;
  bool _probeInFlight = false;
  ClassifiedError? _haltedBy;

  late Duration _lastRefill;
  late double _requestTokens;
  late double _tokenTokens;

  /// Records latency against batch size for batch sizing.
  final CapacityEstimator estimator = CapacityEstimator();

  int get concurrency => _concurrency;
  int get inFlight => _inFlight;
  CircuitState get circuit {
    _updateCircuit(_clock());
    return _circuit;
  }

  /// The error that stopped this provider (daily quota, auth, config).
  ClassifiedError? get haltedBy => _haltedBy;

  /// Remaining pause from a rate limit, or zero.
  Duration get pauseRemaining {
    final until = _pausedUntil;
    if (until == null) return Duration.zero;
    final left = until - _clock();
    return left.isNegative ? Duration.zero : left;
  }

  /// Clears a halt, for example after the user fixed the key.
  void resume() => _haltedBy = null;

  void _refill(Duration now) {
    final elapsed = now - _lastRefill;
    if (elapsed <= Duration.zero) return;
    _lastRefill = now;
    final minutes = elapsed.inMicroseconds / Duration.microsecondsPerMinute;
    final rpm = limits.requestsPerMinute;
    if (rpm != null) {
      _requestTokens = math.min(rpm.toDouble(), _requestTokens + rpm * minutes);
    }
    final tpm = limits.tokensPerMinute;
    if (tpm != null) {
      _tokenTokens = math.min(tpm.toDouble(), _tokenTokens + tpm * minutes);
    }
  }

  void _updateCircuit(Duration now) {
    if (_circuit == CircuitState.open &&
        _openUntil != null &&
        now >= _openUntil!) {
      _circuit = CircuitState.halfOpen;
    }
  }

  static Duration _minutesToWait(double deficit, int perMinute) {
    final micros =
        (deficit / perMinute * Duration.microsecondsPerMinute).ceil();
    return Duration(microseconds: math.max(1, micros));
  }

  /// A permit if a request of about [estimatedTokens] tokens may start now,
  /// otherwise a [GovernorWait] saying how long to wait.
  AcquireResult tryAcquire({int estimatedTokens = 0}) {
    final now = _clock();
    _refill(now);
    _updateCircuit(now);
    if (_haltedBy != null) {
      return GovernorWait(
          Duration.zero, 'halted: ${_haltedBy!.errorClass.name}');
    }
    final paused = _pausedUntil;
    if (paused != null && now < paused) {
      return GovernorWait(paused - now, 'rate limit pause');
    }
    if (_circuit == CircuitState.open) {
      return GovernorWait(_openUntil! - now, 'circuit open');
    }
    if (_circuit == CircuitState.halfOpen) {
      if (_probeInFlight) {
        return const GovernorWait(Duration.zero, 'probe in flight');
      }
    } else if (_inFlight >= _concurrency) {
      return const GovernorWait(Duration.zero, 'concurrency');
    }
    final rpm = limits.requestsPerMinute;
    if (rpm != null && _requestTokens < 1) {
      return GovernorWait(
          _minutesToWait(1 - _requestTokens, rpm), 'requests per minute');
    }
    final tpm = limits.tokensPerMinute;
    final needed =
        tpm == null ? 0.0 : math.min(estimatedTokens, tpm).toDouble();
    if (tpm != null && _tokenTokens < needed) {
      return GovernorWait(
          _minutesToWait(needed - _tokenTokens, tpm), 'tokens per minute');
    }
    if (rpm != null) _requestTokens -= 1;
    if (tpm != null) _tokenTokens -= needed;
    _inFlight++;
    if (_circuit == CircuitState.halfOpen) {
      _probeInFlight = true;
      return GovernorPermit._(this, 1, true);
    }
    return GovernorPermit._(this, null, false);
  }

  /// Waits until a request may start and returns its permit. Throws
  /// [TranslationFailure] when the governor is halted. When the wait is for
  /// an in-flight request, polls every [pollInterval].
  Future<GovernorPermit> acquire({
    int estimatedTokens = 0,
    Duration pollInterval = const Duration(milliseconds: 100),
    bool Function()? isCancelled,
  }) async {
    while (true) {
      if (isCancelled != null && isCancelled()) {
        throw const TranslationFailure(ClassifiedError(ErrorClass.cancelled));
      }
      final result = tryAcquire(estimatedTokens: estimatedTokens);
      switch (result) {
        case GovernorPermit():
          return result;
        case GovernorWait(:final wait):
          final halted = _haltedBy;
          if (halted != null) throw TranslationFailure(halted);
          await _delay(wait > Duration.zero ? wait : pollInterval);
      }
    }
  }

  void _release(GovernorPermit permit) {
    _inFlight = math.max(0, _inFlight - 1);
    if (permit.isProbe) _probeInFlight = false;
  }

  void _onSuccess(GovernorPermit permit,
      {required int cues, Duration? latency}) {
    _release(permit);
    _transientStreak = 0;
    if (permit.isProbe || _circuit != CircuitState.closed) _close();
    if (latency != null && cues > 0) estimator.record(cues, latency);
    _cleanStreak++;
    if (_cleanStreak >= limits.cleanBatchesToIncrease) {
      _cleanStreak = 0;
      _concurrency = math.min(limits.maxConcurrency, _concurrency + 1);
    }
  }

  void _onFailure(GovernorPermit permit, ClassifiedError error) {
    _release(permit);
    final now = _clock();
    _cleanStreak = 0;
    switch (error.errorClass) {
      case ErrorClass.rateLimited:
        _transientStreak = 0;
        _concurrency = math.max(limits.minConcurrency, _concurrency ~/ 2);
        final pause = error.retryAfter ?? limits.defaultRateLimitPause;
        final until = now + pause;
        if (_pausedUntil == null || until > _pausedUntil!) _pausedUntil = until;
        if (permit.isProbe) _open(now);
      case ErrorClass.transient:
      case ErrorClass.offline:
        _transientStreak++;
        if (permit.isProbe || _transientStreak >= limits.breakerThreshold) {
          _open(now);
        }
      case ErrorClass.dailyQuota:
      case ErrorClass.auth:
      case ErrorClass.config:
        _haltedBy = error;
      case ErrorClass.malformed:
      case ErrorClass.refusal:
      case ErrorClass.cancelled:
        // Content problems, not capacity problems: no pacing change. A
        // probe that ends this way still proves the provider answers.
        if (permit.isProbe && error.errorClass != ErrorClass.cancelled) {
          _close();
        }
    }
  }

  void _open(Duration now) {
    _circuit = CircuitState.open;
    _openUntil = now + _openFor;
    final longer = _openFor * 2;
    _openFor =
        longer < limits.breakerLongestOpen ? longer : limits.breakerLongestOpen;
    _transientStreak = 0;
  }

  void _close() {
    _circuit = CircuitState.closed;
    _openUntil = null;
    _openFor = limits.breakerOpenFor;
    _transientStreak = 0;
  }

  /// A rough token count for budgeting: about four characters per token for
  /// the prompt, and two per token for the Sinhala output.
  static int estimateTokens(
          {required int promptChars, int expectedOutputChars = 0}) =>
      (promptChars / 4).ceil() + (expectedOutputChars / 2).ceil();
}

/// Learns how request latency grows with batch size, from recent batches.
///
/// It fits `latency = a + b × cues` by least squares over the last
/// [window] samples, and reports the throughput that at least 75 % of
/// recent batches reached ([cuesPerSecondP75]), a conservative rate for
/// planning how far ahead translation can run.
class CapacityEstimator {
  CapacityEstimator({this.window = 20});

  final int window;
  final List<_Sample> _samples = <_Sample>[];

  int get sampleCount => _samples.length;

  void record(int cues, Duration latency) {
    if (cues <= 0 || latency <= Duration.zero) return;
    _samples.add(_Sample(cues, latency.inMicroseconds / 1e6));
    if (_samples.length > window) _samples.removeAt(0);
  }

  /// `(a, b)` of the latency fit in seconds, or null with fewer than two
  /// distinct batch sizes.
  ({double intercept, double slope})? get fit {
    if (_samples.length < 2) return null;
    final n = _samples.length;
    final meanX = _samples.fold<double>(0, (s, e) => s + e.cues) / n;
    final meanY = _samples.fold<double>(0, (s, e) => s + e.seconds) / n;
    var sxx = 0.0;
    var sxy = 0.0;
    for (final sample in _samples) {
      sxx += (sample.cues - meanX) * (sample.cues - meanX);
      sxy += (sample.cues - meanX) * (sample.seconds - meanY);
    }
    if (sxx == 0) return null;
    final slope = sxy / sxx;
    return (intercept: meanY - slope * meanX, slope: slope);
  }

  /// Expected latency of a batch of [cues], or null without a fit.
  Duration? predictLatency(int cues) {
    final f = fit;
    if (f == null) return null;
    final seconds = math.max(0.0, f.intercept + f.slope * cues);
    return Duration(microseconds: (seconds * 1e6).round());
  }

  /// Throughput (cues per second) reached by at least 75 % of recent
  /// batches, or null without samples.
  double? get cuesPerSecondP75 {
    if (_samples.isEmpty) return null;
    final rates = _samples.map((s) => s.cues / s.seconds).toList()..sort();
    // The 25th percentile of throughput: 75 % of batches were this fast or faster.
    final rank = 0.25 * (rates.length - 1);
    final low = rank.floor();
    final high = rank.ceil();
    return rates[low] + (rates[high] - rates[low]) * (rank - low);
  }

  /// The largest batch expected to finish within [target], clamped to
  /// `[min, max]`; [fallback] without a usable fit.
  int recommendedBatchSize({
    required Duration target,
    int min = 4,
    int max = 40,
    int fallback = 12,
  }) {
    final f = fit;
    if (f == null || f.slope <= 0) return fallback.clamp(min, max).toInt();
    final seconds = target.inMicroseconds / 1e6;
    final n = ((seconds - f.intercept) / f.slope).floor();
    return n.clamp(min, max).toInt();
  }
}

class _Sample {
  const _Sample(this.cues, this.seconds);

  final int cues;
  final double seconds;
}
