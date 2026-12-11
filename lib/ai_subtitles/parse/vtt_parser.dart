import '../core/normalized_cue.dart';
import 'raw_cue.dart';

/// A WebVTT parser.
///
/// Skips the `WEBVTT` header block and `NOTE`, `STYLE` and `REGION` blocks,
/// accepts an optional cue identifier, and reads both `hh:mm:ss.ttt` and
/// `mm:ss.ttt` timestamps. Of the cue settings only `line:` is used: a line
/// in the upper half of the frame sets the `top` hint. Inline tags (`<v>`,
/// `<c>`, `<i>`, timestamps) stay in [RawCue.text] for the normalizer.
class VttParser {
  const VttParser._();

  static final RegExp _timing = RegExp(r'^\s*(\S+)\s+-->\s+(\S+)(.*)$');
  static final RegExp _blockKeyword = RegExp(r'^(NOTE|STYLE|REGION)(\s|$)');
  static final RegExp _lineSetting = RegExp(r'(?:^|\s)line:([^\s,]+)');

  static List<RawCue> parse(String input) {
    final lines = normalizeLineEndings(input).split('\n');
    final cues = <RawCue>[];
    var i = 0;

    // Header: everything up to the first blank line, if the file has one.
    if (lines.isNotEmpty && lines.first.trimLeft().startsWith('WEBVTT')) {
      while (i < lines.length && lines[i].trim().isNotEmpty) {
        i++;
      }
    }

    while (i < lines.length) {
      // Collect one block.
      while (i < lines.length && lines[i].trim().isEmpty) {
        i++;
      }
      final block = <String>[];
      while (i < lines.length && lines[i].trim().isNotEmpty) {
        block.add(lines[i]);
        i++;
      }
      if (block.isEmpty) continue;
      if (_blockKeyword.hasMatch(block.first)) continue;

      // Timing is the first line, or the second after a cue identifier.
      var timingAt = -1;
      for (var j = 0; j < block.length && j < 2; j++) {
        if (block[j].contains('-->')) {
          timingAt = j;
          break;
        }
      }
      if (timingAt < 0) continue;
      final match = _timing.firstMatch(block[timingAt]);
      if (match == null) continue;
      final start = parseSubtitleTimestamp(match.group(1)!);
      final end = parseSubtitleTimestamp(match.group(2)!);
      if (start == null || end == null || end <= start) continue;

      cues.add(RawCue(
        start: start,
        end: end,
        text:
            block.skip(timingAt + 1).map((line) => line.trimRight()).join('\n'),
        hints: CueFlags(top: _isTopLine(match.group(3) ?? '')),
      ));
    }
    return cues;
  }

  /// `line:` is a percentage of the frame height, or a line number counted
  /// from the top (zero or positive) or from the bottom (negative).
  static bool _isTopLine(String settings) {
    final value = _lineSetting.firstMatch(settings)?.group(1);
    if (value == null) return false;
    if (value.endsWith('%')) {
      final percent = double.tryParse(value.substring(0, value.length - 1));
      return percent != null && percent < 50;
    }
    final line = int.tryParse(value);
    return line != null && line >= 0;
  }
}
