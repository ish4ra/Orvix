// AI Sinhala V2 Phase 3: the EDF translation scheduler, its session
// snapshot and its metrics. Time, playback and the provider are all fakes,
// so every test is deterministic.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/core/coverage_set.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/core/subtitle_timeline.dart';
import 'package:orvix/ai_subtitles/schedule/session_state.dart';
import 'package:orvix/ai_subtitles/schedule/translation_scheduler.dart';
import 'package:orvix/ai_subtitles/store/translation_journal.dart';
import 'package:orvix/ai_subtitles/translate/contract/prompt_builder.dart';
import 'package:orvix/ai_subtitles/translate/rate/rate_governor.dart';
import 'package:orvix/ai_subtitles/translate/redactor.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';

import 'fakes/fake_playback_clock.dart';
import 'fakes/manual_time_source.dart';
import 'fakes/scripted_provider.dart';

class _Rig {
  _Rig({
    int cues = 40,
    Duration position = Duration.zero,
    bool playing = false,
    int concurrency = 2,
    SchedulerConfig config = const SchedulerConfig(),
    this.journal,
    bool honorCancel = true,
    AiSubtitleMetrics? metrics,
    int sessionGen = 1,
    List<NormalizedCue>? cueList,
    SubtitleTimeline? timeline,
    ScriptedProvider? provider,
  }) : time = ManualTimeSource() {
    clock = FakePlaybackClock(time: time, position: position, playing: playing);
    this.provider = provider ?? ScriptedProvider(honorCancel: honorCancel);
    governor = RateGovernor(
      limits: RateLimits(
        initialConcurrency: concurrency,
        minConcurrency: 1,
        maxConcurrency: concurrency,
      ),
      clock: () => time.now,
    );
    scheduler = TranslationScheduler(
      clock: clock,
      timeline: timeline ?? SubtitleTimeline(cueList ?? dialogueCues(cues)),
      provider: this.provider,
      governor: governor,
      journal: journal,
      config: config,
      metrics: metrics,
      sessionGen: sessionGen,
      timerFactory: manualTimers(time),
      monotonicNow: () => time.now,
    );
  }

  final ManualTimeSource time;
  late final FakePlaybackClock clock;
  late final ScriptedProvider provider;
  late final RateGovernor governor;
  late final TranslationScheduler scheduler;
  final TranslationJournal? journal;

  ScriptedCall get last => provider.calls.last;

  Future<void> settle() => pumpEventQueue();

  Future<void> advance(Duration by) async {
    time.advance(by);
    await settle();
  }

  Future<void> dispose() async {
    await scheduler.dispose();
    await clock.dispose();
  }
}

