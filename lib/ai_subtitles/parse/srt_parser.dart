import 'raw_cue.dart';

/// A tolerant SubRip (SRT) parser.
///
/// Accepts CRLF, CR or LF line endings, cues with or without index numbers,
/// `,` or `.` before the milliseconds, extra blank lines, and a missing
/// blank line between cues (an index number left at the end of the previous
/// cue's text is removed). Cues whose end is not after their start are
/// skipped. Markup, including `{\an8}`-style overrides, stays in
/// [RawCue.text] for the normalizer.
class SrtParser {
  const SrtParser._();

  static final RegExp _timing = RegExp(r'^\s*(\S+)\s*-->\s*(\S+)');
  static final RegExp _indexOnly = RegExp(r'^\s*\d+\s*$');

  static List<RawCue> parse(String input) {
    final cues = <RawCue>[];
    Duration? start;
    Duration? end;
    var text = <String>[];
    // True while reading the text lines that follow a timing line.
    var inText = false;

    void flush() {
      final cueStart = start;
      final cueEnd = end;
      if (cueStart != null && cueEnd != null && cueEnd > cueStart) {
        cues.add(RawCue(start: cueStart, end: cueEnd, text: text.join('\n')));
      }
      start = null;
      end = null;
      text = <String>[];
      inText = false;
    }

    for (final line in normalizeLineEndings(input).split('\n')) {
      final timing = line.contains('-->') ? _timing.firstMatch(line) : null;
      final cueStart =
          timing == null ? null : parseSubtitleTimestamp(timing.group(1)!);
      final cueEnd =
          timing == null ? null : parseSubtitleTimestamp(timing.group(2)!);
      if (cueStart != null && cueEnd != null) {
        // No blank line before this cue: the line just read was its index.
        if (inText && text.isNotEmpty && _indexOnly.hasMatch(text.last)) {
          text.removeLast();
        }
        flush();
        start = cueStart;
        end = cueEnd;
        inText = true;
        continue;
      }
      if (line.trim().isEmpty) {
        inText = false;
        continue;
      }
      // Lines after a blank line and before the next timing line are index
      // numbers or junk. A cue's text ends at its first blank line.
      if (inText) text.add(line.trimRight());
    }
    flush();
    return cues;
  }
}
