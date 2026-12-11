import '../core/normalized_cue.dart';
import 'ass_parser.dart';
import 'raw_cue.dart';
import 'srt_parser.dart';
import 'text_decoder.dart';
import 'vtt_parser.dart';

/// Subtitle container formats the V2 engine reads.
enum SubtitleFormat { srt, vtt, ass }

/// The single entry point from a subtitle file to [NormalizedCue]s.
///
/// For every cue it:
/// - decodes HTML entities and removes inline markup (`<i>`, `<b>`, `<font>`,
///   `<v Name>`, `<c.class>`, WebVTT timestamps, `{\...}` overrides);
/// - sets `italicAll` when every visible part of the cue is italic, and
///   `top` for `{\an7}`–`{\an9}` and the container's own placement hints;
/// - removes invisible characters (C0/C1 controls, U+200B, U+2060, BOM) but
///   keeps U+200C and U+200D, which Sinhala conjuncts need;
/// - collapses spaces, trims lines and drops empty lines and empty cues;
/// - splits speaker dashes (`- A` / `- B`) into [CueLine]s with
///   `speakerDash` set;
/// - sets `sdhOnly` when every line is a bracketed sound description and
///   `lyrics` when the cue contains ♪ or ♫.
///
/// Cues are returned sorted by start time (ties keep file order). Exact
/// duplicates (same start, end and normalized text) are removed; cues that
/// merely overlap are kept.
class CueNormalizer {
  const CueNormalizer._();

  /// Decodes [bytes] with [SubtitleTextDecoder] and parses the result.
  static List<NormalizedCue> fromBytes(
    List<int> bytes, {
    SubtitleFormat? format,
  }) =>
      fromText(SubtitleTextDecoder.decode(bytes).text, format: format);

  /// Parses [text] as [format], or as the detected format when null. ASS
  /// text that yields no events is retried as SRT, as some files mislabel
  /// themselves.
  static List<NormalizedCue> fromText(String text, {SubtitleFormat? format}) {
    final detected = format ?? detectFormat(text);
    switch (detected) {
      case SubtitleFormat.vtt:
        return normalize(VttParser.parse(text));
      case SubtitleFormat.ass:
        final ass = normalize(AssParser.parse(text));
        if (ass.isNotEmpty || format != null) return ass;
        return normalize(SrtParser.parse(text));
      case SubtitleFormat.srt:
        return normalize(SrtParser.parse(text));
    }
  }

  static final RegExp _assMarker = RegExp(
    r'^\s*(\[script info\]|\[events\]|dialogue\s*:)',
    multiLine: true,
    caseSensitive: false,
  );

  static SubtitleFormat detectFormat(String text) {
    final head = text.startsWith('\uFEFF') ? text.substring(1) : text;
    if (head.trimLeft().startsWith('WEBVTT')) return SubtitleFormat.vtt;
    if (_assMarker.hasMatch(head)) return SubtitleFormat.ass;
    return SubtitleFormat.srt;
  }

  /// Normalizes parser output. See the class documentation.
  static List<NormalizedCue> normalize(Iterable<RawCue> raw) {
    final indexed = <_Indexed>[];
    var order = 0;
    for (final cue in raw) {
      final normalized = normalizeCue(cue);
      if (normalized != null) indexed.add(_Indexed(order, normalized));
      order++;
    }
    indexed.sort((a, b) {
      final byStart = a.cue.start.compareTo(b.cue.start);
      return byStart != 0 ? byStart : a.order.compareTo(b.order);
    });

    final seen = <String>{};
    final result = <NormalizedCue>[];
    for (final entry in indexed) {
      final cue = entry.cue;
      final key = '${cue.start.inMicroseconds}|${cue.end.inMicroseconds}|'
          '${normalizeForKey(cue.text)}';
      if (seen.add(key)) result.add(cue);
    }
    return result;
  }

  /// Normalizes one cue, or returns null when nothing visible is left.
  static NormalizedCue? normalizeCue(RawCue raw) {
    final markup = _stripMarkup(raw.text);
    final lines = <CueLine>[];
    for (final line in normalizeForKey(markup.text).split('\n')) {
      if (line.isEmpty) continue;
      final dash = _speakerDash.firstMatch(line);
      if (dash != null) {
        final rest = line.substring(dash.end).trim();
        if (rest.isNotEmpty) lines.add(CueLine(rest, speakerDash: true));
      } else {
        lines.add(CueLine(line));
      }
    }
    if (lines.isEmpty) return null;

    final sdhOnly = lines.every((line) => _sdhLine.hasMatch(line.text));
    final lyrics = lines.any((line) => _lyrics.hasMatch(line.text));
    final flags = raw.hints.union(CueFlags(
      italicAll: markup.italicAll,
      top: markup.top,
      sdhOnly: sdhOnly,
      lyrics: lyrics,
    ));
    return NormalizedCue(
      start: raw.start,
      end: raw.end,
      lines: lines,
      flags: flags,
    );
  }

