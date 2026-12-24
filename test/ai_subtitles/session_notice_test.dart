// What a viewer is told about AI Sinhala while a film plays. On a television
// "සිංහල • ready" came up again and again, every few minutes, all evening.
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/schedule/session_notice.dart';
import 'package:orvix/ai_subtitles/schedule/session_state.dart';
import 'package:orvix/ai_subtitles/translate/provider.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';

void main() {
  const beat = Duration(milliseconds: 500);
  late SessionNotice notice;

  /// The notices that came up, in order.
  late List<String> said;

  setUp(() {
    notice = SessionNotice();
    said = <String>[];
  });

  /// The film plays on for [seconds] in one state.
  void play(int seconds, AiSubtitleSessionSnapshot state) {
    for (var i = 0; i < seconds * 2; i++) {
      final before = notice.text;
      final changed = notice.update(state, beat);
      expect(changed, notice.text != before);
      final now = notice.text;
      if (changed && now != null) said.add(now);
    }
  }

  AiSubtitleSessionSnapshot state(
    AiSubtitleSessionPhase phase, {
    int translated = 100,
    int ahead = 60,
    ErrorClass? reason,
    bool lacks = false,
    ProviderKind? provider,
  }) =>
      AiSubtitleSessionSnapshot(
        phase: phase,
        translatedCueCount: translated,
        totalCueCount: 1500,
        readyAhead: Duration(seconds: ahead),
        degradedReason: reason,
        lacksSinhala: lacks,
        activeProviderKind: provider,
      );

  final acquiring =
      state(AiSubtitleSessionPhase.acquiring, translated: 0, lacks: true);
  final ready = state(AiSubtitleSessionPhase.ready);

  AiSubtitleSessionSnapshot trouble(ErrorClass? reason, {bool lacks = true}) =>
      state(AiSubtitleSessionPhase.degraded, reason: reason, lacks: lacks);

  test('an evening without trouble: one word at the start', () {
    play(4, acquiring);
    expect(notice.text, 'සිංහල • preparing');
    play(2, state(AiSubtitleSessionPhase.catchingUp, translated: 0));
    // The first line is there: the film is not covered a moment longer.
    play(1, state(AiSubtitleSessionPhase.catchingUp, translated: 1, ahead: 3));
    expect(notice.text, isNull);
    // How far ahead it is goes up and down around 10 seconds all evening.
    for (var i = 0; i < 200; i++) {
      play(3, ready);
      play(3, state(AiSubtitleSessionPhase.catchingUp, ahead: i % 10));
    }
    expect(said, <String>['සිංහල • preparing']);
  });

  test('a long wait at the start does not stay on screen', () {
    play(8, acquiring);
    expect(notice.text, isNotNull);
    play(120, acquiring);
    expect(notice.text, isNull);
    expect(said, hasLength(1));
  });

  test('time on the loading screen does not count', () {
    for (var i = 0; i < 100; i++) {
      notice.update(acquiring, Duration.zero);
    }
    expect(notice.text, 'සිංහල • preparing');
  });

  for (final (name, reason, text) in <(String, ErrorClass?, String)>[
    ('a used up daily limit', ErrorClass.dailyQuota, 'daily limit'),
    ('a missing sign-in', ErrorClass.auth, 'sign in to Orvix'),
    ('a server that is not set up', ErrorClass.config, 'your own AI key'),
    ('an unexpected error', null, 'unexpected error'),
  ]) {
    test('$name is said once, when the lines run out', () {
      play(10, ready);
      final failed = state(AiSubtitleSessionPhase.degraded,
          reason: reason, provider: ProviderKind.orvixManaged);
      // Everything on screen is still in Sinhala.
      play(600, failed);
      expect(said, isEmpty);
      final missing = failed.copyWith(lacksSinhala: true);
      play(2, missing);
      expect(notice.text, contains(text));
      play(3600, missing);
      expect(notice.text, isNull);
      // A few lines that were translated before, then none again.
      play(20, failed);
      play(20, missing);
      expect(said, hasLength(1));
    });
  }

  test('trouble that passes within half a minute is not worth a word', () {
    play(10, ready);
    for (var i = 0; i < 50; i++) {
      play(29, trouble(ErrorClass.transient));
      play(5, ready);
      play(29, trouble(ErrorClass.rateLimited));
      play(5, ready);
      play(29, trouble(ErrorClass.offline));
      play(5, ready);
    }
    expect(said, isEmpty);
    play(31, trouble(ErrorClass.offline));
    expect(notice.text, contains('offline'));
    // It ends with the trouble.
    play(1, ready);
    expect(notice.text, isNull);
    play(60, trouble(ErrorClass.offline));
    expect(said, hasLength(1), reason: 'said once');
  });

  test('no English lines anywhere: said once', () {
    play(5, acquiring);
    play(3600, acquiring.copyWith(acquisitionExhausted: true));
    expect(said, <String>[
      'සිංහල • preparing',
      'සිංහල • no English subtitles found',
    ]);
    expect(notice.text, isNull);
  });

  test('the menu can still say everything', () {
    expect(aiSubtitleHudText(ready), 'සිංහල • ready');
    expect(
        aiSubtitleHudText(state(AiSubtitleSessionPhase.catchingUp, ahead: 15)),
        'සිංහල • 50% ready ahead');
  });
}
