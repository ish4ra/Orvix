// Synthetic external transcripts and exactly timed anchors for the AI
// Sinhala V2 alignment and acquisition tests.
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';

/// Distinct dialogue lines, so text matching is unambiguous.
const List<String> _words = <String>[
  'alpha',
  'bravo',
  'charlie',
  'delta',
  'echo',
  'foxtrot',
  'golf',
  'hotel',
  'india',
  'juliet',
  'kilo',
  'lima',
  'mike',
  'november',
  'oscar',
  'papa',
  'quebec',
  'romeo',
  'sierra',
  'tango',
  'uniform',
  'victor',
  'whiskey',
  'xray',
  'yankee',
  'zulu',
];

String _line(int i) =>
    'The ${_words[i % _words.length]} team moves at ${_words[(i * 7 + 3) % _words.length]} number $i';

/// An external transcript: cue i at [start] + i * [spacing].
List<NormalizedCue> transcript(
  int count, {
  Duration start = const Duration(seconds: 5),
  Duration spacing = const Duration(milliseconds: 3700),
}) =>
    <NormalizedCue>[
      for (var i = 0; i < count; i++)
        NormalizedCue(
          start: start + spacing * i,
          end: start + spacing * i + const Duration(milliseconds: 2500),
          lines: <CueLine>[CueLine(_line(i))],
        ),
    ];

/// Embedded anchors for [indexes] of [source], mapped by `t * scale +
/// offset`, each with deterministic jitter of up to [jitterMs].
List<NormalizedCue> anchorsFor(
  List<NormalizedCue> source,
  Iterable<int> indexes, {
  double scale = 1.0,
  Duration offset = Duration.zero,
  int jitterMs = 0,
  Duration Function(int index)? extra,
}) {
  final out = <NormalizedCue>[];
  var k = 0;
  for (final i in indexes) {
    final cue = source[i];
    final jitter =
        jitterMs == 0 ? 0 : ((k * 37) % (2 * jitterMs + 1)) - jitterMs;
    k++;
    final shift = extra == null ? Duration.zero : extra(i);
    Duration map(Duration t) => Duration(
          microseconds: (t.inMicroseconds * scale).round() +
              offset.inMicroseconds +
              jitter * 1000 +
              shift.inMicroseconds,
        );
    out.add(cue.copyWith(start: map(cue.start), end: map(cue.end)));
  }
  return out;
}
