// Whole evenings in simulated time, from the first line to the last, with
// the real engine. On a television Sinhala stopped in the middle of the film
// again and again, came back with a "සිංහල • ready" banner, and stopped
// again. Every part worked in its own test; only a whole film shows what the
// viewer gets.
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/acquire/media_context.dart';
import 'package:orvix/ai_subtitles/acquire/sources/embedded_progressive_source.dart';
import 'package:orvix/ai_subtitles/acquire/sources/transcript_source.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/translate/provider.dart';
import 'package:orvix/ai_subtitles/translate/provider_registry.dart';
import 'package:orvix/ai_subtitles/translate/providers/key_fallback_provider.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_playback_clock.dart';
import 'fakes/film_night.dart';
import 'fakes/manual_time_source.dart';
import 'fakes/scripted_provider.dart';

const _preparing = 'සිංහල • preparing';

/// An online subtitle: every line at once.
class _OnlineSubtitle implements TranscriptSource {
  _OnlineSubtitle(this.film);

  final List<NormalizedCue> film;

  @override
  String get id => 'opensubtitles-exact';

  @override
  TimingTrust get trust => TimingTrust.exact;

  @override
  SourceTier get tier => SourceTier.exact;

  @override
  bool appliesTo(MediaContext context) => true;

  @override
  Stream<TranscriptUpdate> open(
      MediaContext context, CancelToken cancel) async* {
    yield FullTranscript(
      id,
      cues: film,
      identity: const SourceIdentity(
        kind: 'opensubtitles-exact',
        locator: '1',
        timingTrust: TimingTrust.exact,
      ),
    );
  }
}

