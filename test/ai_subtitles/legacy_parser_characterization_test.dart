// Characterization of the legacy subtitle parser
// (AiSinhalaSubtitleService.parseSubtitleText) and the ExoPlayer decoding and
// cleanup path (SubtitleTextCleanup, ExternalSubtitleTrack) against the
// golden fixtures in test/fixtures/subtitles/.
//
// These tests record what the code does today, including its gaps, so the
// AI Sinhala V2 parsers (lib/ai_subtitles/) can be compared against a known
// baseline. They are not a statement of desired behavior. If a deliberate
// change to the legacy code alters one of these results, update the
// expectation in the same change and say why.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/services/ai_sinhala_subtitle_service.dart';
import 'package:orvix/services/external_subtitle_track.dart';
import 'package:orvix/services/subtitle_text_cleanup.dart';

List<int> _fixtureBytes(String name) =>
    File('test/fixtures/subtitles/$name').readAsBytesSync();

/// `start-end text` per cue, in milliseconds, for compact comparisons.
List<String> _describe(List<AiSubtitleCue> cues) => <String>[
      for (final cue in cues)
        '${cue.start.inMilliseconds}-${cue.end.inMilliseconds} ${cue.source}',
    ];

/// What AiSinhalaSubtitleService._downloadSubtitle does with downloaded
/// bytes: UTF-8 with malformed sequences replaced, no BOM sniffing and no
/// Windows-1252 or UTF-16 fallback.
String _legacyDownloadDecode(List<int> bytes) =>
    utf8.decode(bytes, allowMalformed: true);

List<AiSubtitleCue> _legacyParse(String name) =>
    AiSinhalaSubtitleService.parseSubtitleText(
      SubtitleTextCleanup.decode(_fixtureBytes(name)),
    );

