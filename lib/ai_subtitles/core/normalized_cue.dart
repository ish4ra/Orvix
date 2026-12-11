import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Characters that are never visible subtitle text: C0 controls other than
/// a line break, DEL, C1 controls, the zero-width space (U+200B), the word
/// joiner (U+2060) and the BOM (U+FEFF).
///
/// The zero-width non-joiner (U+200C) and zero-width joiner (U+200D) are
/// deliberately kept: Sinhala needs them for conjuncts such as ශ්‍රී and ක්‍ර.
final RegExp invisibleSubtitleCharacters =
    RegExp('[\u0000-\u0009\u000B-\u001F\u007F-\u009F\u200B\u2060\uFEFF]');

/// Removes [invisibleSubtitleCharacters] from [text].
String removeInvisibleCharacters(String text) =>
    text.replaceAll(invisibleSubtitleCharacters, '');

final RegExp _horizontalSpace = RegExp('[ \t\u00A0\u2000-\u200A\u202F\u3000]+');

/// Canonical form of cue text for cache keys and duplicate detection:
/// line endings unified, tabs turned into spaces, invisible characters
/// removed, runs of spaces collapsed, every line trimmed and empty lines dropped.
///
/// Case, punctuation and the Sinhala joiners U+200C/U+200D are preserved:
/// they can change the meaning or the rendering of a line.
String normalizeForKey(String text) {
  // Tabs are C0 controls: turn them into spaces before invisible characters
  // are removed, so words separated only by a tab stay apart.
  final unified = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\t', ' ');
  return removeInvisibleCharacters(unified)
      .split('\n')
      .map((line) => line.replaceAll(_horizontalSpace, ' ').trim())
      .where((line) => line.isNotEmpty)
      .join('\n');
}

/// One displayed line of a cue.
class CueLine {
  const CueLine(this.text, {this.speakerDash = false});

  /// The line without its leading speaker dash.
  final String text;

  /// Whether the line began with a speaker dash (`- Who's there?`).
  final bool speakerDash;

  /// The line as displayed, with the speaker dash restored.
  String get display => speakerDash ? '- $text' : text;

  @override
  bool operator ==(Object other) =>
      other is CueLine &&
      other.text == text &&
      other.speakerDash == speakerDash;

  @override
  int get hashCode => Object.hash(text, speakerDash);

  @override
  String toString() => 'CueLine(${jsonEncode(display)})';
}

/// How a cue should be treated beyond its text.
class CueFlags {
  const CueFlags({
    this.italicAll = false,
    this.sdhOnly = false,
    this.lyrics = false,
    this.top = false,
    this.sign = false,
  });

  static const CueFlags none = CueFlags();

  /// The whole cue is italic (narration, off-screen voices, songs).
  final bool italicAll;

  /// Every line is a sound description such as `[DOOR SLAMS]`.
  final bool sdhOnly;

  /// Sung lyrics (`♪`, or karaoke timing in ASS).
  final bool lyrics;

  /// The author placed the cue at the top of the screen.
  final bool top;

  /// An on-screen sign or typesetting rather than dialogue.
  final bool sign;

  CueFlags copyWith({
    bool? italicAll,
    bool? sdhOnly,
    bool? lyrics,
    bool? top,
    bool? sign,
  }) =>
      CueFlags(
        italicAll: italicAll ?? this.italicAll,
        sdhOnly: sdhOnly ?? this.sdhOnly,
        lyrics: lyrics ?? this.lyrics,
        top: top ?? this.top,
        sign: sign ?? this.sign,
      );

  /// Flags set in either this or [other].
  CueFlags union(CueFlags other) => CueFlags(
        italicAll: italicAll || other.italicAll,
        sdhOnly: sdhOnly || other.sdhOnly,
        lyrics: lyrics || other.lyrics,
        top: top || other.top,
        sign: sign || other.sign,
      );

  @override
  bool operator ==(Object other) =>
      other is CueFlags &&
      other.italicAll == italicAll &&
      other.sdhOnly == sdhOnly &&
      other.lyrics == lyrics &&
      other.top == top &&
      other.sign == sign;

  @override
  int get hashCode => Object.hash(italicAll, sdhOnly, lyrics, top, sign);

  @override
  String toString() {
    final set = <String>[
      if (italicAll) 'italicAll',
      if (sdhOnly) 'sdhOnly',
      if (lyrics) 'lyrics',
      if (top) 'top',
      if (sign) 'sign',
    ];
    return 'CueFlags(${set.join(', ')})';
  }
}

/// An immutable subtitle cue in the V2 engine's single, format-independent
/// shape: timing, displayed lines and flags, with all markup removed.
class NormalizedCue {
  NormalizedCue({
    required this.start,
    required this.end,
    required List<CueLine> lines,
    this.flags = CueFlags.none,
  }) : lines = List<CueLine>.unmodifiable(lines) {
    if (end < start) {
      throw ArgumentError.value(end, 'end', 'must not be before start');
    }
  }

  final Duration start;
  final Duration end;
  final List<CueLine> lines;
  final CueFlags flags;

  Duration get duration => end - start;

  bool get isEmpty => lines.isEmpty;

  /// The displayed text: lines joined by `\n`, speaker dashes restored.
  String get text => lines.map((line) => line.display).join('\n');

  /// SHA-1 (hex) of [normalizeForKey] applied to [text]. It depends only on
  /// the words, never on timing or flags, so the same line shifted in time
  /// or found in another copy of the subtitle has the same key.
  late final String textKey =
      sha1.convert(utf8.encode(normalizeForKey(text))).toString();

  /// Whether [position] falls inside this cue (start inclusive, end
  /// exclusive).
  bool contains(Duration position) => start <= position && position < end;

  /// A copy moved by [offset]. Times below zero are clamped to zero.
  NormalizedCue shifted(Duration offset) {
    Duration clamp(Duration value) =>
        value < Duration.zero ? Duration.zero : value;
    return NormalizedCue(
      start: clamp(start + offset),
      end: clamp(end + offset),
      lines: lines,
      flags: flags,
    );
  }

  NormalizedCue copyWith({
    Duration? start,
    Duration? end,
    List<CueLine>? lines,
    CueFlags? flags,
  }) =>
      NormalizedCue(
        start: start ?? this.start,
        end: end ?? this.end,
        lines: lines ?? this.lines,
        flags: flags ?? this.flags,
      );

  @override
  bool operator ==(Object other) {
    if (other is! NormalizedCue ||
        other.start != start ||
        other.end != end ||
        other.flags != flags ||
        other.lines.length != lines.length) {
      return false;
    }
    for (var i = 0; i < lines.length; i++) {
      if (other.lines[i] != lines[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(start, end, flags, Object.hashAll(lines));

  @override
  String toString() => 'NormalizedCue(${start.inMilliseconds}-'
      '${end.inMilliseconds}ms, ${jsonEncode(text)}, $flags)';
}