bool _between(Duration now, int fromMinute, int toMinute) =>
    now >= Duration(minutes: fromMinute) && now < Duration(minutes: toMinute);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  /// A line every 4.8 seconds, with two scenes in which nobody speaks. Two
  /// hours are 1,500 lines without them.
  List<NormalizedCue> filmOf(Duration length) =>
      dialogueCues(length.inMilliseconds ~/ 4800,
              spacing: const Duration(milliseconds: 4800))
          .where((line) =>
              !_between(line.start, 20, 23) && !_between(line.start, 61, 65))
          .toList();

  const hour = Duration(hours: 1);
  const twoHours = Duration(hours: 2);

  /// Watches a film of [length] whose only subtitles are the ones inside the
  /// video. [speed] is how fast the video can be read beside the player.
  Future<FilmReview> watch({
    Duration length = hour,
    Duration? evening,
    double Function(Duration now)? speed,
    Duration firstLine = const Duration(seconds: 3),
    Duration perLine = const Duration(milliseconds: 150),
    bool Function(ScriptedCall call, Duration now)? instead,
    bool hasOwnKey = false,
    bool isOnline = false,
    Duration from = Duration.zero,
    void Function(FakePlaybackClock clock, Duration now)? each,
  }) async {
    final film = filmOf(length);
    final time = ManualTimeSource();
    final clock = FakePlaybackClock(time: time, position: from, playing: true);
    final orvix = streamingTranslator(time,
        firstLine: firstLine, perLine: perLine, instead: instead);
    SubtitleTranslationProvider? through;
    if (hasOwnKey) {
      through = KeyFallbackProvider(
        primary: guarded(time, orvix),
        fallback: guarded(
            time, streamingTranslator(time, kind: ProviderKind.geminiDirect)),
        session: ManagedSession(clock: () => time.now),
      );
    }
    return watchFilm(
      time: time,
      clock: clock,
      film: film,
      translator: orvix,
      through: through,
      config: ProviderRegistry.orvixManaged,
      length: evening ?? length,
      each: each == null ? null : (now) => each(clock, now),
      statusOnScreen: (controller, _) => controller.notice,
      sources: (playhead) => <TranscriptSource>[
        if (isOnline)
          _OnlineSubtitle(film)
        else
          EmbeddedProgressiveSource(
            backends: [FilmReader(time, film, speed: speed ?? (_) => 4)],
            playhead: playhead,
            monotonicNow: () => time.now,
            delay: (delay, cancel) => simulatedWait(time, delay, cancel),
            isIos: () => false,
          ),
      ],
    );
  }

  /// Seconds of film, in order.
  List<int> sorted(Set<int> lines) => lines.toList()..sort();

  /// Never without a subtitle, in Sinhala from [ready] seconds on, and one
  /// word about it, at the start.
  void expectSmooth(FilmReview review, {int ready = 15}) {
    expect(review.spoken.length, greaterThan(600));
    expect(sorted(review.blank), isEmpty);
    expect(sorted(review.notSinhala).where((s) => s > ready), isEmpty);
    expect([for (final (_, text) in review.chips) text], [_preparing]);
  }

  /// Every line was paid for once: the daily limit of Orvix Managed is
  /// counted in lines.
  void expectNoWaste(FilmReview review) {
    expect(review.items, lessThanOrEqualTo(review.spoken.length * 1.01));
    // Forty lines per request at best; 355 requests used to be needed.
    expect(review.requests, lessThan(review.spoken.length / 8));
  }

  group('with the subtitles inside the video', () {
    test('two hours on a fast connection', () async {
      final review = await watch(length: twoHours);
      expectSmooth(review);
      expectNoWaste(review);
    });

    test('two hours on a connection that is barely fast enough', () async {
      final review = await watch(length: twoHours, speed: (_) => 1.4);
      // It takes a while until the first lines are far enough ahead.
      expectSmooth(review, ready: 45);
      expectNoWaste(review);
    });

    test('a connection that is too slow for five of every 15 minutes',
        () async {
      final review = await watch(
        length: twoHours,
        speed: (now) => now.inSeconds % 900 >= 600 ? 0.7 : 3,
      );
      expectSmooth(review);
      expectNoWaste(review);
    });

    test('no data for 45 seconds in the middle of a scene', () async {
      final review = await watch(
        speed: (now) => now.inSeconds >= 600 && now.inSeconds < 645 ? 0 : 3,
      );
      expectSmooth(review);
      expectNoWaste(review);
    });

    test('three minutes without internet', () async {
      final review = await watch(
        speed: (now) => _between(now, 12, 15) ? 0 : 3,
        instead: (call, now) {
          if (!_between(now, 12, 15)) return false;
          call.fail(ErrorClass.offline);
          return true;
        },
      );
      expectSmooth(review);
    });

    test('a film that is resumed at 30:00', () async {
      final review = await watch(
        from: const Duration(minutes: 30),
        evening: const Duration(minutes: 30),
      );
      expect(review.spoken.reduce((a, b) => a < b ? a : b), 1800);
      expect(sorted(review.blank), isEmpty);
      expect(sorted(review.notSinhala).where((s) => s > 1815), isEmpty);
      expect(review.chips, hasLength(1));
      expect(review.items, lessThan(400), reason: 'only what is watched');
    });

    test('a viewer who jumps around', () async {
      final jumps = <int, int>{5: 40, 10: 12, 15: 50, 18: 41, 25: 2};
      final landed = <int>[0];
      final review = await watch(
        evening: const Duration(minutes: 30),
        each: (clock, now) {
          final to = jumps[now.inMinutes];
          if (to == null) return;
          jumps.remove(now.inMinutes);
          landed.add(to * 60);
          clock.seek(Duration(minutes: to));
        },
      );
      expect(jumps, isEmpty);
      expect(sorted(review.blank), isEmpty);
      // English for a few lines after each jump, and nowhere else.
      final unexpected = review.notSinhala.where(
          (line) => !landed.any((at) => line >= at - 5 && line <= at + 20));
      expect(sorted(unexpected.toSet()), isEmpty);
      expect(review.chips, hasLength(1));
    });
  });

  group('while Orvix Managed', () {
    test('needs eight seconds for the first line', () async {
      final review = await watch(
        firstLine: const Duration(seconds: 8),
        perLine: const Duration(milliseconds: 250),
      );
      expectSmooth(review, ready: 25);
      expectNoWaste(review);
    });

    test('is limited for a minute every ten minutes', () async {
      final review = await watch(
        instead: (call, now) {
          if (now.inSeconds % 600 > 60 || now.inSeconds < 300) return false;
          call.fail(ErrorClass.rateLimited,
              retryAfter: const Duration(seconds: 20));
          return true;
        },
      );
      expectSmooth(review);
    });

    test('leaves every twelfth request without an answer', () async {
      var count = 0;
      final review = await watch(instead: (_, __) => ++count % 12 == 0);
      expectSmooth(review);
    });

    test('is down from minute 5 to 25: English, and one word about it',
        () async {
      final review = await watch(
        isOnline: true,
        instead: (call, now) {
          if (!_between(now, 5, 25)) return false;
          call.fail(ErrorClass.transient);
          return true;
        },
      );
      expect(sorted(review.blank), isEmpty);
      // The next ten minutes were in hand when it began.
      final late = sorted(review.notSinhala).where((s) => s > 15);
      expect(late.first, greaterThan(14 * 60));
      expect(late.last, lessThan(26 * 60));
      expect([for (final (_, text) in review.chips) text],
          [_preparing, 'සිංහල • retrying']);
    });

    test('is down from minute 5 to 25, with an own key: nothing to notice',
        () async {
      final review = await watch(
        hasOwnKey: true,
        instead: (call, now) {
          if (!_between(now, 5, 25)) return false;
          call.fail(ErrorClass.transient);
          return true;
        },
      );
      expectSmooth(review);
    });

    /// Fails like the server once [lines] were translated.
    bool Function(ScriptedCall, Duration) limitedTo(int lines) {
      var used = 0;
      return (call, _) {
        if (used + call.ids.length > lines) {
          call.fail(ErrorClass.dailyQuota);
          return true;
        }
        used += call.ids.length;
        return false;
      };
    }

    test('has no lines left after 300: English, and one word about it',
        () async {
      final review = await watch(instead: limitedTo(300));
      expect(sorted(review.blank), isEmpty);
      expect(review.spoken.length - review.notSinhala.length,
          inInclusiveRange(260, 300));
      expect(review.chips, hasLength(2));
      expect(review.chips.last.$2, contains('daily limit reached'));
    });

    test('has no lines left after 300, with an own key: nothing to notice',
        () async {
      expectSmooth(await watch(hasOwnKey: true, instead: limitedTo(300)));
    });
  });

  test('with an online subtitle: the whole film', () async {
    final review = await watch(length: twoHours, isOnline: true);
    expectSmooth(review);
    expectNoWaste(review);
  });
}
