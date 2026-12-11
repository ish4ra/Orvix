import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/parse/text_decoder.dart';

List<int> _fixture(String name) =>
    File('test/fixtures/subtitles/$name').readAsBytesSync();

void main() {
  group('byte order marks', () {
    test('UTF-8 BOM is detected and removed', () {
      final decoded =
          SubtitleTextDecoder.decode(_fixture('utf8_bom_features.srt'));
      expect(decoded.encoding, SubtitleEncoding.utf8Bom);
      expect(decoded.text.startsWith('1\r\n00:00:01,000'), isTrue);
      expect(decoded.text.contains('\uFEFF'), isFalse);
    });

    test('UTF-16LE and UTF-16BE decode to the same text', () {
      final le = SubtitleTextDecoder.decode(_fixture('utf16le_bom.srt'));
      final be = SubtitleTextDecoder.decode(_fixture('utf16be_bom.srt'));
      expect(le.encoding, SubtitleEncoding.utf16le);
      expect(be.encoding, SubtitleEncoding.utf16be);
      expect(le.text, be.text);
      expect(le.text, contains('Hello ♪ world'));
      expect(le.text,
          contains('\u0D86\u0DBA\u0DD4\u0DB6\u0DDD\u0DC0\u0DB1\u0DCA'));
      expect(le.text.startsWith('1\r\n'), isTrue);
    });

    test('UTF-16 surrogate pairs and an odd trailing byte', () {
      final bytes = <int>[0xFF, 0xFE];
      for (final unit in 'a😀'.codeUnits) {
        bytes.addAll(<int>[unit & 0xFF, unit >> 8]);
      }
      bytes.add(0x41); // stray half code unit
      expect(SubtitleTextDecoder.decode(bytes).text, 'a😀');
    });
  });

  group('UTF-8 and the Windows-1252 fallback', () {
    test('plain UTF-8 without a BOM', () {
      final decoded =
          SubtitleTextDecoder.decode(_fixture('sinhala_conjuncts.srt'));
      expect(decoded.encoding, SubtitleEncoding.utf8);
      expect(decoded.text, contains('\u0DC1\u0DCA\u200D\u0DBB\u0DD3'));
    });

    test('Windows-1252 files fall back and decode typographic characters', () {
      final decoded = SubtitleTextDecoder.decode(_fixture('cp1252.srt'));
      expect(decoded.encoding, SubtitleEncoding.windows1252);
      expect(decoded.text, contains('It’s – “fine”…'));
      expect(decoded.text, contains('José and Zoë met at the café — naïve!'));
      expect(decoded.text, contains('Price: €5 • François'));
      expect(decoded.text.contains('�'), isFalse);
    });

    test('a few malformed bytes in a long UTF-8 file stay UTF-8', () {
      // One bad byte in ~1000 characters is 0.1 %, under the 0.5 % limit.
      final bytes = <int>[
        ...utf8.encode('\u0DC1\u0DCA\u200D\u0DBB\u0DD3 ' * 200),
        0xFF,
      ];
      final decoded = SubtitleTextDecoder.decode(bytes);
      expect(decoded.encoding, SubtitleEncoding.utf8);
      expect(decoded.text, startsWith('\u0DC1\u0DCA\u200D\u0DBB\u0DD3'));
    });

    test('just above the threshold switches to Windows-1252', () {
      // 1 malformed byte in 150 characters is 0.67 %.
      final bytes = <int>[...List<int>.filled(149, 0x61), 0x92];
      final decoded = SubtitleTextDecoder.decode(bytes);
      expect(decoded.encoding, SubtitleEncoding.windows1252);
      expect(decoded.text, '${'a' * 149}’');
    });

    test('U+FFFD written in the file is not counted as malformed', () {
      final bytes = utf8.encode('�� ok');
      final decoded = SubtitleTextDecoder.decode(bytes);
      expect(decoded.encoding, SubtitleEncoding.utf8);
      expect(decoded.text, '�� ok');
    });

    test('empty input', () {
      final decoded = SubtitleTextDecoder.decode(const <int>[]);
      expect(decoded.text, isEmpty);
      expect(decoded.encoding, SubtitleEncoding.utf8);
    });
  });

  group('decodeWindows1252', () {
    test('maps the whole 0x80–0x9F block', () {
      final text = SubtitleTextDecoder.decodeWindows1252(
          List<int>.generate(32, (i) => 0x80 + i));
      expect(text.runes.toList(), <int>[
        0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
        0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
        0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
        0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
      ]);
    });

    test('ASCII and Latin-1 bytes map to themselves', () {
      expect(SubtitleTextDecoder.decodeWindows1252(<int>[0x41, 0xE9, 0xFF]),
          'Aéÿ');
    });
  });
}
