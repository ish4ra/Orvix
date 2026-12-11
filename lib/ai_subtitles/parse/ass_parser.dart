import '../core/normalized_cue.dart';
import 'raw_cue.dart';

/// An ASS/SSA parser that reads the `Format:` lines instead of assuming
/// column positions.
///
/// - `Comment:` events are dropped.
/// - Text drawn in vector drawing mode (`\p1`–`\p9` until `\p0`) is dropped,
///   and an event left with no text is dropped with it.
/// - Override blocks (`{...}`) are removed, including karaoke `\k`, `\kf`,
///   `\ko` and `\K`. `\N` becomes a line break, `\n` a space (a soft break
///   only in wrap style 2) and `\h` a space.
/// - Classification goes into [RawCue.hints]:
///   `italicAll` when every visible part is italic (style or `\i1`);
///   `top` for `\an7`–`\an9`, legacy `\a5`–`\a7`, or a top-aligned style;
///   `sign` for `\pos`/`\move` or a sign-like style or actor name;
///   `lyrics` for karaoke timing tags.
class AssParser {
  const AssParser._();

  /// Event columns assumed when the file has no `Format:` line in
  /// `[Events]` (the ASS v4+ default).
  static const List<String> defaultEventFormat = <String>[
    'layer', 'start', 'end', 'style', 'name', //
    'marginl', 'marginr', 'marginv', 'effect', 'text',
  ];

  static final RegExp _override = RegExp(r'\{([^}]*)\}');
  static final RegExp _drawing = RegExp(r'\\p(\d+)');
  static final RegExp _italic = RegExp(r'\\i(\d*)(?![a-zA-Z])');
  static final RegExp _resetStyle = RegExp(r'\\r(?![a-zA-Z])');
  static final RegExp _numpadAlign = RegExp(r'\\an(\d)');
  static final RegExp _legacyAlign = RegExp(r'\\a(\d+)');
  static final RegExp _position = RegExp(r'\\(?:pos|move)\s*\(');
  static final RegExp _karaoke = RegExp(r'\\(?:k|kf|ko|K)\d');

  /// Style or actor names that mark typesetting rather than dialogue.
  static final RegExp _signName = RegExp(
    r'(^|[^a-z])(signs?|typeset(ting)?|ts|screen|insert|note|title ?card)'
    r'([^a-z]|$)',
    caseSensitive: false,
  );

