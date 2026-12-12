import 'dart:convert';

import '../../core/normalized_cue.dart';
import '../../parse/cue_normalizer.dart';
import '../../parse/srt_parser.dart';

/// Parses SRT text that arrives in pieces (HTTP chunks, a growing file).
///
/// A cue's text ends at its first blank line, so everything before the last
/// blank line seen is made of complete cues and is parsed with the Phase 1
/// [SrtParser]; the rest waits for more text. Bytes go through a chunked
/// UTF-8 decoder, so a character split between chunks is decoded whole.
///
/// Cue times are moved by [rebase] (subtract the container's start time
/// when FFmpeg was run with `-copyts`).
class SrtStreamParser {
  SrtStreamParser({this.rebase = Duration.zero}) {
    _decoder = const Utf8Decoder(allowMalformed: true)
        .startChunkedConversion(_StringSink(_text));
  }

  /// Subtracted from every cue time; cues that would start before zero are
  /// clamped to zero.
  Duration rebase;

  final StringBuffer _text = StringBuffer();
  late final ByteConversionSink _decoder;
  String _pending = '';
  bool _closed = false;

  /// Feeds raw bytes; returns the cues completed by them.
  List<NormalizedCue> addBytes(List<int> bytes) {
    if (_closed) return const <NormalizedCue>[];
    _decoder.add(bytes);
    return _drain(final_: false);
  }

  /// Feeds decoded text; returns the cues completed by it.
  List<NormalizedCue> addText(String text) {
    if (_closed) return const <NormalizedCue>[];
    _text.write(text);
    return _drain(final_: false);
  }

  /// The input ended: returns whatever cues are left.
  List<NormalizedCue> close() {
    if (_closed) return const <NormalizedCue>[];
    _decoder.close();
    _closed = true;
    return _drain(final_: true);
  }

  List<NormalizedCue> _drain({required bool final_}) {
    if (_text.isNotEmpty) {
      _pending += _text.toString();
      _text.clear();
    }
    if (_pending.isEmpty) return const <NormalizedCue>[];
    // A lone CR at the end may be the first half of a CRLF.
    var normalized = _pending;
    var heldCr = '';
    if (!final_ && normalized.endsWith('\r')) {
      heldCr = '\r';
      normalized = normalized.substring(0, normalized.length - 1);
    }
    normalized = normalized.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final String complete;
    if (final_) {
      complete = normalized;
      _pending = '';
    } else {
      final cut = normalized.lastIndexOf('\n\n');
      if (cut < 0) {
        _pending = normalized + heldCr;
        return const <NormalizedCue>[];
      }
      complete = normalized.substring(0, cut + 2);
      _pending = normalized.substring(cut + 2) + heldCr;
    }
    final cues = CueNormalizer.normalize(SrtParser.parse(complete));
    if (rebase == Duration.zero) return cues;
    return <NormalizedCue>[for (final cue in cues) cue.shifted(-rebase)];
  }
}

class _StringSink implements Sink<String> {
  _StringSink(this._buffer);

  final StringBuffer _buffer;

  @override
  void add(String data) => _buffer.write(data);

  @override
  void close() {}
}
