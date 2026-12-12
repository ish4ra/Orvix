import 'dart:math' as math;

import '../../core/normalized_cue.dart';
import '../../core/source_identity.dart';
import '../../store/source_cache.dart';

/// One external cue matched to an embedded (exactly timed) cue.
class AnchorPair {
  const AnchorPair({
    required this.source,
    required this.target,
    required this.similarity,
  });

  /// Start of the cue in the external transcript.
  final Duration source;

  /// Start of the matching embedded cue: where it really is in the video.
  final Duration target;

  /// Text similarity of the pair, `0..1`.
  final double similarity;

  @override
  String toString() =>
      'AnchorPair(${source.inMilliseconds}->${target.inMilliseconds} ms)';
}

/// What alignment concluded about an external transcript (D5).
enum AlignmentVerdict {
  /// At least [AnchorAligner.minAnchors] anchors with a median residual of
  /// [AnchorAligner.acceptResidual] or less: timing can be trusted.
  aligned,

  /// Not enough evidence yet, or a residual between the accept and reject
  /// limits. The transcript is still shown (with a Sync chip) and anchors
  /// keep being collected.
  unverified,

  /// A median residual above [AnchorAligner.rejectResidual]: the transcript
  /// belongs to a different cut and must not be trusted.
  rejected,
}

/// A part of the external transcript, from [from] (source time) on, that
/// maps to video time as `source * scale + offset`.
class AlignmentSegment {
  const AlignmentSegment({
    required this.from,
    required this.offset,
    required this.scale,
  });

  final Duration from;
  final Duration offset;
  final double scale;

  Duration map(Duration source) => Duration(
        microseconds:
            (source.inMicroseconds * scale + offset.inMicroseconds).round(),
      );

  @override
  bool operator ==(Object other) =>
      other is AlignmentSegment &&
      other.from == from &&
      other.offset == offset &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(from, offset, scale);

  @override
  String toString() => 'AlignmentSegment(from ${from.inMilliseconds} ms, '
      'offset ${offset.inMilliseconds} ms, scale ${scale.toStringAsFixed(5)})';
}

/// The result of [AnchorAligner.align].
class AlignmentResult {
  AlignmentResult({
    required this.verdict,
    required this.scale,
    required this.offset,
    required this.medianResidual,
    required this.pairs,
    List<AlignmentSegment>? segments,
  }) : segments = List<AlignmentSegment>.unmodifiable(
          segments ??
              <AlignmentSegment>[
                AlignmentSegment(
                    from: Duration.zero, offset: offset, scale: scale),
              ],
        );

  /// Not enough anchors to say anything.
  static final AlignmentResult none = AlignmentResult(
    verdict: AlignmentVerdict.unverified,
    scale: 1.0,
    offset: Duration.zero,
    medianResidual: null,
    pairs: const <AnchorPair>[],
  );

  final AlignmentVerdict verdict;

  /// The global fit: video = source * [scale] + [offset].
  final double scale;
  final Duration offset;

  /// Median absolute residual over every matched pair, after the piecewise
  /// mapping; null with fewer than three pairs.
  final Duration? medianResidual;

  final List<AnchorPair> pairs;

  /// Piecewise mapping, sorted by [AlignmentSegment.from]. One segment
  /// unless a sustained drift (an ad break cut, a missing scene) was found.
  final List<AlignmentSegment> segments;

  int get anchorCount => pairs.length;

  /// The trust the transcript earns: `aligned` only for an aligned verdict.
  TimingTrust get timingTrust => verdict == AlignmentVerdict.aligned
      ? TimingTrust.aligned
      : TimingTrust.unverified;

  bool get hasDrift => segments.length > 1;

  /// The last segment's offset: the correction for the newest anchors.
  Duration get currentOffset => segments.last.offset;

  /// For the source cache. Only the global fit is stored.
  AlignmentParams get params => AlignmentParams(
        offset: offset,
        scale: scale,
        medianResidual: medianResidual,
        anchorCount: pairs.length,
      );

  /// Maps a source time to video time through [segments].
  Duration map(Duration source) => _segmentFor(source).map(source);

  AlignmentSegment _segmentFor(Duration source) {
    var chosen = segments.first;
    for (final segment in segments) {
      if (segment.from <= source) {
        chosen = segment;
      } else {
        break;
      }
    }
    return chosen;
  }

