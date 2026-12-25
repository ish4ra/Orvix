import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/core/coverage_set.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/core/subtitle_timeline.dart';

Duration _ms(int value) => Duration(milliseconds: value);

NormalizedCue _cue(int start, int end, String text) => NormalizedCue(
      start: _ms(start),
      end: _ms(end),
      lines: <CueLine>[CueLine(text)],
    );

List<String> _textsAt(SubtitleTimeline timeline, int ms, {int offset = 0}) =>
    timeline
        .linesAt(_ms(ms), offset: _ms(offset))
        .map((line) => line.text)
        .toList();

void main() {
  group('lookup', () {
    final timeline = SubtitleTimeline(<NormalizedCue>[
      _cue(5000, 6000, 'C'),
      _cue(1000, 2000, 'A'),
      _cue(3000, 4000, 'B'),
    ]);

    test('cues are sorted by start', () {
      expect(timeline.cues.map((cue) => cue.text), <String>['A', 'B', 'C']);
      expect(timeline.endTime, _ms(6000));
    });

    test('start is inclusive, end is exclusive', () {
      expect(_textsAt(timeline, 999), isEmpty);
      expect(_textsAt(timeline, 1000), <String>['A']);
      expect(_textsAt(timeline, 1999), <String>['A']);
      expect(_textsAt(timeline, 2000), isEmpty);
      expect(_textsAt(timeline, 2500), isEmpty);
      expect(_textsAt(timeline, 5999), <String>['C']);
      expect(_textsAt(timeline, 6000), isEmpty);
      expect(_textsAt(timeline, 1 << 40), isEmpty);
    });

    test('positive offset shows cues later, negative earlier', () {
      expect(_textsAt(timeline, 1000, offset: 500), isEmpty);
      expect(_textsAt(timeline, 1500, offset: 500), <String>['A']);
      expect(_textsAt(timeline, 500, offset: -500), <String>['A']);
      expect(_textsAt(timeline, 100, offset: 200), isEmpty,
          reason: 'negative effective time');
    });

    test('empty timeline', () {
      expect(SubtitleTimeline.empty.isEmpty, isTrue);
      expect(SubtitleTimeline.empty.linesAt(_ms(0)), isEmpty);
      expect(SubtitleTimeline.empty.endTime, Duration.zero);
      expect(SubtitleTimeline.empty.nextAfter(Duration.zero), isNull);
      expect(SubtitleTimeline.empty.between(_ms(0), _ms(10)), isEmpty);
    });

    test('the cue list cannot be modified', () {
      expect(() => timeline.cues.add(_cue(0, 1, 'x')), throwsUnsupportedError);
    });
  });

  group('while the title is still being read', () {
    test('says how far the lines are known', () {
      final read = CoverageSet()
        ..add(_ms(0), _ms(60000))
        ..add(_ms(300000), _ms(400000));
      final timeline =
          SubtitleTimeline(<NormalizedCue>[_cue(1000, 2000, 'A')], read: read);
      expect(timeline.isComplete, isFalse);
      expect(timeline.knownUntil(_ms(0)), _ms(60000));
      expect(timeline.knownUntil(_ms(59999)), _ms(60000));
      expect(timeline.knownUntil(_ms(60000)), _ms(60000),
          reason: 'nothing is known from here on');
      expect(timeline.knownUntil(_ms(350000)), _ms(400000));
      // It does not change under the reader's hands.
      read.add(_ms(60000), _ms(300000));
      expect(timeline.knownUntil(_ms(0)), _ms(60000));
    });

    test('a whole transcript has no end that matters', () {
      final timeline = SubtitleTimeline(<NormalizedCue>[_cue(1000, 2000, 'A')]);
      expect(timeline.isComplete, isTrue);
      expect(timeline.knownUntil(_ms(9999999)), isNull);
    });
  });

  group('CoverageSet', () {
    test('joins what touches or overlaps', () {
      final read = CoverageSet();
      expect(read.isEmpty, isTrue);
      expect(read.add(_ms(10), _ms(20)), isTrue);
      expect(read.add(_ms(30), _ms(40)), isTrue);
      expect(read.ranges, [(_ms(10), _ms(20)), (_ms(30), _ms(40))]);
      expect(read.add(_ms(20), _ms(25)), isTrue);
      expect(read.ranges, [(_ms(10), _ms(25)), (_ms(30), _ms(40))]);
      expect(read.add(_ms(0), _ms(35)), isTrue);
      expect(read.ranges.single, (_ms(0), _ms(40)));
    });

    test('says whether anything is new', () {
      final read = CoverageSet()..add(_ms(10), _ms(20));
      expect(read.add(_ms(12), _ms(20)), isFalse);
      expect(read.add(_ms(15), _ms(15)), isFalse);
      expect(read.add(_ms(19), _ms(21)), isTrue);
    });

    test('finds the next part', () {
      final read = CoverageSet()
        ..add(_ms(10), _ms(20))
        ..add(_ms(30), _ms(40));
      expect(read.covers(_ms(10)), isTrue);
      expect(read.covers(_ms(20)), isFalse);
      expect(read.coveredUntil(_ms(15)), _ms(20));
      expect(read.coveredUntil(_ms(25)), _ms(25));
      expect(read.nextCoveredAfter(_ms(20)), _ms(30));
      expect(read.nextCoveredAfter(_ms(30)), isNull);
    });
  });

  group('overlaps', () {
    test('overlapping cues stack in start order', () {
      final timeline = SubtitleTimeline(<NormalizedCue>[
        _cue(1000, 5000, 'long'),
        _cue(2000, 3000, 'short'),
        _cue(2500, 4000, 'third'),
      ]);
      expect(_textsAt(timeline, 2700), <String>['long', 'short', 'third']);
      expect(_textsAt(timeline, 3500), <String>['long', 'third']);
      expect(_textsAt(timeline, 4500), <String>['long']);
    });

    test('a very long early cue is found far past later cues', () {
      // The legacy lookup only looked back 8 cues; this one is 50 back.
      final cues = <NormalizedCue>[_cue(0, 100000, 'sign')];
      for (var i = 1; i <= 50; i++) {
        cues.add(_cue(i * 1000, i * 1000 + 500, 'line $i'));
      }
      final timeline = SubtitleTimeline(cues);
      expect(_textsAt(timeline, 50200), <String>['sign', 'line 50']);
      expect(_textsAt(timeline, 50700), <String>['sign']);
    });

    test('cues with the same start keep their given order', () {
      final timeline = SubtitleTimeline(<NormalizedCue>[
        for (var i = 0; i < 20; i++) _cue(1000, 2000 + i, 'n$i'),
      ]);
      expect(_textsAt(timeline, 1500),
          <String>[for (var i = 0; i < 20; i++) 'n$i']);
      expect(_textsAt(timeline, 2010), <String>[
        for (var i = 11; i < 20; i++) 'n$i',
      ]);
    });

    test('multi-line cues contribute all their lines', () {
      final timeline = SubtitleTimeline(<NormalizedCue>[
        NormalizedCue(start: _ms(0), end: _ms(1000), lines: const <CueLine>[
          CueLine('Who?', speakerDash: true),
          CueLine('Me.', speakerDash: true),
        ]),
        _cue(500, 1000, 'sign'),
      ]);
      expect(timeline.linesAt(_ms(600)).map((line) => line.display),
          <String>['- Who?', '- Me.', 'sign']);
    });
  });

  group('binary search edges', () {
    test('lastStartingAtOrBefore', () {
      final timeline = SubtitleTimeline(<NormalizedCue>[
        _cue(1000, 2000, 'a'),
        _cue(1000, 1500, 'b'),
        _cue(3000, 4000, 'c'),
      ]);
      expect(timeline.lastStartingAtOrBefore(_ms(999)), -1);
      expect(timeline.lastStartingAtOrBefore(_ms(1000)), 1);
      expect(timeline.lastStartingAtOrBefore(_ms(2999)), 1);
      expect(timeline.lastStartingAtOrBefore(_ms(3000)), 2);
      expect(timeline.lastStartingAtOrBefore(_ms(999999)), 2);
    });

    test('single cue', () {
      final timeline = SubtitleTimeline(<NormalizedCue>[_cue(0, 10, 'x')]);
      expect(_textsAt(timeline, 0), <String>['x']);
      expect(_textsAt(timeline, 10), isEmpty);
    });

    test('nextAfter', () {
      final timeline = SubtitleTimeline(<NormalizedCue>[
        _cue(1000, 2000, 'a'),
        _cue(3000, 4000, 'b'),
      ]);
      expect(timeline.nextAfter(Duration.zero)?.text, 'a');
      expect(timeline.nextAfter(_ms(1000))?.text, 'b');
      expect(timeline.nextAfter(_ms(3000)), isNull);
    });

    test('between returns every cue overlapping the window', () {
      final timeline = SubtitleTimeline(<NormalizedCue>[
        _cue(0, 10000, 'long'),
        _cue(1000, 2000, 'a'),
        _cue(3000, 4000, 'b'),
        _cue(5000, 6000, 'c'),
      ]);
      List<String> texts(int from, int to) =>
          timeline.between(_ms(from), _ms(to)).map((cue) => cue.text).toList();
      expect(texts(2000, 3000), <String>['long'],
          reason: 'a ends at 2000 and b starts at 3000: both outside');
      expect(texts(1500, 3500), <String>['long', 'a', 'b']);
      expect(texts(10000, 20000), isEmpty);
      expect(texts(3000, 3000), isEmpty);
    });

    test('matches a brute-force scan on random overlapping cues', () {
      final random = Random(20261211);
      final cues = <NormalizedCue>[
        for (var i = 0; i < 400; i++)
          () {
            final start = random.nextInt(60000);
            final length = 1 + random.nextInt(random.nextBool() ? 800 : 20000);
            return _cue(start, start + length, 'c$i');
          }(),
      ];
      final timeline = SubtitleTimeline(cues);
      for (var probe = 0; probe < 2000; probe++) {
        final at = _ms(random.nextInt(85000));
        final expected = timeline.cues
            .where((cue) => cue.start <= at && at < cue.end)
            .map((cue) => cue.text)
            .toList();
        expect(timeline.cuesAt(at).map((cue) => cue.text).toList(), expected,
            reason: 'at ${at.inMilliseconds} ms');
      }
    });
  });
}
