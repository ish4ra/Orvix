import 'dart:convert';

/// The encoding a subtitle file was decoded with.
enum SubtitleEncoding { utf8, utf8Bom, utf16le, utf16be, windows1252 }

/// Decoded subtitle text and how it was decoded.
class DecodedSubtitle {
  const DecodedSubtitle(this.text, this.encoding);

  /// The text, without a byte order mark.
  final String text;
  final SubtitleEncoding encoding;
}

/// Turns subtitle file bytes into text without any package beyond the SDK.
///
/// Order of checks:
/// 1. a byte order mark: UTF-8, UTF-16LE or UTF-16BE;
/// 2. otherwise UTF-8, unless more than [windows1252Threshold] of the decoded
///    characters are malformed (U+FFFD that the file did not itself contain),
///    in which case the bytes are read as Windows-1252, the usual encoding of
///    older SRT files.
///
/// UTF-16 without a byte order mark is not detected.
class SubtitleTextDecoder {
  const SubtitleTextDecoder._();

  /// Share of malformed characters above which UTF-8 is abandoned (0.5 %).
  static const double windows1252Threshold = 0.005;

  static DecodedSubtitle decode(List<int> bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return DecodedSubtitle(
        _stripBom(utf8.decode(bytes.sublist(3), allowMalformed: true)),
        SubtitleEncoding.utf8Bom,
      );
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return DecodedSubtitle(
        _stripBom(_utf16(bytes, 2, littleEndian: true)),
        SubtitleEncoding.utf16le,
      );
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return DecodedSubtitle(
        _stripBom(_utf16(bytes, 2, littleEndian: false)),
        SubtitleEncoding.utf16be,
      );
    }

    final text = utf8.decode(bytes, allowMalformed: true);
    if (_malformedShare(bytes, text) > windows1252Threshold) {
      return DecodedSubtitle(
        decodeWindows1252(bytes),
        SubtitleEncoding.windows1252,
      );
    }
    return DecodedSubtitle(_stripBom(text), SubtitleEncoding.utf8);
  }

  /// Windows-1252 as browsers decode it (WHATWG): bytes 0x80–0x9F map to
  /// typographic characters, and the five bytes that Windows-1252 leaves
  /// undefined map to the matching C1 control, which cue cleanup removes.
  static String decodeWindows1252(List<int> bytes) {
    final codes = List<int>.filled(bytes.length, 0);
    for (var i = 0; i < bytes.length; i++) {
      final byte = bytes[i] & 0xFF;
      codes[i] = byte >= 0x80 && byte <= 0x9F ? _cp1252High[byte - 0x80] : byte;
    }
    return String.fromCharCodes(codes);
  }

  /// Windows-1252 code points for bytes 0x80–0x9F.
  static const List<int> _cp1252High = <int>[
    0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
    0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
    0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
  ];

  static String _utf16(List<int> bytes, int from,
      {required bool littleEndian}) {
    final units = <int>[];
    for (var i = from; i + 1 < bytes.length; i += 2) {
      final a = bytes[i] & 0xFF;
      final b = bytes[i + 1] & 0xFF;
      units.add(littleEndian ? a | (b << 8) : (a << 8) | b);
    }
    return String.fromCharCodes(units);
  }

  static String _stripBom(String text) =>
      text.startsWith('\uFEFF') ? text.substring(1) : text;

  /// Share of characters in [decoded] that are U+FFFD produced by malformed
  /// input, not U+FFFD written in the file (UTF-8 bytes EF BF BD).
  static double _malformedShare(List<int> bytes, String decoded) {
    if (decoded.isEmpty) return 0;
    var replacements = 0;
    var characters = 0;
    for (final rune in decoded.runes) {
      characters++;
      if (rune == 0xFFFD) replacements++;
    }
    if (replacements == 0) return 0;
    var literal = 0;
    for (var i = 0; i + 2 < bytes.length; i++) {
      if (bytes[i] == 0xEF && bytes[i + 1] == 0xBF && bytes[i + 2] == 0xBD) {
        literal++;
        i += 2;
      }
    }
    final malformed = replacements - literal;
    return malformed <= 0 ? 0 : malformed / characters;
  }
}