  /// A hyphen, or an en/em dash followed by a space, at the start of a line.
  /// Not `--`, not a negative number.
  static final RegExp _speakerDash = RegExp(r'^(?:-(?![-\d])|[‐–—](?=\s))\s*');

  /// A whole line in square brackets or parentheses.
  static final RegExp _sdhLine = RegExp(r'^(\[[^\]]*\]|\([^)]*\))$');

  static final RegExp _lyrics = RegExp('[♪♫]');

  /// Inline markup: HTML-like tags (`<i>`, `</font>`, `<v Bob>`,
  /// `<c.yellow>`, `<00:00:01.000>`) and `{\...}` override blocks. A `<`
  /// that does not open such a tag is left alone.
  static final RegExp _markup =
      RegExp(r'<\/?(?:[a-zA-Z][^<>]*|\d[\d:.]*)>|\{\\[^}]*\}');
  static final RegExp _italicOpen =
      RegExp(r'^<i(\s[^>]*)?>$', caseSensitive: false);
  static final RegExp _italicClose = RegExp(r'^</i\s*>$', caseSensitive: false);
  static final RegExp _assItalic = RegExp(r'\\i(\d*)(?![a-zA-Z])');
  static final RegExp _assTop = RegExp(r'\\an[789]');

  static _Markup _stripMarkup(String text) {
    final out = StringBuffer();
    var italic = false;
    var sawVisible = false;
    var allItalic = true;
    var top = false;

    void addText(String segment) {
      if (segment.isEmpty) return;
      final plain = _decodeEntities(
          segment.replaceAll(r'\N', '\n').replaceAll(r'\h', ' '));
      if (removeInvisibleCharacters(plain).trim().isNotEmpty) {
        sawVisible = true;
        if (!italic) allItalic = false;
      }
      out.write(plain);
    }

    var cursor = 0;
    for (final match in _markup.allMatches(text)) {
      addText(text.substring(cursor, match.start));
      cursor = match.end;
      final tag = match.group(0)!;
      if (_italicOpen.hasMatch(tag)) {
        italic = true;
      } else if (_italicClose.hasMatch(tag)) {
        italic = false;
      } else if (tag.startsWith('{')) {
        for (final it in _assItalic.allMatches(tag)) {
          italic = it.group(1)! != '0' && it.group(1)!.isNotEmpty;
        }
        if (_assTop.hasMatch(tag)) top = true;
      }
    }
    addText(text.substring(cursor));
    return _Markup(out.toString(), sawVisible && allItalic, top);
  }

  static final RegExp _entity =
      RegExp(r'&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);');
  static const Map<String, String> _namedEntities = <String, String>{
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'apos': "'",
    'nbsp': '\u00A0',
    'lrm': '\u200E',
    'rlm': '\u200F',
    'hellip': '…',
    'ndash': '–',
    'mdash': '—',
    'lsquo': '‘',
    'rsquo': '’',
    'ldquo': '“',
    'rdquo': '”',
  };

  static String _decodeEntities(String text) {
    if (!text.contains('&')) return text;
    return text.replaceAllMapped(_entity, (match) {
      final body = match.group(1)!;
      int? code;
      if (body.startsWith('#x') || body.startsWith('#X')) {
        code = int.tryParse(body.substring(2), radix: 16);
      } else if (body.startsWith('#')) {
        code = int.tryParse(body.substring(1));
      } else {
        final named = _namedEntities[body.toLowerCase()];
        if (named != null) return named;
      }
      if (code == null ||
          code <= 0 ||
          code > 0x10FFFF ||
          (code >= 0xD800 && code <= 0xDFFF)) {
        return match.group(0)!;
      }
      return String.fromCharCode(code);
    });
  }
}

class _Indexed {
  const _Indexed(this.order, this.cue);

  final int order;
  final NormalizedCue cue;
}

class _Markup {
  const _Markup(this.text, this.italicAll, this.top);

  final String text;
  final bool italicAll;
  final bool top;
}
