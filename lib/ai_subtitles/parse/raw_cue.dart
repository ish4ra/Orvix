import '../core/normalized_cue.dart';

/// A cue as a format parser found it: timing, text with any inline markup
/// still in place, and whatever the container said about placement or
/// style. [CueNormalizer] turns these into [NormalizedCue]s.
class RawCue {
  const RawCue({
    required this.start,
    required this.end,
    required this.text,
    this.hints = CueFlags.none,
  });

  final Duration start;
  final Duration end;

  /// Cue text, lines separated by `\n`. May still hold `<i>`-style tags,
  /// `{\an8}`-style overrides and HTML entities.
  final String text;

  /// Flags the container itself provided (WebVTT `line:`, ASS style or
  /// override tags).
  final CueFlags hints;
}

final RegExp _timestamp =
    RegExp(r'^(?:(\d+):)?(\d{1,2}):(\d{1,2})(?:[.,](\d+))?$');

/// Parses `hh:mm:ss,mmm`, `hh:mm:ss.mmm`, WebVTT `mm:ss.mmm` and ASS
/// `h:mm:ss.cc`. Fractions of any length are read as decimal fractions of a
/// second (`.5` is 500 ms, `.05` is 50 ms). Returns null when [raw] is not a
/// timestamp.
Duration? parseSubtitleTimestamp(String raw) {
  final match = _timestamp.firstMatch(raw.trim());
  if (match == null) return null;
  final hours = int.parse(match.group(1) ?? '0');
  final minutes = int.parse(match.group(2)!);
  final seconds = int.parse(match.group(3)!);
  final fraction = match.group(4);
  var milliseconds = 0;
  if (fraction != null && fraction.isNotEmpty) {
    milliseconds = int.parse(fraction.padRight(3, '0').substring(0, 3));
  }
  return Duration(
    hours: hours,
    minutes: minutes,
    seconds: seconds,
    milliseconds: milliseconds,
  );
}

/// Unifies CRLF and CR line endings to LF and drops a leading BOM.
String normalizeLineEndings(String text) {
  final unified = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  return unified.startsWith('\uFEFF') ? unified.substring(1) : unified;
}