  /// [cues] moved onto the video's timeline. Each cue keeps its duration
  /// scaled by its segment; nothing moves before zero.
  List<NormalizedCue> apply(Iterable<NormalizedCue> cues) {
    Duration clamp(Duration value) =>
        value < Duration.zero ? Duration.zero : value;
    return <NormalizedCue>[
      for (final cue in cues)
        () {
          final segment = _segmentFor(cue.start);
          final start = clamp(segment.map(cue.start));
          final end = clamp(segment.map(cue.end));
          return cue.copyWith(start: start, end: end < start ? start : end);
        }(),
    ];
  }

  @override
  String toString() => 'AlignmentResult(${verdict.name}, '
      '${pairs.length} anchors, residual ${medianResidual?.inMilliseconds} ms, '
      '$segments)';
}

/// Fits an external transcript onto sparse, exactly timed anchor cues: the
/// first embedded cues the progressive extractor delivers (D5).
///
/// The fit is the legacy engine's calibration made robust: least-squares
/// scale (kept only inside [minScale]..[maxScale] and snapped to the film/PAL
/// frame-rate ratios when it is that close), then the median offset. Pairs
/// are matched by text, in order, inside a time window, so a short common
/// line ("Yeah.") cannot pull the fit.
class AnchorAligner {
  const AnchorAligner({
    this.minAnchors = 6,
    this.acceptResidual = const Duration(milliseconds: 150),
    this.rejectResidual = const Duration(milliseconds: 400),
    this.minScale = 0.94,
    this.maxScale = 1.06,
    this.minSimilarity = 0.72,
    this.minAnchorTextLength = 6,
    this.searchRadius = const Duration(minutes: 10),
    this.minSpanForScale = const Duration(seconds: 12),
    this.driftThreshold = const Duration(milliseconds: 300),
    this.driftWindow = 4,
  });

  final int minAnchors;
  final Duration acceptResidual;
  final Duration rejectResidual;
  final double minScale;
  final double maxScale;
  final double minSimilarity;

  /// Anchors whose normalized text is shorter than this are not matched.
  final int minAnchorTextLength;

  /// How far (in video time) an external cue may be from its anchor.
  final Duration searchRadius;

  /// Scale is only fitted when the anchors span at least this long.
  final Duration minSpanForScale;

  /// A later run of anchors off by more than this starts a new segment.
  final Duration driftThreshold;

  /// Consecutive anchors that must agree on a drift.
  final int driftWindow;

  /// 23.976 fps transcript on a 25 fps (PAL speed-up) video.
  static const double filmToPal = 23.976 / 25;

  /// 25 fps transcript on a 23.976 fps video.
  static const double palToFilm = 25 / 23.976;

  /// A frame-rate scale for an external transcript with no anchors at all,
  /// from lengths alone, or null when nothing suggests one.
  ///
  /// Only the unambiguous case is hinted: a transcript that runs well past
  /// the end of the video but fits once compressed by 23.976/25 was timed
  /// for the film version of a PAL (25 fps) video. The opposite case (a
  /// transcript ending about 4 % early) looks the same as an ordinary
  /// credits gap, so it is left to anchors. Use it as a hint only: the
  /// result stays `unverified`.
  static double? fpsScaleHint({
    required Duration transcriptEnd,
    required Duration mediaDuration,
  }) {
    if (transcriptEnd <= Duration.zero || mediaDuration <= Duration.zero) {
      return null;
    }
    const slack = Duration(seconds: 10);
    final end = transcriptEnd.inMicroseconds;
    final media = mediaDuration.inMicroseconds;
    if (transcriptEnd > mediaDuration + slack) {
      final compressed = end * filmToPal;
      if (compressed <= media + slack.inMicroseconds) return filmToPal;
      return null;
    }
    return null;
  }