  static List<RawCue> parse(String input) {
    final styles = <String, _AssStyle>{};
    List<String>? styleFormat;
    List<String>? eventFormat;
    var section = '';
    var v4Plus = true;
    final cues = <RawCue>[];

    for (final rawLine in normalizeLineEndings(input).split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith(';') || line.startsWith('!:')) {
        continue;
      }
      if (line.startsWith('[') && line.endsWith(']')) {
        section = line.toLowerCase();
        if (section == '[v4 styles]') v4Plus = false;
        continue;
      }
      final colon = line.indexOf(':');
      if (colon <= 0) continue;
      final key = line.substring(0, colon).trim().toLowerCase();
      final value = line.substring(colon + 1).trimLeft();

      if (section == '[events]' || (section.isEmpty && key == 'dialogue')) {
        if (key == 'format') {
          eventFormat = _columns(value);
        } else if (key == 'dialogue') {
          final cue = _event(value, eventFormat ?? defaultEventFormat, styles);
          if (cue != null) cues.add(cue);
        }
        // 'comment', 'picture', 'sound', 'movie', 'command' are ignored.
      } else if (section.endsWith('styles]')) {
        if (key == 'format') {
          styleFormat = _columns(value);
        } else if (key == 'style' && styleFormat != null) {
          final style = _AssStyle.parse(value, styleFormat, v4Plus: v4Plus);
          if (style != null) styles[style.name.toLowerCase()] = style;
        }
      }
    }
    return cues;
  }

  static List<String> _columns(String value) => value
      .split(',')
      .map((column) => column.trim().toLowerCase())
      .toList(growable: false);

  /// Splits [payload] into [count] fields; the last one (the text) keeps any
  /// commas.
  static List<String> _fields(String payload, int count) {
    final parts = <String>[];
    var from = 0;
    for (var i = 0; i < payload.length && parts.length < count - 1; i++) {
      if (payload.codeUnitAt(i) == 0x2C) {
        parts.add(payload.substring(from, i));
        from = i + 1;
      }
    }
    parts.add(payload.substring(from));
    return parts;
  }

  static RawCue? _event(
    String payload,
    List<String> format,
    Map<String, _AssStyle> styles,
  ) {
    final fields = _fields(payload, format.length);
    if (fields.length < format.length) return null;
    String field(String name) {
      final index = format.indexOf(name);
      return index < 0 ? '' : fields[index].trim();
    }

    final textIndex = format.indexOf('text');
    if (textIndex < 0) return null;
    final start = parseSubtitleTimestamp(field('start'));
    final end = parseSubtitleTimestamp(field('end'));
    if (start == null || end == null || end <= start) return null;

    final styleName = field('style').replaceFirst(RegExp(r'^\*'), '');
    final style = styles[styleName.toLowerCase()] ?? styles['default'];
    final actor = field('name').isNotEmpty ? field('name') : field('actor');

    final rendered = _render(fields[textIndex], style);
    if (rendered.text.trim().isEmpty) return null;

    final sign = rendered.positioned ||
        _signName.hasMatch(styleName) ||
        _signName.hasMatch(actor);
    return RawCue(
      start: start,
      end: end,
      text: rendered.text,
      hints: CueFlags(
        italicAll: rendered.italicAll,
        top: rendered.top ?? (style?.top ?? false),
        sign: sign,
        lyrics: rendered.karaoke,
      ),
    );
  }

  static _Rendered _render(String text, _AssStyle? style) {
    final out = StringBuffer();
    final styleItalic = style?.italic ?? false;
    var italic = styleItalic;
    var drawing = false;
    var sawVisible = false;
    var allItalic = true;
    bool? top;
    var positioned = false;
    var karaoke = false;

    void addText(String segment) {
      if (drawing || segment.isEmpty) return;
      final plain = segment
          .replaceAll(r'\N', '\n')
          .replaceAll(r'\n', ' ')
          .replaceAll(r'\h', '\u00A0');
      if (plain.trim().isNotEmpty) {
        sawVisible = true;
        if (!italic) allItalic = false;
      }
      out.write(plain);
    }

    var cursor = 0;
    for (final match in _override.allMatches(text)) {
      addText(text.substring(cursor, match.start));
      cursor = match.end;
      final tags = match.group(1)!;
      // Tags apply in order inside one block; the last of each kind wins.
      for (final tag in RegExp(r'\\[^\\]*').allMatches(tags)) {
        final t = tag.group(0)!;
        final draw = _drawing.matchAsPrefix(t);
        if (draw != null) {
          drawing = (int.tryParse(draw.group(1)!) ?? 0) > 0;
          continue;
        }
        final it = _italic.matchAsPrefix(t);
        if (it != null) {
          final value = it.group(1)!;
          italic = value.isEmpty ? styleItalic : value != '0';
          continue;
        }
        if (_resetStyle.matchAsPrefix(t) != null) {
          italic = styleItalic;
          continue;
        }
        final an = _numpadAlign.matchAsPrefix(t);
        if (an != null) {
          top = _numpadTop(int.tryParse(an.group(1)!) ?? 2);
          continue;
        }
        final a = _legacyAlign.matchAsPrefix(t);
        if (a != null) {
          top = _legacyTop(int.tryParse(a.group(1)!) ?? 2);
          continue;
        }
        if (_position.matchAsPrefix(t) != null) positioned = true;
        if (_karaoke.matchAsPrefix(t) != null) karaoke = true;
      }
    }
    addText(text.substring(cursor));

    return _Rendered(
      text: out.toString(),
      italicAll: sawVisible && allItalic,
      top: top,
      positioned: positioned,
      karaoke: karaoke,
    );
  }

  static bool _numpadTop(int alignment) => alignment >= 7 && alignment <= 9;

  /// SSA v4 alignment: 1–3 bottom, 5–7 top, 9–11 middle.
  static bool _legacyTop(int alignment) => alignment >= 5 && alignment <= 7;
}

class _Rendered {
  const _Rendered({
    required this.text,
    required this.italicAll,
    required this.top,
    required this.positioned,
    required this.karaoke,
  });

  final String text;
  final bool italicAll;
  final bool? top;
  final bool positioned;
  final bool karaoke;
}

class _AssStyle {
  const _AssStyle({
    required this.name,
    required this.italic,
    required this.top,
  });

  final String name;
  final bool italic;
  final bool top;

  static _AssStyle? parse(
    String value,
    List<String> format, {
    required bool v4Plus,
  }) {
    final fields = value.split(',');
    String field(String name) {
      final index = format.indexOf(name);
      return index < 0 || index >= fields.length ? '' : fields[index].trim();
    }

    final name = field('name');
    if (name.isEmpty) return null;
    final alignment = int.tryParse(field('alignment')) ?? 2;
    final italicValue = int.tryParse(field('italic')) ?? 0;
    return _AssStyle(
      name: name,
      italic: italicValue != 0,
      top: v4Plus
          ? AssParser._numpadTop(alignment)
          : AssParser._legacyTop(alignment),
    );
  }
}
