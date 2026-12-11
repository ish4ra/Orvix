// Sinhala conjuncts need U+200D (zero-width joiner) and sometimes U+200C
// (zero-width non-joiner). Subtitle cleanup used to strip both, which broke
// rakaransaya, yansaya, repaya and touching letters on screen. These tests
// lock in that the joiners survive while real invisible junk is still removed.
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/services/external_subtitle_track.dart';
import 'package:orvix/services/subtitle_text_cleanup.dart';

void main() {
  // Written with escapes so the joiners are visible in review.
  const rakaransaya = '\u0D9A\u0DCA\u200D\u0DBB'; // ක්‍ර
  const shri = '\u0DC1\u0DCA\u200D\u0DBB\u0DD3'; // ශ්‍රී
  const yansayaKa = '\u0D9A\u0DCA\u200D\u0DBA'; // ක්‍ය
  const yansayaTa = '\u0DAD\u0DCA\u200D\u0DBA'; // ත්‍ය
  const repaya = '\u0DBB\u0DCA\u200D\u0DBA'; // ර්‍ය
  const touching = '\u0D9A\u200D\u0DCA\u0DC0'; // ක‍්ව (touching letters)
  const nonJoined = '\u0D9A\u0DCA\u200C\u0DBB'; // explicit non-joiner

  const conjuncts = <String>[
    rakaransaya,
    shri,
    yansayaKa,
    yansayaTa,
    repaya,
    touching,
    nonJoined,
  ];

  group('SubtitleTextCleanup.clean keeps Sinhala joiners', () {
    for (final word in conjuncts) {
      test('keeps ${word.runes.map((r) => r.toRadixString(16)).join(' ')}', () {
        expect(SubtitleTextCleanup.clean(word), word);
      });
    }

    test('keeps joiners inside a full sentence', () {
      const sentence =
          '$shri \u0DBD\u0D82\u0D9A\u0DCF\u0DC0 $rakaransaya $yansayaTa';
      expect(SubtitleTextCleanup.clean(sentence), sentence);
    });

    test('keeps joiners produced by numeric entities', () {
      expect(
          SubtitleTextCleanup.clean('\u0DC1\u0DCA&#x200D;\u0DBB\u0DD3'), shri);
      expect(SubtitleTextCleanup.clean('\u0D9A\u0DCA&#8204;\u0DBB'), nonJoined);
    });
  });

  group('SubtitleTextCleanup.clean still strips invisible junk', () {
    test('zero-width space, word joiner and BOM are removed', () {
      expect(SubtitleTextCleanup.clean('a\u200Bb\u2060c\uFEFFd'), 'abcd');
      expect(SubtitleTextCleanup.clean('\uFEFF$shri\u200B'), shri);
    });

    test('C0 and C1 controls are removed, line breaks kept', () {
      expect(
          SubtitleTextCleanup.clean('a\u0001b\u007Fc\u0085d\u009Fe'), 'abcde');
      expect(SubtitleTextCleanup.clean('$shri\n$repaya'), '$shri\n$repaya');
    });

    test('entities that decode to junk are removed', () {
      expect(SubtitleTextCleanup.clean('a&#x200B;b&#65279;c'), 'abc');
    });

    test('a cue of only a zero-width space is empty', () {
      expect(SubtitleTextCleanup.clean('\u200B\uFEFF'), isEmpty);
    });

    test('a cue of only joiners is kept as authored', () {
      // Joiners are never stripped, even alone; nothing visible is lost.
      expect(SubtitleTextCleanup.clean('\u200D'), '\u200D');
    });
  });

  group('ExternalSubtitleTrack keeps Sinhala conjuncts', () {
    test('SRT cues keep ZWJ and ZWNJ; ZWSP and BOM are stripped', () {
      final track = ExternalSubtitleTrack.parse(
        '\uFEFF1\r\n00:00:01,000 --> 00:00:03,000\r\n'
        '$shri\u200B $rakaransaya\r\n\r\n'
        '2\r\n00:00:04,000 --> 00:00:06,000\r\n'
        '<i>$yansayaKa $yansayaTa</i>\r\n$repaya $touching $nonJoined\r\n',
        label: 'si',
      );
      expect(track.cues, hasLength(2));
      expect(track.linesAt(const Duration(seconds: 2)), ['$shri $rakaransaya']);
      expect(track.linesAt(const Duration(seconds: 5)),
          ['$yansayaKa $yansayaTa\n$repaya $touching $nonJoined']);
      for (final cue in track.cues) {
        expect(cue.source.contains('\u200B'), isFalse);
        expect(cue.source.contains('\uFEFF'), isFalse);
      }
    });

    test('ASS dialogue keeps Sinhala conjuncts', () {
      final track = ExternalSubtitleTrack.parse(
        '[Events]\n'
        'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, '
        'Effect, Text\n'
        'Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,'
        '{\\i1}$shri{\\i0}\\N$rakaransaya\u2060\n',
        label: 'si',
      );
      expect(
          track.linesAt(const Duration(seconds: 2)), ['$shri\n$rakaransaya']);
    });
  });
}
