import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/parse/cue_normalizer.dart';

List<NormalizedCue> _fixture(String name) => CueNormalizer.fromBytes(
    File('test/fixtures/subtitles/$name').readAsBytesSync());

const _source = SourceIdentity(
  kind: 'opensubtitles',
  locator: 'file:12345',
  contentHash: '8e245d9679d31e12',
  timingTrust: TimingTrust.exact,
);

void main() {
  group('normalizeForKey', () {
    test('unifies whitespace, line endings and invisible characters', () {
      expect(
          normalizeForKey('  Hello\u00A0\u00A0there \r\n\r\n how\tare you  '),
          'Hello there\nhow are you');
      expect(normalizeForKey('a\u200Bb\uFEFF\u2060'), 'ab');
    });

    test('keeps case, punctuation and Sinhala joiners', () {
      expect(normalizeForKey('STOP! Stop.'), 'STOP! Stop.');
      const shri = '\u0DC1\u0DCA\u200D\u0DBB\u0DD3';
      const nonJoined = '\u0D9A\u0DCA\u200C\u0DBB';
      expect(normalizeForKey(' $shri $nonJoined '), '$shri $nonJoined');
    });
  });

  group('textKey', () {
    test('is SHA-1 of the normalized text', () {
      final cue = NormalizedCue(
        start: Duration.zero,
        end: const Duration(seconds: 1),
        lines: const <CueLine>[CueLine('Hello'), CueLine('there')],
      );
      expect(cue.textKey, sha1.convert(utf8.encode('Hello\nthere')).toString());
      expect(cue.textKey, hasLength(40));
    });

    test('is the same for every cue of a time-shifted copy', () {
      final original = _fixture('utf8_bom_features.srt');
      final shifted = <NormalizedCue>[
        for (final cue in original) cue.shifted(const Duration(seconds: 7)),
      ];
      expect(shifted.map((cue) => cue.textKey),
          original.map((cue) => cue.textKey));
      expect(shifted.first.start,
          original.first.start + const Duration(seconds: 7));
      expect(shifted.first, isNot(original.first));
    });

    test('ignores flags and markup, not speaker dashes or words', () {
      NormalizedCue parse(String text) =>
          CueNormalizer.fromText('1\n00:00:01,000 --> 00:00:02,000\n$text\n')
              .single;
      expect(parse('<i>Run!</i>').textKey, parse('Run!').textKey);
      expect(parse('{\\an8}Run!').textKey, parse('Run!').textKey);
      expect(parse('Run!').textKey, isNot(parse('Run.').textKey));
      expect(parse('- A\n- B').textKey, isNot(parse('A\nB').textKey));
    });

    test('identical text in different encodings gives identical keys', () {
      final le = _fixture('utf16le_bom.srt');
      final be = _fixture('utf16be_bom.srt');
      expect(le.map((cue) => cue.textKey), be.map((cue) => cue.textKey));
    });
  });

  group('transcriptId', () {
    final cues = _fixture('utf8_bom_features.srt');

    test('is a deterministic SHA-256', () {
      final id = _source.transcriptId(cues);
      expect(id, hasLength(64));
      expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(id), isTrue);
      expect(_source.transcriptId(_fixture('utf8_bom_features.srt')), id);
    });

    test('does not depend on timing, trust or label', () {
      final id = _source.transcriptId(cues);
      final shifted = <NormalizedCue>[
        for (final cue in cues) cue.shifted(const Duration(milliseconds: -350)),
      ];
      expect(_source.transcriptId(shifted), id);
      expect(
        _source
            .copyWith(timingTrust: TimingTrust.aligned, label: 'renamed')
            .transcriptId(cues),
        id,
      );
    });

    test('changes with the source or any word', () {
      final id = _source.transcriptId(cues);
      expect(
          _source.copyWith(locator: 'file:99').transcriptId(cues), isNot(id));
      expect(_source.copyWith(language: 'fr').transcriptId(cues), isNot(id));
      expect(_source.copyWith(kind: 'embedded').transcriptId(cues), isNot(id));
      expect(_source.copyWith(contentHash: '0').transcriptId(cues), isNot(id));
      final edited = <NormalizedCue>[
        ...cues.take(cues.length - 1),
        cues.last.copyWith(lines: const <CueLine>[CueLine('(shouting)')]),
      ];
      expect(_source.transcriptId(edited), isNot(id));
      expect(_source.transcriptId(cues.reversed), isNot(id),
          reason: 'cue order is part of the transcript');
    });

    test('fields cannot run into each other', () {
      const a = SourceIdentity(kind: 'ab', locator: 'c');
      const b = SourceIdentity(kind: 'a', locator: 'bc');
      expect(a.transcriptId(const <NormalizedCue>[]),
          isNot(b.transcriptId(const <NormalizedCue>[])));
    });

    test('a stable value for a fixed input', () {
      // Locks the canonical form. Changing it invalidates every cached
      // translation keyed by transcriptId, so it needs a new version tag.
      final cue = NormalizedCue(
        start: Duration.zero,
        end: const Duration(seconds: 1),
        lines: const <CueLine>[CueLine('Hello')],
      );
      const source = SourceIdentity(kind: 'file', locator: 'movie.srt');
      final canonical = jsonEncode(<Object>[
        'orvix-transcript-v1',
        'file',
        'movie.srt',
        'en',
        '',
        <String>[sha1.convert(utf8.encode('Hello')).toString()],
      ]);
      expect(source.transcriptId(<NormalizedCue>[cue]),
          sha256.convert(utf8.encode(canonical)).toString());
    });
  });

  group('value semantics', () {
    test('SourceIdentity equality', () {
      expect(_source, _source.copyWith());
      expect(_source.hashCode, _source.copyWith().hashCode);
      expect(_source,
          isNot(_source.copyWith(timingTrust: TimingTrust.unverified)));
    });

    test('NormalizedCue equality and immutability', () {
      final a = NormalizedCue(
        start: Duration.zero,
        end: const Duration(seconds: 1),
        lines: <CueLine>[const CueLine('x', speakerDash: true)],
        flags: const CueFlags(top: true),
      );
      final b = a.copyWith();
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(a.copyWith(flags: CueFlags.none)));
      expect(() => a.lines.add(const CueLine('y')), throwsUnsupportedError);
      expect(
          () => NormalizedCue(
                start: const Duration(seconds: 2),
                end: const Duration(seconds: 1),
                lines: const <CueLine>[],
              ),
          throwsArgumentError);
    });

    test('shifting before zero clamps', () {
      final cue = NormalizedCue(
        start: const Duration(milliseconds: 200),
        end: const Duration(milliseconds: 900),
        lines: const <CueLine>[CueLine('x')],
      );
      final moved = cue.shifted(const Duration(milliseconds: -500));
      expect(moved.start, Duration.zero);
      expect(moved.end, const Duration(milliseconds: 400));
    });
  });
}