  /// Normalizes cue text for matching: lower case, letters, digits and
  /// apostrophes only, single spaces.
  static String matchText(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'<[^>]*>|\{[^}]*\}'), ' ')
      .replaceAll(RegExp(r"[’`]"), "'")
      .replaceAll(RegExp(r"[^a-z0-9' ]+"), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Similarity of two [matchText] strings: the larger of word Jaccard and
  /// containment (as in the legacy calibration).
  static double similarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    if (a == b) return 1;
    final aw = a.split(' ').where((word) => word.isNotEmpty).toSet();
    final bw = b.split(' ').where((word) => word.isNotEmpty).toSet();
    if (aw.isEmpty || bw.isEmpty) return 0;
    final union = aw.union(bw).length;
    final jaccard = union == 0 ? 0.0 : aw.intersection(bw).length / union;
    final shorter = a.length < b.length ? a : b;
    final longer = a.length < b.length ? b : a;
    final containment =
        longer.contains(shorter) ? shorter.length / longer.length : 0.0;
    return math.max(jaccard, containment);
  }

  /// Matches [anchors] (embedded, exact) to cues of [transcript] (external),
  /// keeping order: each match is later in the transcript than the one
  /// before it.
  List<AnchorPair> match(
    List<NormalizedCue> transcript,
    List<NormalizedCue> anchors,
  ) {
    final texts = <String>[for (final cue in transcript) matchText(cue.text)];
    final sortedAnchors = List<NormalizedCue>.of(anchors)
      ..sort((a, b) => a.start.compareTo(b.start));
    final pairs = <AnchorPair>[];
    var searchFrom = 0;
    final radius = searchRadius.inMicroseconds;
    for (final anchor in sortedAnchors) {
      final target = matchText(anchor.text);
      if (target.length < minAnchorTextLength) continue;
      var bestIndex = -1;
      var best = 0.0;
      for (var i = searchFrom; i < transcript.length; i++) {
        final delta =
            transcript[i].start.inMicroseconds - anchor.start.inMicroseconds;
        // Allow the scale bounds on top of the radius.
        final allowed = radius + (anchor.start.inMicroseconds * 0.07).round();
        if (delta < -allowed) continue;
        if (delta > allowed) break;
        final score = similarity(target, texts[i]);
        if (score > best) {
          best = score;
          bestIndex = i;
        }
        if (score >= 0.985) break;
      }
      if (bestIndex < 0 || best < minSimilarity) continue;
      pairs.add(AnchorPair(
        source: transcript[bestIndex].start,
        target: anchor.start,
        similarity: best,
      ));
      searchFrom = bestIndex + 1;
    }
    return pairs;
  }

  /// Matches and fits in one step.
  AlignmentResult align(
    List<NormalizedCue> transcript,
    List<NormalizedCue> anchors, {
    double? scaleHint,
  }) =>
      fit(match(transcript, anchors), scaleHint: scaleHint);

  /// Fits [pairs] and gives the D5 verdict.
  ///
  /// With fewer than three pairs there is nothing to fit. [scaleHint] is
  /// used instead of a fitted scale when the pairs span too little time to
  /// fit one (for example [fpsScaleHint]).
  AlignmentResult fit(List<AnchorPair> pairs, {double? scaleHint}) {
    if (pairs.length < 3) {
      return AlignmentResult(
        verdict: AlignmentVerdict.unverified,
        scale: scaleHint ?? 1.0,
        offset: Duration.zero,
        medianResidual: null,
        pairs: List<AnchorPair>.unmodifiable(pairs),
      );
    }
    final sorted = List<AnchorPair>.of(pairs)
      ..sort((a, b) => a.target.compareTo(b.target));
    final xs = <double>[for (final p in sorted) p.source.inMicroseconds / 1e3];
    final ys = <double>[for (final p in sorted) p.target.inMicroseconds / 1e3];

    // First pass: of 1, the frame-rate ratios, the hint and a plain
    // least-squares scale, take the one with the smallest median residual
    // (with its median offset). Then keep the pairs that agree with it
    // within a second for the scale fit, so outliers cannot tilt it.
    final firstScales = <double>{
      if (scaleHint != null) scaleHint,
      1.0,
      filmToPal,
      palToFilm,
    };
    final rough = _leastSquaresScale(xs, ys);
    if (rough != null && rough >= minScale && rough <= maxScale) {
      firstScales.add(rough);
    }
    var scale = 1.0;
    var offset = 0.0;
    var bestResidual = double.infinity;
    for (final candidate in firstScales) {
      final candidateOffset = _median(<double>[
        for (var i = 0; i < xs.length; i++) ys[i] - xs[i] * candidate,
      ]);
      final residual = _median(<double>[
        for (var i = 0; i < xs.length; i++)
          (ys[i] - (xs[i] * candidate + candidateOffset)).abs(),
      ]);
      if (residual < bestResidual) {
        bestResidual = residual;
        scale = candidate;
        offset = candidateOffset;
      }
    }
    final inliers = <int>[
      for (var i = 0; i < xs.length; i++)
        if ((ys[i] - (xs[i] * scale + offset)).abs() <= 1000) i,
    ];
    final fitIndexes = inliers.length >= 4 ? inliers : <int>[];
    if (fitIndexes.length >= 4) {
      final first = xs[fitIndexes.first];
      final last = xs[fitIndexes.last];
      if ((last - first).abs() >= minSpanForScale.inMilliseconds) {
        final fitted = _leastSquaresScale(<double>[
          for (final i in fitIndexes) xs[i],
        ], <double>[
          for (final i in fitIndexes) ys[i],
        ]);
        if (fitted != null && fitted >= minScale && fitted <= maxScale) {
          scale = _snapScale(fitted);
        }
      }
    }
    offset = _median(<double>[
      for (var i = 0; i < xs.length; i++) ys[i] - xs[i] * scale,
    ]);

    final segments = _segments(xs, ys, scale, offset);
    final residuals = <double>[
      for (var i = 0; i < xs.length; i++)
        (ys[i] - _mapMs(segments, xs[i], scale)).abs(),
    ];
    final residual = _median(residuals);
    final medianResidual = Duration(microseconds: (residual * 1e3).round());

    final AlignmentVerdict verdict;
    if (medianResidual > rejectResidual) {
      verdict = AlignmentVerdict.rejected;
    } else if (sorted.length >= minAnchors &&
        medianResidual <= acceptResidual) {
      verdict = AlignmentVerdict.aligned;
    } else {
      verdict = AlignmentVerdict.unverified;
    }
    return AlignmentResult(
      verdict: verdict,
      scale: scale,
      offset: Duration(microseconds: (offset * 1e3).round()),
      medianResidual: medianResidual,
      pairs: List<AnchorPair>.unmodifiable(sorted),
      segments: <AlignmentSegment>[
        for (final s in segments)
          AlignmentSegment(
            from: Duration(microseconds: (s.from * 1e3).round()),
            offset: Duration(microseconds: (s.offset * 1e3).round()),
            scale: scale,
          ),
      ],
    );
  }

  /// Splits the fit where a run of [driftWindow] consecutive anchors agrees
  /// on an offset more than [driftThreshold] away from the current one.
  List<_Seg> _segments(
    List<double> xs,
    List<double> ys,
    double scale,
    double offset,
  ) {
    final segments = <_Seg>[_Seg(0, offset)];
    final threshold = driftThreshold.inMicroseconds / 1e3;
    if (xs.length < driftWindow * 2) return segments;
    var current = offset;
    var i = 0;
    while (i + driftWindow <= xs.length) {
      final window = <double>[
        for (var j = i; j < i + driftWindow; j++) ys[j] - (xs[j] * scale),
      ];
      final shift = _median(window) - current;
      final agree = window
          .where((value) =>
              (value - current - shift).abs() <= threshold / 2 &&
              (value - current).abs() > threshold / 2)
          .length;
      if (shift.abs() > threshold && agree >= driftWindow - 1) {
        // The drift starts at the first anchor of the window that follows
        // the new offset, between it and the anchor before it.
        var first = i;
        while (first < i + driftWindow &&
            (window[first - i] - current - shift).abs() > threshold / 2) {
          first++;
        }
        final from = first == 0 ? 0.0 : (xs[first - 1] + xs[first]) / 2;
        current += shift;
        if (first == 0) {
          segments[0] = _Seg(0, current);
        } else {
          segments.add(_Seg(from, current));
        }
        i = first + driftWindow;
        continue;
      }
      i++;
    }
    return segments;
  }

  static double _mapMs(List<_Seg> segments, double x, double scale) {
    var chosen = segments.first;
    for (final segment in segments) {
      if (segment.from <= x) {
        chosen = segment;
      } else {
        break;
      }
    }
    return x * scale + chosen.offset;
  }

  static double? _leastSquaresScale(List<double> xs, List<double> ys) {
    final n = xs.length.toDouble();
    var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
    for (var i = 0; i < xs.length; i++) {
      sx += xs[i];
      sy += ys[i];
      sxx += xs[i] * xs[i];
      sxy += xs[i] * ys[i];
    }
    final denominator = n * sxx - sx * sx;
    if (denominator.abs() <= 1) return null;
    final scale = (n * sxy - sx * sy) / denominator;
    return scale.isFinite ? scale : null;
  }

  /// Snaps a fitted scale to 1 or to a frame-rate ratio when it is within
  /// fitting noise of it.
  static double _snapScale(double scale) {
    for (final known in const <double>[1.0, filmToPal, palToFilm]) {
      if ((scale - known).abs() <= 0.0015) return known;
    }
    return scale;
  }

  static double _median(List<double> values) {
    if (values.isEmpty) return 0;
    final sorted = List<double>.of(values)..sort();
    final mid = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[mid]
        : (sorted[mid - 1] + sorted[mid]) / 2;
  }
}

class _Seg {
  _Seg(this.from, this.offset);

  /// Source time in milliseconds.
  final double from;

  /// Offset in milliseconds. The scale is global: segments only move the
  /// offset.
  final double offset;
}