void main() {
  group('legacy SRT parsing (utf8_bom_features.srt)', () {
    final cues = _legacyParse('utf8_bom_features.srt');

    test('keeps every cue, sorted by start, markup stripped', () {
      expect(_describe(cues), <String>[
        '1000-3500 Hello there.\nHow are you?',
        '4000-6000 I was dreaming.',
        "6500-8000 - Who's there?\n- It's me.",
        '8500-9500 [DOOR SLAMS]',
        '10000-12000 ♪ La la la ♪',
        '12000-15000 This cue overlaps the next.',
        '13000-14000 Overlap with partial tags.',
        '16000-17000 Exact duplicate line.',
        '16000-17000 Exact duplicate line.',
        '18000-19250 (whispering)',
      ]);
    });

    test('gap: exact duplicates are not removed', () {
      final duplicates =
          cues.where((cue) => cue.source == 'Exact duplicate line.');
      expect(duplicates, hasLength(2));
    });

    test('gap: italics, SDH, lyrics and speaker dashes are not classified', () {
      // AiSubtitleCue carries only start, end and text: full-cue italics are
      // lost and speaker dashes stay inside one text block.
      expect(cues[1].source, 'I was dreaming.');
      expect(cues[2].source.split('\n'), ["- Who's there?", "- It's me."]);
    });

    test('overlapping cues both show in ExternalSubtitleTrack', () {
      final track = ExternalSubtitleTrack.parse(
        SubtitleTextCleanup.decode(_fixtureBytes('utf8_bom_features.srt')),
        label: 'en',
      );
      expect(track.linesAt(const Duration(milliseconds: 13500)), <String>[
        'This cue overlaps the next.',
        'Overlap with partial tags.',
      ]);
      // Duplicates are shown twice.
      expect(track.linesAt(const Duration(milliseconds: 16500)), <String>[
        'Exact duplicate line.',
        'Exact duplicate line.',
      ]);
    });
  });

  group('legacy decoding', () {
    test('SubtitleTextCleanup.decode reads Windows-1252 correctly', () {
      expect(_describe(_legacyParse('cp1252.srt')), <String>[
        '1000-3000 It’s – “fine”…',
        '4000-6000 José and Zoë met at the café — naïve!',
        '7000-8000 Price: €5 • François',
      ]);
    });

    test('SubtitleTextCleanup.decode reads UTF-16LE and UTF-16BE with BOM', () {
      const expected = <String>[
        '1000-2000 Hello ♪ world',
        '3000-4000 \u0D86\u0DBA\u0DD4\u0DB6\u0DDD\u0DC0\u0DB1\u0DCA',
      ];
      expect(_describe(_legacyParse('utf16le_bom.srt')), expected);
      expect(_describe(_legacyParse('utf16be_bom.srt')), expected);
    });

    test('gap: the AI download path garbles Windows-1252 text', () {
      final text = _legacyDownloadDecode(_fixtureBytes('cp1252.srt'));
      final cues = AiSinhalaSubtitleService.parseSubtitleText(text);
      expect(cues, hasLength(3), reason: 'timings survive');
      expect(cues.first.source.contains('�'), isTrue,
          reason: 'smart quotes and dashes become U+FFFD');
    });

    test('gap: the AI download path cannot read UTF-16 files', () {
      for (final name in <String>['utf16le_bom.srt', 'utf16be_bom.srt']) {
        final text = _legacyDownloadDecode(_fixtureBytes(name));
        expect(AiSinhalaSubtitleService.parseSubtitleText(text), isEmpty,
            reason: name);
      }
    });
  });

  group('legacy WebVTT parsing (webvtt_blocks.vtt)', () {
    test('skips header, STYLE, REGION and NOTE; strips spans', () {
      expect(_describe(_legacyParse('webvtt_blocks.vtt')), <String>[
        '1000-3000 Top positioned line',
        '4000-6000 Hello there',
        '6500-8000 Short timestamp form',
        '9000-10000 Bottom positioned line',
      ]);
    });

    test('gap: cue settings such as line:10% are discarded', () {
      // There is no field for position; a top cue renders at the bottom.
      final cue = _legacyParse('webvtt_blocks.vtt').first;
      expect(cue.source, 'Top positioned line');
    });
  });

  group('legacy ASS parsing (anime_custom_format.ass)', () {
    final cues = _legacyParse('anime_custom_format.ass');

    test('honours the custom Format order and drops Comment events', () {
      expect(_describe(cues), <String>[
        '1000-3000 Hello, world!\nSecond line',
        '2000-5000 Tokyo Station',
        '4000-6000 Whole line italic',
        '6000-8000 Karaoke',
        '8500-10000 Top dialogue',
        '10000-12000 m 0 0 l 100 0 100 100 0 100',
        '12000-14000 Partly italic spaced',
        '14000-15000 Colored line',
      ]);
      expect(cues.any((cue) => cue.source.contains('comment')), isFalse);
    });

    test('gap: \\p1 vector drawings leak through as text', () {
      expect(cues.map((cue) => cue.source),
          contains('m 0 0 l 100 0 100 100 0 100'));
    });

    test('gap: signs and \\an8 cues are kept as ordinary dialogue', () {
      // The Sign-style \pos cue and the \an8 cue would be translated and
      // shown at the bottom like dialogue.
      expect(cues.map((cue) => cue.source), contains('Tokyo Station'));
      expect(cues.map((cue) => cue.source), contains('Top dialogue'));
    });
  });

  group('Sinhala conjuncts (sinhala_conjuncts.srt)', () {
    const shri = '\u0DC1\u0DCA\u200D\u0DBB\u0DD3';
    const sathyaya = '\u0DC3\u0DAD\u0DCA\u200D\u0DBA\u0DBA';
    const kombuva = '\u0D9A\u0DDC\u0DB8\u0DCA\u0DB6\u0DD4\u0DC0';

    test('the legacy parser keeps every character, including junk', () {
      final cues = _legacyParse('sinhala_conjuncts.srt');
      expect(cues, hasLength(4));
      expect(cues.first.source, '$shri \u0DBD\u0D82\u0D9A\u0DCF\u0DC0');
      // U+200B and U+2060 are not removed by parseSubtitleText.
      expect(cues[2].source, '$sathyaya\u200B $kombuva\u2060');
    });

    test('ExternalSubtitleTrack keeps ZWJ/ZWNJ and strips U+200B/U+2060', () {
      final track = ExternalSubtitleTrack.parse(
        SubtitleTextCleanup.decode(_fixtureBytes('sinhala_conjuncts.srt')),
        label: 'si',
      );
      expect(track.cues[2].source, '$sathyaya $kombuva');
      expect(track.cues.first.source.contains('\u200D'), isTrue);
      expect(track.cues.last.source.contains('\u200C'), isTrue);
    });
  });
}