void main() {
  group('EDF ordering', () {
    test('the first batch starts at the cue due first, not at cue 1', () async {
      // Cue n (1-based) starts at 3 * (n - 1) s; the playhead is at 60 s.
      final rig = _Rig(position: const Duration(seconds: 60));
      rig.scheduler.start();
      await rig.settle();
      expect(rig.provider.calls, isNotEmpty);
      expect(rig.provider.calls.first.cueNumbers.first, 21);
      // The second concurrent batch continues where the first one ended.
      final second = rig.provider.calls[1].cueNumbers;
      expect(second.first, rig.provider.calls.first.cueNumbers.last + 1);
      await rig.dispose();
    });

    test('look-behind cues come after every cue still to show', () async {
      final rig = _Rig(cues: 30, position: const Duration(seconds: 60));
      final order = rig.scheduler.pendingInDeadlineOrder();
      // Ahead: cues 21..30 (indexes 20..29) in start order.
      expect(order.take(10), <int>[for (var i = 20; i < 30; i++) i]);
      // Behind: within 30 s, nearest first (index 19 ends at 59 s).
      expect(order.skip(10).first, 19);
      expect(order.skip(10), everyElement(lessThan(20)));
      // Nothing older than the 30 s look-behind.
      expect(order, everyElement(greaterThanOrEqualTo(10)));
      await rig.dispose();
    });

    test('the deadline scales with playback speed', () async {
      final rig = _Rig();
      rig.clock.setSpeed(2.0);
      // Cue index 10 starts at 30 s; at 2x it is due in 15 s.
      expect(rig.scheduler.deadlineSeconds(10), closeTo(15, 1e-9));
      await rig.dispose();
    });
  });

  group('adaptive batch size', () {
    test('urgent work uses a small 6-10 cue batch', () async {
      final rig = _Rig();
      final size = rig.scheduler.batchSizeFor(1.5);
      expect(size, inInclusiveRange(6, 10));
      expect(size, 8);
      await rig.dispose();
    });

    test('steady state starts at 12 and grows toward Bmax with measurements',
        () async {
      final rig = _Rig(config: const SchedulerConfig(maxBatch: 40));
      expect(rig.scheduler.batchSizeFor(120), 12);
      // 1 s per request plus 0.1 s per cue.
      for (final cues in <int>[5, 10, 20, 30]) {
        rig.governor.estimator
            .record(cues, Duration(milliseconds: 1000 + 100 * cues));
      }
      // A far deadline: as large as the provider allows.
      expect(rig.scheduler.batchSizeFor(120), 40);
      // Due in 5 s: (5 - 2 margin - 1) / 0.1 = 20 cues.
      expect(rig.scheduler.batchSizeFor(5), 20);
      // Never below the minimum.
      expect(rig.scheduler.batchSizeFor(4.1), greaterThanOrEqualTo(6));
      await rig.dispose();
    });

    test('the first dispatched batch at an urgent playhead is small', () async {
      final rig = _Rig(position: const Duration(seconds: 30), concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      expect(rig.provider.calls, hasLength(1));
      expect(rig.provider.calls.first.ids.length, inInclusiveRange(6, 10));
      await rig.dispose();
    });
  });

  group('streaming commit', () {
    test('each validated item is visible at once, before the batch ends',
        () async {
      final rig = _Rig(concurrency: 1);
      var notified = 0;
      rig.scheduler.addListener(() => notified++);
      rig.scheduler.start();
      await rig.settle();
      final call = rig.last;
      expect(rig.scheduler.isTranslated(0), isFalse);

      call.item('1');
      await rig.settle();
      expect(call.isOpen, isTrue);
      expect(rig.scheduler.isTranslated(0), isTrue);
      expect(rig.scheduler.isTranslated(1), isFalse);
      expect(notified, greaterThan(0));
      final shown = rig.scheduler.cuesAt(const Duration(milliseconds: 500));
      expect(shown.single.isTranslated, isTrue);
      expect(shown.single.sinhala!.text, fakeSinhalaFor('1'));
      // Timing is the English cue's, untouched.
      expect(
          shown.single.sinhala!.start, rig.scheduler.timeline.cues.first.start);
      expect(shown.single.sinhala!.end, rig.scheduler.timeline.cues.first.end);

      call.item('2');
      await rig.settle();
      expect(rig.scheduler.isTranslated(1), isTrue);
      await rig.dispose();
    });

    test('commits go to the journal and the glossary', () async {
      final dir = await Directory.systemTemp.createTemp('orvix_sched_');
      addTearDown(() => dir.delete(recursive: true));
      final journal = await TranslationJournal.open(
        root: dir,
        titleKey: 'movie-1',
        target: 'si',
        providerModelHash: 'abc123',
        promptVersion: kPromptVersion,
      );
      final rig = _Rig(cues: 6, concurrency: 1, journal: journal);
      rig.scheduler.start();
      await rig.settle();
      rig.last.replyAll();
      await rig.settle();
      await journal.flush();
      expect(journal.length, 6);

      // A new session on the same title starts with everything cached.
      final journal2 = await TranslationJournal.open(
        root: dir,
        titleKey: 'movie-1',
        target: 'si',
        providerModelHash: 'abc123',
        promptVersion: kPromptVersion,
      );
      final rig2 = _Rig(cues: 6, concurrency: 1, journal: journal2);
      rig2.scheduler.start();
      await rig2.settle();
      expect(rig2.provider.calls, isEmpty);
      expect(rig2.scheduler.translatedCueCount, 6);
      expect(rig2.scheduler.translatedCue(2)!.text, fakeSinhalaFor('3'));
      await rig.dispose();
      await rig2.dispose();
    });

    test('a speaker-dash cue is shown only once both speakers arrive',
        () async {
      final cues = <NormalizedCue>[
        NormalizedCue(
          start: Duration.zero,
          end: const Duration(seconds: 2),
          lines: const <CueLine>[
            CueLine('Where are you going right now?', speakerDash: true),
            CueLine('I am going home to my family.', speakerDash: true),
          ],
        ),
        ...dialogueCues(5, start: const Duration(seconds: 3)),
      ];
      final rig = _Rig(cueList: cues, concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      expect(rig.last.ids.take(2), <String>['1a', '1b']);
      rig.last.item('1a');
      await rig.settle();
      expect(rig.scheduler.isTranslated(0), isFalse);
      rig.last.item('1b');
      await rig.settle();
      final si = rig.scheduler.translatedCue(0)!;
      expect(si.lines, hasLength(2));
      expect(si.lines.every((line) => line.speakerDash), isTrue);
      await rig.dispose();
    });
  });

  group('seek', () {
    test('after a 250 ms debounce one request makes room, the farthest',
        () async {
      // 400 cues, one every 3 s (20 minutes). Two requests at a time.
      final rig = _Rig(cues: 400, concurrency: 2);
      rig.scheduler.start();
      await rig.settle();
      final [first, second] = rig.provider.calls;

      rig.clock.seek(const Duration(seconds: 90));
      await rig.advance(const Duration(milliseconds: 100));
      expect(rig.scheduler.timelineGen, 0, reason: 'still debouncing');
      // A second scrub restarts the debounce.
      rig.clock.seek(const Duration(minutes: 15));
      await rig.advance(const Duration(milliseconds: 200));
      expect(rig.scheduler.timelineGen, 0);
      await rig.advance(const Duration(milliseconds: 60));
      expect(rig.scheduler.timelineGen, 1);

      // New work starts at the new playhead (cue 301 starts at 900 s).
      expect(first.cancelled, isTrue);
      expect(rig.provider.calls, hasLength(3));
      expect(rig.last.cueNumbers.first, 301);
      // The other one is paid for, and its lines are kept for a way back.
      expect(second.cancelled, isFalse);
      second.replyAll();
      await rig.settle();
      expect(rig.scheduler.isTranslated(second.cueNumbers.first - 1), isTrue);
      await rig.dispose();
    });

    test('nothing is cancelled while there is room for the new lines',
        () async {
      final rig = _Rig(
        cueList: <NormalizedCue>[
          ...dialogueCues(8),
          ...dialogueCues(20, start: const Duration(minutes: 15)),
        ],
        concurrency: 2,
      );
      rig.scheduler.start();
      await rig.settle();
      final first = rig.provider.calls.single;
      rig.clock.seek(const Duration(minutes: 15));
      await rig.advance(const Duration(milliseconds: 300));
      expect(rig.last.cueNumbers.first, 9);
      expect(first.cancelled, isFalse);
      await rig.dispose();
    });

    test('a batch near the new playhead keeps running and still commits',
        () async {
      final rig = _Rig(cues: 400, concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      final first = rig.last;
      expect(first.cueNumbers.first, 1);

      rig.clock.seek(const Duration(seconds: 20));
      await rig.advance(const Duration(milliseconds: 300));
      expect(rig.scheduler.timelineGen, 1);
      expect(first.cancelled, isFalse);

      first.replyAll();
      await rig.settle();
      for (final number in first.cueNumbers) {
        expect(rig.scheduler.isTranslated(number - 1), isTrue);
      }
      await rig.dispose();
    });

    test('items from a cancelled seek window never bleed in', () async {
      final rig = _Rig(cues: 400, concurrency: 1, honorCancel: false);
      rig.scheduler.start();
      await rig.settle();
      final stale = rig.last;
      rig.clock.seek(const Duration(minutes: 10));
      await rig.advance(const Duration(milliseconds: 300));
      expect(stale.cancelled, isTrue);
      // The provider ignores the cancellation and answers anyway.
      stale.replyAll();
      await rig.settle();
      for (final number in stale.cueNumbers) {
        expect(rig.scheduler.isTranslated(number - 1), isFalse,
            reason: 'cue $number came from a cancelled window');
      }
      await rig.dispose();
    });

    test('a disposed session drops late results; the next session is clean',
        () async {
      final provider = ScriptedProvider(honorCancel: false);
      final a = _Rig(cues: 20, concurrency: 1, provider: provider);
      a.scheduler.start();
      await a.settle();
      final late = provider.calls.last;
      await a.scheduler.dispose();

      final b =
          _Rig(cues: 20, concurrency: 1, sessionGen: 2, provider: provider);
      b.scheduler.start();
      await b.settle();
      late.replyAll();
      await b.settle();
      expect(a.scheduler.translatedCueCount, 0);
      expect(b.scheduler.translatedCueCount, 0);
      expect(b.scheduler.snapshot.sessionGen, 2);
      await a.clock.dispose();
      await b.dispose();
    });

    test('seekRecovered is measured once Sinhala exists at the new playhead',
        () async {
      final lines = <String>[];
      final rig = _Rig(
        cues: 400,
        concurrency: 1,
        metrics: AiSubtitleMetrics(sink: lines.add),
      );
      rig.scheduler.start();
      await rig.settle();
      rig.clock.seek(const Duration(minutes: 10));
      await rig.advance(const Duration(milliseconds: 300));
      expect(lines.where((l) => l.contains('"seekStart"')), hasLength(1));
      expect(lines.where((l) => l.contains('"seekRecovered"')), isEmpty);
      rig.last.replyAll();
      await rig.settle();
      final recovered =
          lines.where((l) => l.contains('"seekRecovered"')).toList();
      expect(recovered, hasLength(1));
      expect(recovered.single, contains('"latencyMs"'));
      await rig.dispose();
    });
  });

  group('partial batches and protocol', () {
    test('missing items are re-queued alone; the final attempt is small JSON',
        () async {
      final rig = _Rig(cues: 12, concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      final firstCall = rig.last;
      expect(firstCall.ids, contains('3'));
      firstCall.replyAll(skip: <String>{'3'});
      await rig.settle();
      expect(rig.scheduler.isTranslated(2), isFalse);
      expect(rig.scheduler.isTranslated(3), isTrue);

      // Attempt 2: cue 3 again, with any other pending cues.
      final second = rig.last;
      expect(second, isNot(same(firstCall)));
      expect(second.cueNumbers.first, 3);
      second.replyAll(skip: <String>{'3'});
      await rig.settle();

      // Attempt 3, the last: a small batch in JSON.
      final third = rig.last;
      expect(third.cueNumbers.first, 3);
      expect(third.ids.length, lessThanOrEqualTo(2));
      expect(third.protocol, ResponseProtocol.json);
      third.replyAll(skip: <String>{'3'});
      await rig.settle();

      // Out of attempts: English for good, and the queue moves on.
      expect(rig.scheduler.fallbackCueIndexes, contains(2));
      final shown =
          rig.scheduler.cuesAt(const Duration(seconds: 6, milliseconds: 500));
      expect(shown.single.isEnglishFallback, isTrue);
      await rig.dispose();
    });

    test('a rejected translation counts as an attempt and is retried',
        () async {
      final rig = _Rig(cues: 8, concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      final call = rig.last;
      // English echoed back: rejected by the validator.
      call.item('1', 'This is spoken line number 1 here');
      for (final id in call.ids.skip(1)) {
        call.item(id);
      }
      call.close();
      await rig.settle();
      expect(rig.scheduler.isTranslated(0), isFalse);
      expect(rig.last.cueNumbers.first, 1);
      rig.last.replyAll();
      await rig.settle();
      expect(rig.scheduler.isTranslated(0), isTrue);
      await rig.dispose();
    });

    test('two malformed line replies switch the session to JSON', () async {
      final rig = _Rig(cues: 30, concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      expect(rig.scheduler.currentProtocol, ResponseProtocol.lines);
      rig.last.fail(ErrorClass.malformed);
      await rig.settle();
      expect(rig.scheduler.currentProtocol, ResponseProtocol.lines);
      // An empty reply is malformed too.
      rig.last.close();
      await rig.settle();
      expect(rig.scheduler.malformedReplies, 2);
      expect(rig.scheduler.currentProtocol, ResponseProtocol.json);
      expect(rig.last.protocol, ResponseProtocol.json);
      await rig.dispose();
    });
  });

  group('refusal bisection', () {
    test('halves down to one cue, reinforces once, then falls back to English',
        () async {
      final rig =
          _Rig(cues: 20, concurrency: 1, position: const Duration(seconds: 30));
      rig.scheduler.start();
      await rig.settle();
      final sizes = <int>[];
      // The urgent first batch has 8 cues.
      for (var step = 0; step < 4; step++) {
        sizes.add(rig.last.ids.length);
        rig.last.fail(ErrorClass.refusal);
        await rig.settle();
      }
      expect(sizes, <int>[8, 4, 2, 1]);
      // The single cue is retried once with the reinforcement.
      final reinforced = rig.last;
      expect(reinforced.ids, hasLength(1));
      expect(reinforced.request.prompt.system,
          contains(kFaithfulFictionReinforcement));
      final refusedIndex = reinforced.cueNumbers.single - 1;
      reinforced.fail(ErrorClass.refusal);
      await rig.settle();
      expect(rig.scheduler.fallbackCueIndexes, contains(refusedIndex));
      // The queue never stalls: the next batch is already out.
      expect(rig.last, isNot(same(reinforced)));
      expect(rig.last.isOpen, isTrue);
      expect(rig.last.request.prompt.system,
          isNot(contains(kFaithfulFictionReinforcement)));
      await rig.dispose();
    });
  });

  group('startup gate', () {
    test('soft gate opens after 3 s even when nothing is ready', () async {
      final rig = _Rig(concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      StartGateOutcome? outcome;
      unawaited(rig.scheduler.startGate().then((o) => outcome = o));
      await rig.advance(const Duration(milliseconds: 2900));
      expect(outcome, isNull);
      await rig.advance(const Duration(milliseconds: 100));
      expect(outcome, StartGateOutcome.timedOut);
      expect(rig.scheduler.snapshot.phase, AiSubtitleSessionPhase.catchingUp);
      // Paused at 0 ms: cue 1 is on screen, in English for now.
      expect(rig.scheduler.snapshot.isUsingFallbackEnglish, isTrue);
      await rig.dispose();
    });

    test('soft gate opens as soon as the first cue is translated', () async {
      final rig = _Rig(concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      StartGateOutcome? outcome;
      unawaited(rig.scheduler.startGate().then((o) => outcome = o));
      await rig.advance(const Duration(milliseconds: 800));
      rig.last.item('1');
      await rig.settle();
      expect(outcome, StartGateOutcome.ready);
      await rig.dispose();
    });

    test('hard gate waits for 30 s ahead and capacity >= 1.2x', () async {
      final rig = _Rig(
        cues: 200,
        concurrency: 1,
        config: const SchedulerConfig(gatePolicy: StartGatePolicy.hard),
      );
      rig.scheduler.start();
      await rig.settle();
      StartGateOutcome? outcome;
      unawaited(rig.scheduler.startGate().then((o) => outcome = o));
      expect(rig.scheduler.shouldHoldPlayback, isTrue);

      // The first (urgent) batch: 8 cues = 24 s. Not enough yet, even after
      // the soft gate's 3 s.
      await rig.advance(const Duration(seconds: 1));
      rig.last.replyAll();
      await rig.settle();
      await rig.advance(const Duration(seconds: 3));
      expect(outcome, isNull);
      expect(rig.scheduler.readyAheadAt(Duration.zero),
          lessThan(const Duration(seconds: 30)));

      // The next batch covers well past 30 s and was fast.
      await rig.advance(const Duration(seconds: 1));
      rig.last.replyAll();
      await rig.settle();
      expect(rig.scheduler.readyAheadAt(Duration.zero),
          greaterThanOrEqualTo(const Duration(seconds: 30)));
      expect(rig.scheduler.capacityRatio, greaterThan(1.2));
      await rig.advance(const Duration(seconds: 1));
      expect(outcome, StartGateOutcome.ready);
      expect(rig.scheduler.shouldHoldPlayback, isFalse);
      await rig.dispose();
    });
  });

  group('degraded', () {
    for (final reason in <ErrorClass>[ErrorClass.auth, ErrorClass.dailyQuota]) {
      test('${reason.name} stops translation but cached cues stay readable',
          () async {
        final rig = _Rig(cues: 60, concurrency: 1);
        rig.scheduler.start();
        await rig.settle();
        rig.last.replyAll();
        await rig.settle();
        final translatedBefore = rig.scheduler.translatedCueCount;
        expect(translatedBefore, greaterThan(0));

        rig.last.fail(reason);
        await rig.settle();
        final snapshot = rig.scheduler.snapshot;
        expect(snapshot.phase, AiSubtitleSessionPhase.degraded);
        expect(snapshot.degradedReason, reason);
        final callsAfter = rig.provider.calls.length;
        await rig.advance(const Duration(seconds: 30));
        expect(rig.provider.calls.length, callsAfter,
            reason: 'no new requests after ${reason.name}');
        // Cached cues stay on screen.
        final shown = rig.scheduler.cuesAt(const Duration(milliseconds: 500));
        expect(shown.single.isTranslated, isTrue);
        expect(rig.scheduler.translatedCueCount, translatedBefore);
        expect(await rig.scheduler.startGate(), StartGateOutcome.degraded);
        await rig.dispose();
      });
    }

    test('offline degrades, then recovers on the next successful batch',
        () async {
      final rig = _Rig(cues: 60, concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      rig.last.fail(ErrorClass.offline);
      await rig.settle();
      expect(rig.scheduler.snapshot.phase, AiSubtitleSessionPhase.degraded);
      expect(rig.scheduler.snapshot.degradedReason, ErrorClass.offline);
      await rig.advance(const Duration(seconds: 2));
      expect(rig.last.isOpen, isTrue, reason: 'retried after the pause');
      rig.last.replyAll();
      await rig.settle();
      expect(rig.scheduler.snapshot.degradedReason, isNull);
      expect(
          rig.scheduler.snapshot.phase, isNot(AiSubtitleSessionPhase.degraded));
      await rig.dispose();
    });

    test('a passing hiccup is not reported, one that goes on is', () async {
      final rig = _Rig(cues: 60, concurrency: 1);
      ErrorClass? reason() => rig.scheduler.snapshot.degradedReason;
      Future<void> fail() async {
        rig.last.fail(ErrorClass.transient);
        await rig.settle();
      }

      rig.scheduler.start();
      await rig.settle();
      await fail();
      await fail();
      rig.last.replyAll();
      await rig.settle();
      await fail();
      await fail();
      expect(reason(), isNull);
      await fail();
      expect(reason(), ErrorClass.transient);

      expect(rig.last.isOpen, isTrue, reason: 'it keeps trying');
      rig.last.item(rig.last.ids.first);
      await rig.settle();
      expect(reason(), isNull, reason: 'the first line ends it');
      await rig.dispose();
    });

    test('asks once more ten minutes after the daily limit', () async {
      final rig = _Rig(cues: 400, concurrency: 1, playing: true);
      rig.scheduler.start();
      await rig.settle();
      rig.last.fail(ErrorClass.dailyQuota);
      await rig.settle();
      await rig.advance(const Duration(minutes: 9));
      expect(rig.provider.calls, hasLength(1));
      // Still used up: one request, and nothing changes on screen.
      await rig.advance(const Duration(minutes: 1, seconds: 1));
      expect(rig.provider.calls, hasLength(2));
      expect(rig.scheduler.snapshot.degradedReason, ErrorClass.dailyQuota);
      rig.last.fail(ErrorClass.dailyQuota);
      await rig.settle();
      await rig.advance(const Duration(minutes: 9));
      expect(rig.provider.calls, hasLength(2));
      // A new day.
      await rig.advance(const Duration(minutes: 1, seconds: 1));
      expect(rig.provider.calls, hasLength(3));
      rig.last.replyAll();
      await rig.settle();
      expect(rig.scheduler.snapshot.degradedReason, isNull);
      expect(rig.last.isOpen, isTrue, reason: 'it goes on');
      await rig.dispose();
    });

    test('a reply that breaks off half-way holds nothing back', () async {
      final rig = _Rig(cues: 60, concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      final first = rig.last;
      for (final id in first.ids.take(3)) {
        first.item(id);
      }
      first.fail(ErrorClass.transient);
      await rig.settle();
      expect(rig.provider.calls, hasLength(2), reason: 'no pause');
      expect(rig.last.ids.first, first.ids[3]);
      expect(rig.scheduler.snapshot.degradedReason, isNull);
      await rig.dispose();
    });

    test('what stopped the provider is not replaced by a later hiccup',
        () async {
      final rig = _Rig(cues: 60, concurrency: 2);
      rig.scheduler.start();
      await rig.settle();
      final [first, second] = rig.provider.open;
      first.fail(ErrorClass.dailyQuota);
      await rig.settle();
      second.item(second.ids.first);
      second.fail(ErrorClass.transient);
      await rig.settle();
      expect(rig.scheduler.snapshot.degradedReason, ErrorClass.dailyQuota);
      await rig.dispose();
    });
  });

  group('a transcript that is still being read', () {
    // The lines up to [to], and what is known of the title with them.
    SubtitleTimeline read(List<NormalizedCue> film, Duration to,
            {Duration from = Duration.zero}) =>
        SubtitleTimeline(
          film.where((cue) => cue.start >= from && cue.start < to),
          read: CoverageSet()..add(from, to),
        );

    final film = dialogueCues(400);
    const minute = Duration(minutes: 1);

    test('no request is lost and no line is asked for twice', () async {
      final rig = _Rig(timeline: read(film, minute), concurrency: 2);
      rig.scheduler.start();
      await rig.settle();
      final [first, second] = rig.provider.calls;
      expect([...first.cueNumbers, ...second.cueNumbers],
          [for (var i = 1; i <= 20; i++) i]);
      // It grows every second, as it does while a film is read.
      for (var seconds = 61; seconds < 120; seconds++) {
        rig.scheduler.updateTimeline(read(film, Duration(seconds: seconds)));
        await rig.advance(const Duration(seconds: 1));
      }
      expect(first.cancelled || second.cancelled, isFalse);
      first.replyAll();
      second.replyAll();
      await rig.settle();
      expect(rig.scheduler.translatedCueCount, 20);
      final asked = rig.provider.calls.expand((call) => call.ids).toList();
      expect(asked.toSet(), hasLength(asked.length));
      await rig.dispose();
    });

    test('an answer finds its line after earlier lines came in', () async {
      // Resumed at 10:00; the part before it is read later.
      const resumed = Duration(minutes: 10);
      final rig = _Rig(
          timeline: read(film, const Duration(minutes: 11), from: resumed),
          position: resumed,
          concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      expect(rig.last.ids.first, '1');
      rig.scheduler.updateTimeline(SubtitleTimeline(film));
      rig.last.item('1');
      await rig.settle();
      expect(rig.scheduler.isTranslated(0), isFalse);
      expect(rig.scheduler.isTranslated(200), isTrue);
      expect(
          rig.scheduler
              .cuesAt(resumed + const Duration(seconds: 1))
              .single
              .isTranslated,
          isTrue);
      await rig.dispose();
    });

    test('better timing moves the Sinhala and the running requests along',
        () async {
      final rig = _Rig(cueList: film.sublist(0, 20), concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      final call = rig.last..item('1');
      await rig.settle();
      const later = Duration(seconds: 40);
      rig.scheduler.updateTimeline(
        SubtitleTimeline(<NormalizedCue>[
          for (final cue in film.sublist(0, 20))
            cue.copyWith(start: cue.start + later, end: cue.end + later),
        ]),
        timingTrust: TimingTrust.aligned,
      );
      expect(call.cancelled, isFalse);
      call.item('2');
      await rig.settle();
      expect(rig.scheduler.cuesAt(const Duration(seconds: 1)), isEmpty);
      for (final at in <int>[41, 44]) {
        final shown = rig.scheduler.cuesAt(Duration(seconds: at)).single;
        expect(shown.sinhala?.start, shown.source.start);
      }
      expect(rig.scheduler.snapshot.timingTrust, TimingTrust.aligned);
      await rig.dispose();
    });

    test('a request for lines that are not in the film is given up', () async {
      final rig = _Rig(cueList: film.sublist(0, 8), concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      final stale = rig.last;
      rig.scheduler.updateTimeline(SubtitleTimeline(<NormalizedCue>[
        for (final cue in dialogueCues(8))
          cue.copyWith(lines: <CueLine>[
            CueLine('Another film says ${cue.start.inSeconds} here'),
          ]),
      ]));
      await rig.settle();
      expect(stale.cancelled, isTrue);
      expect(rig.last, isNot(same(stale)));
      expect(rig.last.cueNumbers.first, 1);
      await rig.dispose();
    });

    test('a few lines that can wait go with the next ones', () async {
      final rig = _Rig(
        timeline: read(film, minute),
        concurrency: 1,
        playing: true,
      );
      rig.scheduler.start();
      await rig.settle();
      rig.last.replyAll();
      await rig.settle();
      rig.last.replyAll();
      await rig.settle();
      expect(rig.scheduler.translatedCueCount, 20);
      final before = rig.provider.calls.length;
      // Two more lines, due in a minute.
      rig.scheduler.updateTimeline(read(film, const Duration(seconds: 66)));
      await rig.settle();
      expect(rig.provider.calls, hasLength(before));
      // Nothing else comes: they go out in time all the same.
      await rig.advance(const Duration(seconds: 40));
      expect(rig.last.cueNumbers, <int>[21, 22]);
      await rig.dispose();
    });

    test('its end is not the end of the film', () async {
      final rig = _Rig(timeline: read(film, minute), concurrency: 2);
      rig.scheduler.start();
      await rig.settle();
      for (final call in rig.provider.calls) {
        call.replyAll();
      }
      await rig.settle();
      expect(rig.scheduler.snapshot.readyAhead, minute);
      // At 0:55 there are five seconds left, whatever comes after them.
      rig.clock.seek(const Duration(seconds: 55));
      await rig.advance(const Duration(milliseconds: 300));
      expect(rig.scheduler.snapshot.phase, AiSubtitleSessionPhase.catchingUp);
      expect(rig.scheduler.snapshot.lacksSinhala, isFalse);
      rig.clock.seek(minute);
      await rig.advance(const Duration(milliseconds: 300));
      expect(rig.scheduler.snapshot.lacksSinhala, isTrue);
      await rig.dispose();
    });
  });

  group('how far ahead', () {
    test('ten minutes at first, the whole title once it is being watched',
        () async {
      // Two hours, one cue every 3 s.
      final rig = _Rig(cues: 2400, concurrency: 1, playing: true);
      rig.scheduler.start();
      int lastPending() =>
          rig.scheduler.pendingInDeadlineOrder().reduce(math.max);
      await rig.settle();
      expect(lastPending(), inInclusiveRange(199, 201));
      await rig.advance(const Duration(minutes: 9));
      expect(lastPending(), lessThan(400));
      // A pause is not watching.
      rig.clock.pause();
      await rig.advance(const Duration(minutes: 30));
      expect(lastPending(), lessThan(400));
      rig.clock.play();
      await rig.advance(const Duration(minutes: 2));
      expect(lastPending(), 2399);
      await rig.dispose();
    });
  });

  group('snapshot and metrics', () {
    test('ready once 10 s ahead is translated', () async {
      final rig = _Rig(cues: 60, concurrency: 1);
      rig.scheduler.start();
      await rig.settle();
      expect(rig.scheduler.snapshot.phase, AiSubtitleSessionPhase.catchingUp);
      rig.last.replyAll();
      await rig.settle();
      final snapshot = rig.scheduler.snapshot;
      expect(snapshot.phase, AiSubtitleSessionPhase.ready);
      expect(snapshot.readyAhead,
          greaterThanOrEqualTo(const Duration(seconds: 10)));
      expect(snapshot.totalCueCount, 60);
      expect(snapshot.translatedCueCount, rig.scheduler.translatedCueCount);
      await rig.dispose();
    });

    test('metrics never contain cue text or keys', () async {
      const key = 'AIzaSyFAKE-orvix-test-key-000000000000000';
      final lines = <String>[];
      final redactor = Redactor(secrets: <String>[key]);
      final metrics = AiSubtitleMetrics(sink: lines.add, redactor: redactor);
      metrics.mark(AiSubtitleMetricEvent.playStart, sessionGen: 1);
      metrics.mark(
        AiSubtitleMetricEvent.sourceResolved,
        fields: <String, Object?>{
          'kind': 'embedded',
          'text': 'This is spoken line number 1 here',
          'url': 'https://example.com/v.mkv?key=$key',
          'apiKey': key,
          'si': fakeSinhalaFor('1'),
          'ms': const Duration(milliseconds: 42),
        },
      );
      final rig = _Rig(cues: 10, concurrency: 1, metrics: metrics);
      rig.scheduler.start();
      await rig.settle();
      rig.last.replyAll();
      await rig.settle();
      expect(lines, isNotEmpty);
      final all = lines.join('\n');
      expect(all, isNot(contains(key)));
      expect(all, isNot(contains('spoken line')));
      expect(all, isNot(contains('example.com')));
      expect(all, isNot(contains('ඔබට')));
      expect(all, contains('"kind":"embedded"'));
      expect(all, contains('"ms":42'));
      expect(all, contains('"firstSinhalaCue"'));
      expect(all, contains('"batchDone"'));
      expect(
          metrics.latency(AiSubtitleMetricEvent.playStart,
              AiSubtitleMetricEvent.sourceResolved),
          isNotNull);
      await rig.dispose();
    });

    test('the file sink appends one JSON record per line', () async {
      final dir = await Directory.systemTemp.createTemp('orvix_metrics_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/logs/ai_sub.jsonl');
      final metrics = AiSubtitleMetrics.toFile(file);
      metrics.mark(AiSubtitleMetricEvent.playStart);
      metrics.mark(AiSubtitleMetricEvent.degraded,
          fields: <String, Object?>{'reason': ErrorClass.auth});
      await metrics.flush();
      final lines = await file.readAsLines();
      expect(lines, hasLength(2));
      expect(lines.last, contains('"reason":"auth"'));
    });

    test('dispose cancels in-flight work and stops the session', () async {
      final rig = _Rig(cues: 60, concurrency: 2);
      rig.scheduler.start();
      await rig.settle();
      final open = rig.provider.open;
      expect(open, hasLength(2));
      await rig.scheduler.dispose();
      expect(open.every((call) => call.cancelled), isTrue);
      expect(rig.scheduler.snapshot.phase, AiSubtitleSessionPhase.stopped);
      expect(rig.time.pendingTimers, 0);
      await rig.clock.dispose();
    });
  });
}
