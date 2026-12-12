// AI Sinhala V2 Phase 4: D5 anchor alignment of external transcripts
// against sparse, exactly timed embedded cues.
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/acquire/alignment/anchor_aligner.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';

import 'fakes/alignment_fixtures.dart';

void main() {
  const aligner = AnchorAligner();

  group('AnchorAligner fit', () {
    test('recovers a pure offset from sparse anchors as aligned', () {
      final source = transcript(200);
      final anchors = anchorsFor(
        source,
        List<int>.generate(12, (i) => 40 + i),
        offset: const Duration(milliseconds: 2350),
      );
      final result = aligner.align(source, anchors);
      expect(result.verdict, AlignmentVerdict.aligned);
      expect(result.timingTrust, TimingTrust.aligned);
      expect(result.anchorCount, 12);
      expect(result.scale, 1.0);
      expect(result.offset.inMilliseconds, closeTo(2350, 1));
      expect(result.medianResidual!.inMilliseconds, lessThanOrEqualTo(1));
      final applied = result.apply(source);
      expect(applied[100].start,
          source[100].start + const Duration(milliseconds: 2350));
    });

    test('recovers the 23.976 -> 25 fps (PAL) scale plus an offset', () {
      final source = transcript(400);
      final anchors = anchorsFor(
        source,
        <int>[for (var i = 0; i < 20; i++) 10 + i * 9],
        scale: AnchorAligner.filmToPal,
        offset: const Duration(milliseconds: -800),
      );
      final result = aligner.align(source, anchors);
      expect(result.verdict, AlignmentVerdict.aligned);
      expect(result.scale, AnchorAligner.filmToPal,
          reason: 'a fitted scale this close snaps to the exact ratio');
      expect(result.offset.inMilliseconds, closeTo(-800, 2));
      final mapped = result.map(source[300].start);
      final expected =
          source[300].start.inMicroseconds * AnchorAligner.filmToPal - 800000;
      expect(mapped.inMicroseconds, closeTo(expected, 2000));
    });

    test('never fits a scale outside 0.94..1.06 and does not align', () {
      final source = transcript(300);
      final anchors = anchorsFor(
        source,
        <int>[for (var i = 0; i < 12; i++) 20 + i * 10],
        scale: 1.2,
      );
      final result = aligner.align(source, anchors);
      expect(result.scale, inInclusiveRange(0.94, 1.06));
      expect(result.verdict, AlignmentVerdict.rejected);
    });

    test('accepts a median residual within 150 ms', () {
      final source = transcript(200);
      final anchors = anchorsFor(
        source,
        <int>[for (var i = 0; i < 10; i++) 30 + i * 3],
        offset: const Duration(seconds: 1),
        jitterMs: 120,
      );
      final result = aligner.align(source, anchors);
      expect(result.medianResidual!.inMilliseconds, lessThanOrEqualTo(150));
      expect(result.verdict, AlignmentVerdict.aligned);
    });

    test('rejects a median residual above 400 ms', () {
      final source = transcript(200);
      // Every anchor is off by a different, large amount: another cut.
      final anchors = anchorsFor(
        source,
        <int>[for (var i = 0; i < 10; i++) 30 + i * 3],
        extra: (i) =>
            Duration(milliseconds: (i.isEven ? 1 : -1) * (900 + i * 13)),
      );
      final result = aligner.align(source, anchors);
      expect(result.medianResidual!.inMilliseconds, greaterThan(400));
      expect(result.verdict, AlignmentVerdict.rejected);
      expect(result.timingTrust, TimingTrust.unverified);
    });

    test('a residual between 150 and 400 ms stays unverified', () {
      final source = transcript(200);
      final anchors = anchorsFor(
        source,
        <int>[for (var i = 0; i < 10; i++) 30 + i * 3],
        extra: (i) => Duration(milliseconds: (i.isEven ? 1 : -1) * 250),
      );
      final result = aligner.align(source, anchors);
      expect(result.medianResidual!.inMilliseconds, inInclusiveRange(151, 400));
      expect(result.verdict, AlignmentVerdict.unverified);
    });

    test('fewer than 6 anchors stay unverified even when they agree', () {
      final source = transcript(100);
      final anchors = anchorsFor(source, <int>[10, 11, 12, 13, 14],
          offset: const Duration(milliseconds: 500));
      final result = aligner.align(source, anchors);
      expect(result.anchorCount, 5);
      expect(result.medianResidual!.inMilliseconds, lessThanOrEqualTo(1));
      expect(result.verdict, AlignmentVerdict.unverified);
    });

    test('fewer than three pairs fit nothing', () {
      final source = transcript(50);
      final result = aligner.align(source, anchorsFor(source, <int>[3, 4]));
      expect(result.verdict, AlignmentVerdict.unverified);
      expect(result.medianResidual, isNull);
    });

    test('short common lines are not used as anchors', () {
      final source = <NormalizedCue>[
        ...transcript(40),
        NormalizedCue(
          start: const Duration(minutes: 3),
          end: const Duration(minutes: 3, seconds: 1),
          lines: const <CueLine>[CueLine('Yeah.')],
        ),
      ];
      final anchors = <NormalizedCue>[
        NormalizedCue(
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 3),
          lines: const <CueLine>[CueLine('Yeah.')],
        ),
      ];
      expect(aligner.match(source, anchors), isEmpty);
    });

    test('an outlier pair does not tilt the fit', () {
      final source = transcript(300);
      final indexes = <int>[for (var i = 0; i < 14; i++) 20 + i * 12];
      final anchors = anchorsFor(
        source,
        indexes,
        offset: const Duration(milliseconds: 700),
        extra: (i) =>
            i == indexes[5] ? const Duration(seconds: 9) : Duration.zero,
      );
      final result = aligner.align(source, anchors);
      expect(result.scale, 1.0);
      expect(result.offset.inMilliseconds, closeTo(700, 1));
      expect(result.verdict, AlignmentVerdict.aligned);
    });
  });

  group('piecewise drift', () {
    test('a sustained later shift starts a new segment', () {
      final source = transcript(400);
      final indexes = <int>[for (var i = 0; i < 16; i++) 20 + i * 15];
      // From cue 150 on the video is 1.8 s later (a scene the transcript
      // lacks).
      final anchors = anchorsFor(
        source,
        indexes,
        offset: const Duration(milliseconds: 400),
        extra: (i) =>
            i >= 150 ? const Duration(milliseconds: 1800) : Duration.zero,
      );
      final result = aligner.align(source, anchors);
      expect(result.hasDrift, isTrue);
      expect(result.segments, hasLength(2));
      expect(result.segments.first.offset.inMilliseconds, closeTo(400, 1));
      expect(result.segments.last.offset.inMilliseconds, closeTo(2200, 1));
      expect(result.currentOffset.inMilliseconds, closeTo(2200, 1));
      // The split lies between the last early anchor and the first late one.
      expect(result.segments.last.from, greaterThan(source[140].start));
      expect(result.segments.last.from, lessThan(source[155].start));
      expect(result.medianResidual!.inMilliseconds, lessThanOrEqualTo(1));
      expect(result.verdict, AlignmentVerdict.aligned);
      // Cues on each side follow their own segment.
      final applied = result.apply(source);
      expect(applied[60].start - source[60].start,
          const Duration(milliseconds: 400));
      expect(applied[300].start - source[300].start,
          const Duration(milliseconds: 2200));
    });

    test('a single late outlier is not a drift', () {
      final source = transcript(300);
      final indexes = <int>[for (var i = 0; i < 12; i++) 20 + i * 15];
      final anchors = anchorsFor(
        source,
        indexes,
        extra: (i) =>
            i == indexes.last ? const Duration(seconds: 2) : Duration.zero,
      );
      final result = aligner.align(source, anchors);
      expect(result.hasDrift, isFalse);
    });
  });

  group('frame-rate hint', () {
    test('a transcript running past the video suggests film -> PAL', () {
      // 100 min of 23.976 fps transcript on a 96 min PAL video.
      expect(
        AnchorAligner.fpsScaleHint(
          transcriptEnd: const Duration(minutes: 100),
          mediaDuration: const Duration(minutes: 96, seconds: 5),
        ),
        AnchorAligner.filmToPal,
      );
    });

    test('a transcript ending about 4 % early is ambiguous: no hint', () {
      // Indistinguishable from an ordinary end-credits gap; anchors decide.
      expect(
        AnchorAligner.fpsScaleHint(
          transcriptEnd: const Duration(minutes: 92),
          mediaDuration: const Duration(minutes: 96, seconds: 30),
        ),
        isNull,
      );
    });

    test('anchors still recover 25 -> 23.976 fps when no hint applies', () {
      final source = transcript(300);
      final anchors = anchorsFor(
        source,
        <int>[for (var i = 0; i < 12; i++) 15 + i * 20],
        scale: AnchorAligner.palToFilm,
        offset: const Duration(milliseconds: 300),
      );
      final result = const AnchorAligner().align(source, anchors);
      expect(result.scale, AnchorAligner.palToFilm);
      expect(result.verdict, AlignmentVerdict.aligned);
    });

    test('a plausible transcript gets no hint', () {
      expect(
        AnchorAligner.fpsScaleHint(
          transcriptEnd: const Duration(minutes: 94),
          mediaDuration: const Duration(minutes: 96),
        ),
        isNull,
      );
      expect(
        AnchorAligner.fpsScaleHint(
          transcriptEnd: const Duration(minutes: 140),
          mediaDuration: const Duration(minutes: 96),
        ),
        isNull,
      );
    });
  });
}
