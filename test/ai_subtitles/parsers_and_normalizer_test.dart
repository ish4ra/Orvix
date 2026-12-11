import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/parse/ass_parser.dart';
import 'package:orvix/ai_subtitles/parse/cue_normalizer.dart';
import 'package:orvix/ai_subtitles/parse/raw_cue.dart';
import 'package:orvix/ai_subtitles/parse/srt_parser.dart';
import 'package:orvix/ai_subtitles/parse/vtt_parser.dart';

List<int> _fixture(String name) =>
    File('test/fixtures/subtitles/$name').readAsBytesSync();

List<NormalizedCue> _cues(String name) =>
    CueNormalizer.fromBytes(_fixture(name));

/// `start-end text [flags]`, in milliseconds.
List<String> _describe(List<NormalizedCue> cues) => <String>[
      for (final cue in cues)
        '${cue.start.inMilliseconds}-${cue.end.inMilliseconds} ${cue.text}'
            '${cue.flags == CueFlags.none ? '' : ' ${cue.flags}'}',
    ];

Duration _ms(int value) => Duration(milliseconds: value);

void main() {
  group('every golden fixture', () {
    const expectedCounts = <String, int>{
      'utf8_bom_features.srt': 9,
      'cp1252.srt': 3,
      'utf16le_bom.srt': 2,
      'utf16be_bom.srt': 2,
      'webvtt_blocks.vtt': 4,
      'anime_custom_format.ass': 7,
      'sinhala_conjuncts.srt': 4,
    };

    test('is covered by this test', () {
      final onDisk = Directory('test/fixtures/subtitles')
          .listSync()
          .whereType<File>()
          .map((file) => file.uri.pathSegments.last)
          .where((name) => !name.startsWith('.') && !name.endsWith('.md'))
          .toSet();
      expect(onDisk, expectedCounts.keys.toSet());
    });

    for (final entry in expectedCounts.entries) {
      test('${entry.key}: sorted, clean, non-empty cues', () {
        final cues = _cues(entry.key);
        expect(cues, hasLength(entry.value));
        for (var i = 0; i < cues.length; i++) {
          final cue = cues[i];
          expect(cue.end > cue.start, isTrue);
          if (i > 0) expect(cue.start >= cues[i - 1].start, isTrue);
          expect(cue.lines, isNotEmpty);
          for (final line in cue.lines) {
            expect(line.text.trim(), line.text);
            expect(line.text, isNotEmpty);
            expect(invisibleSubtitleCharacters.hasMatch(line.text), isFalse);
            expect(RegExp(r'<[a-zA-Z/]|\{\\').hasMatch(line.text), isFalse,
                reason: 'markup left in "${line.text}"');
            expect(line.text.contains('�'), isFalse);
          }
        }
      });
    }
  });

  group('SRT (utf8_bom_features.srt)', () {
    final cues = _cues('utf8_bom_features.srt');

    test('full normalized output', () {
      expect(_describe(cues), <String>[
        '1000-3500 Hello there.\nHow are you?',
        '4000-6000 I was dreaming. CueFlags(italicAll)',
        "6500-8000 - Who's there?\n- It's me.",
        '8500-9500 [DOOR SLAMS] CueFlags(sdhOnly)',
        '10000-12000 ♪ La la la ♪ CueFlags(lyrics)',
        '12000-15000 This cue overlaps the next.',
        '13000-14000 Overlap with partial tags.',
        '16000-17000 Exact duplicate line.',
        '18000-19250 (whispering) CueFlags(sdhOnly)',
      ]);
    });

    test('multi-line cue keeps its lines', () {
      expect(cues[0].lines, const <CueLine>[
        CueLine('Hello there.'),
        CueLine('How are you?'),
      ]);
    });

    test('speaker dashes become separate lines', () {
      expect(cues[2].lines, const <CueLine>[
        CueLine("Who's there?", speakerDash: true),
        CueLine("It's me.", speakerDash: true),
      ]);
    });

    test('partial inline tags are stripped without italicAll', () {
      expect(cues[6].text, 'Overlap with partial tags.');
      expect(cues[6].flags.italicAll, isFalse);
    });

    test('exact duplicates are removed, overlaps are kept', () {
      expect(cues.where((cue) => cue.text == 'Exact duplicate line.'),
          hasLength(1));
      expect(cues[5].end > cues[6].start, isTrue);
    });

    test('last cue without an index and with dot milliseconds', () {
      expect(cues.last.start, _ms(18000));
      expect(cues.last.end, _ms(19250));
    });
  });

  group('SrtParser tolerance', () {
    test('LF, CR, missing blank lines and missing indexes', () {
      const text = '00:00:01,000 --> 00:00:02,000\n'
          'First\n'
          '2\n'
          '00:00:03.500-->00:00:04.000\r'
          'Second\r\r'
          '\n\n\n'
          '7\n'
          '00:00:05,000 --> 00:00:06,000 X1:10 X2:20\n'
          'Third\n';
      final cues = SrtParser.parse(text);
      expect(cues.map((cue) => cue.text), <String>['First', 'Second', 'Third']);
      expect(cues[1].start, _ms(3500));
    });

    test('a cue whose end is not after its start is skipped', () {
      final cues = SrtParser.parse('1\n00:00:05,000 --> 00:00:05,000\nZero\n\n'
          '2\n00:00:06,000 --> 00:00:04,000\nBackwards\n');
      expect(cues, isEmpty);
    });

    test('a number inside the text is kept when a blank line follows', () {
      final cues = SrtParser.parse(
          '1\n00:00:01,000 --> 00:00:02,000\nThe answer is\n42\n\n'
          '2\n00:00:03,000 --> 00:00:04,000\nNext\n');
      expect(cues.first.text, 'The answer is\n42');
    });

    test('{\\an8} in SRT text marks the cue top', () {
      final cues = CueNormalizer.fromText(
          '1\n00:00:01,000 --> 00:00:02,000\n{\\an8}Up here\n');
      expect(cues.single.text, 'Up here');
      expect(cues.single.flags.top, isTrue);
    });
  });

  group('timestamps', () {
    test('formats and fractions', () {
      expect(parseSubtitleTimestamp('01:02:03,456'),
          const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 456));
      expect(parseSubtitleTimestamp('02:03.4'), _ms(123400));
      expect(parseSubtitleTimestamp('0:00:01.05'), _ms(1050));
      expect(
          parseSubtitleTimestamp('100:00:00.000'), const Duration(hours: 100));
      expect(parseSubtitleTimestamp('00:00:01.23456'), _ms(1234));
    });

    test('rejects non-timestamps', () {
      for (final raw in <String>['', 'abc', '1', '00:00:xx', '-00:00:01']) {
        expect(parseSubtitleTimestamp(raw), isNull, reason: raw);
      }
    });
  });

  group('WebVTT (webvtt_blocks.vtt)', () {
    test('full normalized output', () {
      expect(_describe(_cues('webvtt_blocks.vtt')), <String>[
        '1000-3000 Top positioned line CueFlags(top)',
        '4000-6000 Hello there',
        '6500-8000 Short timestamp form',
        '9000-10000 Bottom positioned line',
      ]);
    });

    test('NOTE, STYLE and REGION blocks never become cues', () {
      final raw =
          VttParser.parse(String.fromCharCodes(_fixture('webvtt_blocks.vtt')));
      expect(raw, hasLength(4));
      for (final cue in raw) {
        expect(cue.text, isNot(contains('color')));
        expect(cue.text, isNot(contains('comment')));
        expect(cue.text, isNot(contains('width:')));
      }
    });

    test('line: settings', () {
      List<bool> topFlags(String settings) =>
          VttParser.parse('WEBVTT\n\n00:01.000 --> 00:02.000 $settings\nText\n')
              .map((cue) => cue.hints.top)
              .toList();
      expect(topFlags('line:0'), <bool>[true]);
      expect(topFlags('line:-1'), <bool>[false]);
      expect(topFlags('line:49.5%'), <bool>[true]);
      expect(topFlags('line:50%'), <bool>[false]);
      expect(topFlags('line:10%,start align:center'), <bool>[true]);
      expect(topFlags('align:start'), <bool>[false]);
    });

    test('entities are decoded', () {
      final cues = CueNormalizer.fromText(
          'WEBVTT\n\n00:01.000 --> 00:02.000\nTom &amp; Jerry &lt;3 &#x2014;\n');
      expect(cues.single.text, 'Tom & Jerry <3 —');
    });
  });

  group('ASS (anime_custom_format.ass)', () {
    final cues = _cues('anime_custom_format.ass');

    test('full normalized output', () {
      expect(_describe(cues), <String>[
        '1000-3000 Hello, world!\nSecond line',
        '2000-5000 Tokyo Station CueFlags(top, sign)',
        '4000-6000 Whole line italic CueFlags(italicAll)',
        '6000-8000 Karaoke CueFlags(lyrics)',
        '8500-10000 Top dialogue CueFlags(top)',
        '12000-14000 Partly italic spaced',
        '14000-15000 Colored line',
      ]);
    });

    test('Comment events and \\p1 drawings are dropped', () {
      expect(cues.any((cue) => cue.text.contains('comment')), isFalse);
      expect(cues.any((cue) => cue.text.contains('m 0 0 l')), isFalse);
      expect(cues.any((cue) => cue.start == _ms(10000)), isFalse);
    });

    test('text after \\p0 in the same event is kept', () {
      final raw = AssParser.parse('[Events]\n'
          'Format: Layer, Start, End, Style, Name, MarginL, MarginR, '
          'MarginV, Effect, Text\n'
          'Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,'
          '{\\p1}m 0 0 l 10 10{\\p0}Visible\n');
      expect(raw.single.text, 'Visible');
    });

    test('default column order is used without a Format line', () {
      final raw = AssParser.parse('[Events]\n'
          'Dialogue: 0,0:00:01.00,0:00:02.50,Default,,0,0,0,,Hi, there\n');
      expect(raw.single.start, _ms(1000));
      expect(raw.single.end, _ms(2500));
      expect(raw.single.text, 'Hi, there');
    });

    test('italic and top-aligned styles apply to their events', () {
      final cues = CueNormalizer.fromText('[V4+ Styles]\n'
          'Format: Name, Fontname, Italic, Alignment\n'
          'Style: Narration,Arial,-1,2\n'
          'Style: Upper,Arial,0,8\n'
          '[Events]\n'
          'Format: Start, End, Style, Text\n'
          'Dialogue: 0:00:01.00,0:00:02.00,Narration,Long ago\n'
          'Dialogue: 0:00:03.00,0:00:04.00,Narration,{\\i0}Not italic\n'
          'Dialogue: 0:00:05.00,0:00:06.00,Upper,Heading\n');
      expect(_describe(cues), <String>[
        '1000-2000 Long ago CueFlags(italicAll)',
        '3000-4000 Not italic',
        '5000-6000 Heading CueFlags(top)',
      ]);
    });

    test('SSA v4 legacy alignment and sign-like names', () {
      final cues = CueNormalizer.fromText('[Script Info]\nScriptType: v4.00\n'
          '[V4 Styles]\n'
          'Format: Name, Fontname, Alignment\n'
          'Style: Top,Arial,6\n'
          '[Events]\n'
          'Format: Marked, Start, End, Style, Name, MarginL, MarginR, '
          'MarginV, Effect, Text\n'
          'Dialogue: Marked=0,0:00:01.00,0:00:02.00,Top,,0,0,0,,Up\n'
          'Dialogue: Marked=0,0:00:03.00,0:00:04.00,Default,TS,0,0,0,,Board\n'
          'Dialogue: Marked=0,0:00:05.00,0:00:06.00,Default,,0,0,0,,'
          '{\\a6}Legacy top\n');
      expect(_describe(cues), <String>[
        '1000-2000 Up CueFlags(top)',
        '3000-4000 Board CueFlags(sign)',
        '5000-6000 Legacy top CueFlags(top)',
      ]);
    });
  });

  group('encodings through CueNormalizer.fromBytes', () {
    test('Windows-1252', () {
      expect(_describe(_cues('cp1252.srt')), <String>[
        '1000-3000 It’s – “fine”…',
        '4000-6000 José and Zoë met at the café — naïve!',
        '7000-8000 Price: €5 • François',
      ]);
    });

    test('UTF-16LE and UTF-16BE', () {
      const expected = <String>[
        '1000-2000 Hello ♪ world CueFlags(lyrics)',
        '3000-4000 \u0D86\u0DBA\u0DD4\u0DB6\u0DDD\u0DC0\u0DB1\u0DCA',
      ];
      expect(_describe(_cues('utf16le_bom.srt')), expected);
      expect(_describe(_cues('utf16be_bom.srt')), expected);
    });
  });

  group('Sinhala conjuncts (sinhala_conjuncts.srt)', () {
    final cues = _cues('sinhala_conjuncts.srt');

    test('ZWJ and ZWNJ survive, ZWSP and word joiner are stripped', () {
      expect(cues.map((cue) => cue.text), <String>[
        '\u0DC1\u0DCA\u200D\u0DBB\u0DD3 \u0DBD\u0D82\u0D9A\u0DCF\u0DC0',
        '\u0D9A\u0DCA\u200D\u0DBB\u0DB8\u0DBA '
            '\u0DC0\u0DCF\u0D9A\u0DCA\u200D\u0DBA\u0DBA',
        '\u0DC3\u0DAD\u0DCA\u200D\u0DBA\u0DBA '
            '\u0D9A\u0DDC\u0DB8\u0DCA\u0DB6\u0DD4\u0DC0',
        '\u0D9A\u0DD9 \u0D9A\u0DDA \u0D9A\u0DDC \u0D9A\u0DDD \u0D9A\u0DDE '
            '\u0D9A\u0DCA\u200D\u0DBB\u0DDD \u0DAD\u0DCA\u200C\u0DC0',
      ]);
    });
  });

  group('CueNormalizer rules', () {
    NormalizedCue? one(String text) => CueNormalizer.normalizeCue(
        RawCue(start: Duration.zero, end: _ms(1000), text: text));

    test('dash variants', () {
      expect(one('-Hi\n-Bye')!.lines, const <CueLine>[
        CueLine('Hi', speakerDash: true),
        CueLine('Bye', speakerDash: true)
      ]);
      expect(one('Where?\n– Here.')!.lines, const <CueLine>[
        CueLine('Where?'),
        CueLine('Here.', speakerDash: true)
      ]);
      expect(one('-5 degrees')!.lines, const <CueLine>[CueLine('-5 degrees')]);
      expect(
          one('-- static --')!.lines, const <CueLine>[CueLine('-- static --')]);
      expect(one('—and then')!.lines, const <CueLine>[CueLine('—and then')]);
    });

    test('SDH needs every line bracketed', () {
      expect(one('[gasps]\n(sighs)')!.flags.sdhOnly, isTrue);
      expect(one('- [gasps]\n- (sighs)')!.flags.sdhOnly, isTrue);
      expect(one('[gasps] No!')!.flags.sdhOnly, isFalse);
      expect(one('JOHN: Hello')!.flags.sdhOnly, isFalse);
    });

    test('italicAll needs every visible part italic', () {
      expect(one('<i>Line one</i>\n<i>Line two</i>')!.flags.italicAll, isTrue);
      expect(one('<i>Line one</i>\nLine two')!.flags.italicAll, isFalse);
      expect(one('{\\i1}Narrator{\\i0}')!.flags.italicAll, isTrue);
      expect(one(' <i>Spaced</i> ')!.flags.italicAll, isTrue);
    });

    test('a literal < that is not a tag is kept', () {
      expect(one('a < b and c > d')!.text, 'a < b and c > d');
    });

    test('empty and invisible-only cues are dropped', () {
      expect(one(''), isNull);
      expect(one('<i></i>'), isNull);
      expect(one('\u200B\uFEFF \n \u0007'), isNull);
    });

    test('ties keep file order; overlaps stay in start order', () {
      final cues = CueNormalizer.normalize(<RawCue>[
        RawCue(start: _ms(2000), end: _ms(3000), text: 'C'),
        RawCue(start: _ms(1000), end: _ms(5000), text: 'A'),
        RawCue(start: _ms(1000), end: _ms(2000), text: 'B'),
        RawCue(start: _ms(1000), end: _ms(5000), text: 'A'),
      ]);
      expect(cues.map((cue) => cue.text), <String>['A', 'B', 'C']);
    });

    test('same text at other times is not a duplicate', () {
      final cues = CueNormalizer.normalize(<RawCue>[
        RawCue(start: _ms(1000), end: _ms(2000), text: 'Hey'),
        RawCue(start: _ms(1000), end: _ms(2500), text: 'Hey'),
        RawCue(start: _ms(1000), end: _ms(2000), text: '<i>Hey</i>'),
      ]);
      expect(cues, hasLength(2),
          reason: 'markup differences still count as the same text');
    });
  });

  group('format detection', () {
    test('by content', () {
      expect(CueNormalizer.detectFormat('\uFEFFWEBVTT\n'), SubtitleFormat.vtt);
      expect(CueNormalizer.detectFormat('[Script Info]\n'), SubtitleFormat.ass);
      expect(CueNormalizer.detectFormat('Dialogue: 0,0:00:01.00'),
          SubtitleFormat.ass);
      expect(CueNormalizer.detectFormat('1\n00:00:01,000 --> 00:00:02,000\n'),
          SubtitleFormat.srt);
    });

    test('ASS-looking text without events falls back to SRT', () {
      final cues = CueNormalizer.fromText(
          '[Events]\n\n1\n00:00:01,000 --> 00:00:02,000\nStill read\n');
      expect(cues.single.text, 'Still read');
    });
  });
}
