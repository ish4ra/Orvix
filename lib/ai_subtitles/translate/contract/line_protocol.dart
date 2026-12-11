import 'prompt_builder.dart';

/// One translated item read from a model reply.
class ParsedItem {
  const ParsedItem(this.id, this.text);

  /// Item id, lower case (`17`, `17a`).
  final String id;

  /// Unescaped translation; line breaks are `\n`.
  final String text;

  @override
  bool operator ==(Object other) =>
      other is ParsedItem && other.id == id && other.text == text;

  @override
  int get hashCode => Object.hash(id, text);

  @override
  String toString() => 'ParsedItem($id, $text)';
}

/// Incremental parser for the `<id>|<Sinhala>` line protocol.
///
/// Feed it text chunks as they arrive with [add]; it returns every item
/// whose line is complete, so a streamed reply can be shown line by line.
/// A line split across chunks is held until its end arrives; [close]
/// returns the last line if the reply did not end with a newline.
///
/// Lines that are not items (commentary, blank lines, markdown fences) are
/// counted in [ignoredLines] and otherwise skipped. Tolerated around the
/// id: leading spaces, a list bullet, `[17]`, `17.` and spaces around the
/// `|` (or a full-width `｜`).
class LineProtocolParser {
  LineProtocolParser();

  static final RegExp _item = RegExp(
    r'^\s*(?:[-*•]\s*)?\[?(\d{1,6}[A-Za-z]?)\]?\.?\s*[|｜]\s?(.*)$',
  );

  final StringBuffer _partial = StringBuffer();
  int _ignored = 0;
  int _parsed = 0;
  bool _closed = false;

  /// Lines that were not items.
  int get ignoredLines => _ignored;

  /// Items parsed so far.
  int get parsedItems => _parsed;

  /// Parses [chunk] and returns the items it completed.
  List<ParsedItem> add(String chunk) {
    if (_closed) throw StateError('parser is closed');
    if (chunk.isEmpty) return const <ParsedItem>[];
    final items = <ParsedItem>[];
    var start = 0;
    for (var i = 0; i < chunk.length; i++) {
      if (chunk.codeUnitAt(i) != 0x0A) continue;
      _partial.write(chunk.substring(start, i));
      _take(_partial.toString(), items);
      _partial.clear();
      start = i + 1;
    }
    if (start < chunk.length) _partial.write(chunk.substring(start));
    return items;
  }

  /// Ends the reply and returns the item on a last unterminated line.
  List<ParsedItem> close() {
    if (_closed) return const <ParsedItem>[];
    _closed = true;
    final items = <ParsedItem>[];
    if (_partial.isNotEmpty) {
      _take(_partial.toString(), items);
      _partial.clear();
    }
    return items;
  }

  /// Parses a whole reply at once.
  static List<ParsedItem> parseAll(String text) {
    final parser = LineProtocolParser();
    return <ParsedItem>[...parser.add(text), ...parser.close()];
  }

  void _take(String rawLine, List<ParsedItem> into) {
    final line = rawLine.endsWith('\r')
        ? rawLine.substring(0, rawLine.length - 1)
        : rawLine;
    final match = _item.firstMatch(line);
    if (match == null) {
      _ignored++;
      return;
    }
    final text = PromptBuilder.unescapeText(match.group(2)!.trim()).trim();
    into.add(ParsedItem(match.group(1)!.toLowerCase(), text));
    _parsed++;
  }
}
