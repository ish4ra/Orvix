import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/translate/rate/rate_governor.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';

void main() {
  late Duration now;
  Duration clock() => now;

  setUp(() => now = Duration.zero);

  GovernorPermit permit(RateGovernor governor, {int tokens = 0}) {
    final result = governor.tryAcquire(estimatedTokens: tokens);
    expect(result, isA<GovernorPermit>(), reason: '$result');
    return result as GovernorPermit;
  }

  GovernorWait waiting(RateGovernor governor, {int tokens = 0}) {
    final result = governor.tryAcquire(estimatedTokens: tokens);
    expect(result, isA<GovernorWait>());
    return result as GovernorWait;
  }

  test('requests-per-minute bucket paces requests', () {
    final governor = RateGovernor(
      limits: const RateLimits(requestsPerMinute: 2, maxConcurrency: 8),
      clock: clock,
    );
    permit(governor).succeeded();
    permit(governor).succeeded();
    final wait = waiting(governor);
    expect(wait.reason, 'requests per minute');
    expect(wait.wait, const Duration(seconds: 30));
    now = const Duration(seconds: 30);
    permit(governor);
  });

  test('tokens-per-minute bucket paces large prompts', () {
    final governor = RateGovernor(
      limits: const RateLimits(tokensPerMinute: 1000),
      clock: clock,
    );
    permit(governor, tokens: 800).succeeded();
    final wait = waiting(governor, tokens: 600);
    expect(wait.reason, 'tokens per minute');
    expect(wait.wait, const Duration(seconds: 24));
    now = const Duration(seconds: 24);
    permit(governor, tokens: 600);
    // A request larger than the whole budget still runs once it is full.
    now = const Duration(minutes: 5);
    permit(governor, tokens: 5000);
  });

  test('AIMD halves on rate limit and grows after clean batches', () {
    final governor = RateGovernor(
      limits: const RateLimits(
        initialConcurrency: 4,
        maxConcurrency: 5,
        cleanBatchesToIncrease: 2,
      ),
      clock: clock,
    );
    final permits = <GovernorPermit>[
      for (var i = 0; i < 4; i++) permit(governor)
    ];
    expect(waiting(governor).reason, 'concurrency');

    permits[0].failed(const ClassifiedError(ErrorClass.rateLimited,
        retryAfter: Duration(seconds: 7)));
    expect(governor.concurrency, 2);
    expect(governor.pauseRemaining, const Duration(seconds: 7));
    expect(waiting(governor).reason, 'rate limit pause');

    for (final p in permits.skip(1)) {
      p.release();
    }
    now = const Duration(seconds: 7);
    permit(governor).succeeded();
    permit(governor).succeeded();
    expect(governor.concurrency, 3);
    for (var i = 0; i < 10; i++) {
      permit(governor).succeeded();
    }
    expect(governor.concurrency, 5);
  });

  test('rate limit without Retry-After uses the default pause', () {
    final governor = RateGovernor(clock: clock);
    permit(governor).failed(const ClassifiedError(ErrorClass.rateLimited));
    expect(governor.pauseRemaining, const Duration(seconds: 10));
    expect(governor.concurrency, 1);
  });

  test('circuit breaker opens, probes with one cue and closes', () {
    final governor =
        RateGovernor(limits: const RateLimits(maxConcurrency: 8), clock: clock);
    for (var i = 0; i < 5; i++) {
      permit(governor).failed(const ClassifiedError(ErrorClass.transient));
    }
    expect(governor.circuit, CircuitState.open);
    final wait = waiting(governor);
    expect(wait.reason, 'circuit open');
    expect(wait.wait, const Duration(seconds: 3));

    now = const Duration(seconds: 3);
    expect(governor.circuit, CircuitState.halfOpen);
    final probe = permit(governor);
    expect(probe.isProbe, isTrue);
    expect(probe.maxCues, 1);
    expect(waiting(governor).reason, 'probe in flight');

    // A failed probe reopens the breaker.
    probe.failed(const ClassifiedError(ErrorClass.offline));
    expect(governor.circuit, CircuitState.open);
    now = const Duration(seconds: 9);
    final second = permit(governor);
    expect(second.isProbe, isTrue);
    second.succeeded(cues: 1, latency: const Duration(seconds: 1));
    expect(governor.circuit, CircuitState.closed);
    expect(permit(governor).maxCues, isNull);
  });

  test('the breaker waits longer while the provider stays away', () {
    final governor =
        RateGovernor(limits: const RateLimits(maxConcurrency: 8), clock: clock);
    void failFiveTimes() {
      for (var i = 0; i < 5; i++) {
        permit(governor).failed(const ClassifiedError(ErrorClass.transient));
      }
    }

    failFiveTimes();
    final waits = <int>[];
    for (var i = 0; i < 6; i++) {
      final wait = waiting(governor).wait;
      waits.add(wait.inSeconds);
      now += wait;
      permit(governor).failed(const ClassifiedError(ErrorClass.transient));
    }
    expect(waits, <int>[3, 6, 12, 24, 30, 30]);

    // The next time it is a new hiccup.
    now += waiting(governor).wait;
    permit(governor).succeeded();
    failFiveTimes();
    expect(waiting(governor).wait, const Duration(seconds: 3));
  });

  test('a success resets the transient streak', () {
    final governor =
        RateGovernor(limits: const RateLimits(maxConcurrency: 8), clock: clock);
    for (var i = 0; i < 4; i++) {
      permit(governor).failed(const ClassifiedError(ErrorClass.transient));
    }
    permit(governor).succeeded();
    for (var i = 0; i < 4; i++) {
      permit(governor).failed(const ClassifiedError(ErrorClass.transient));
    }
    expect(governor.circuit, CircuitState.closed);
  });

  test('daily quota, auth and config halt the provider', () async {
    for (final errorClass in <ErrorClass>[
      ErrorClass.dailyQuota,
      ErrorClass.auth,
      ErrorClass.config,
    ]) {
      final governor = RateGovernor(clock: clock);
      permit(governor).failed(ClassifiedError(errorClass));
      expect(governor.haltedBy!.errorClass, errorClass);
      expect(waiting(governor).reason, startsWith('halted'));
      await expectLater(
        governor.acquire(),
        throwsA(isA<TranslationFailure>()
            .having((f) => f.error.errorClass, 'class', errorClass)),
      );
      governor.resume();
      permit(governor);
    }
  });

  test('acquire waits with the injected delay', () async {
    final delays = <Duration>[];
    final governor = RateGovernor(
      limits: const RateLimits(requestsPerMinute: 1),
      clock: clock,
      delay: (d) async {
        delays.add(d);
        now += d;
      },
    );
    (await governor.acquire()).succeeded();
    final second = await governor.acquire();
    expect(delays, <Duration>[const Duration(minutes: 1)]);
    expect(second.isProbe, isFalse);

    await expectLater(
      governor.acquire(isCancelled: () => true),
      throwsA(isA<TranslationFailure>()
          .having((f) => f.error.errorClass, 'class', ErrorClass.cancelled)),
    );
  });

  group('CapacityEstimator', () {
    test('fits latency against batch size and recommends a size', () {
      final estimator = CapacityEstimator();
      expect(estimator.fit, isNull);
      expect(estimator.recommendedBatchSize(target: const Duration(seconds: 8)),
          12);
      // latency = 1 s + 0.25 s per cue
      for (final cues in <int>[4, 8, 12, 16, 20]) {
        estimator.record(cues, Duration(milliseconds: 1000 + 250 * cues));
      }
      final fit = estimator.fit!;
      expect(fit.intercept, closeTo(1.0, 1e-9));
      expect(fit.slope, closeTo(0.25, 1e-9));
      expect(estimator.predictLatency(10), const Duration(milliseconds: 3500));
      expect(estimator.recommendedBatchSize(target: const Duration(seconds: 8)),
          28);
      expect(
          estimator.recommendedBatchSize(target: const Duration(seconds: 100)),
          40);
      expect(estimator.recommendedBatchSize(target: const Duration(seconds: 1)),
          4);
    });

    test('reports the p75 throughput conservatively', () {
      final estimator = CapacityEstimator(window: 4);
      // 1, 2, 3, 4 cues per second; the oldest sample drops out.
      estimator.record(10, const Duration(seconds: 100));
      for (final rate in <int>[1, 2, 3, 4]) {
        estimator.record(rate * 10, const Duration(seconds: 10));
      }
      expect(estimator.sampleCount, 4);
      expect(estimator.cuesPerSecondP75, closeTo(1.75, 1e-9));
    });

    test('learns from permits', () {
      final governor = RateGovernor(clock: clock);
      permit(governor).succeeded(cues: 10, latency: const Duration(seconds: 2));
      expect(governor.estimator.sampleCount, 1);
    });
  });

  test('estimateTokens is a simple deterministic budget', () {
    expect(
        RateGovernor.estimateTokens(promptChars: 400, expectedOutputChars: 100),
        150);
  });
}
