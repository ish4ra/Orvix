import 'dart:convert';

import 'line_protocol.dart';
import 'prompt_builder.dart';

/// Strict parser for the JSON fallback protocol: an array of
/// `{"id": "<id>", "si": "<Sinhala>"}` objects.
///
/// A surrounding markdown code fence is removed, and an object whose only
/// array is under `items` (what JSON-schema output modes return) is
/// accepted. Anything else throws [FormatException].
class JsonProtocolParser {
  const JsonProtocolParser._();

  static final RegExp _fence =
      RegExp(r'^\s*```[A-Za-z0-9_-]*\s*\n?([\s\S]*?)\n?\s*```\s*$');

  static List<ParsedItem> parse(String reply) {
    var text = reply.trim();
    final fenced = _fence.firstMatch(text);
    if (fenced != null) text = fenced.group(1)!.trim();
    if (text.isEmpty) throw const FormatException('empty JSON reply');

    Object? decoded = jsonDecode(text);
    if (decoded is Map && decoded['items'] is List) {
      decoded = decoded['items'];
    }
    if (decoded is! List) {
      throw const FormatException('JSON reply is not an array');
    }
    final items = <ParsedItem>[];
    for (final element in decoded) {
      if (element is! Map) {
        throw const FormatException('JSON item is not an object');
      }
      final id = element['id'];
      final si = element['si'];
      final idText = id is String
          ? id.trim()
          : id is int
              ? '$id'
              : null;
      if (idText == null || idText.isEmpty || si is! String) {
        throw const FormatException('JSON item needs a string id and si');
      }
      // The model may keep " / " for line breaks in JSON as well.
      items.add(ParsedItem(
          idText.toLowerCase(), PromptBuilder.unescapeText(si.trim()).trim()));
    }
    return items;
  }

  /// The JSON schema of a reply, for providers that support structured
  /// output. Wrapped in an object because several APIs require one.
  static Map<String, Object> responseSchema() => <String, Object>{
        'type': 'object',
        'properties': <String, Object>{
          'items': <String, Object>{
            'type': 'array',
            'items': <String, Object>{
              'type': 'object',
              'properties': <String, Object>{
                'id': <String, Object>{'type': 'string'},
                'si': <String, Object>{'type': 'string'},
              },
              'required': <String>['id', 'si'],
              'additionalProperties': false,
            },
          },
        },
        'required': <String>['items'],
        'additionalProperties': false,
      };
}

/// Picks the reply protocol for the next batch: the line protocol by
/// default, switching to JSON after [malformedLimit] malformed line replies
/// in a row. A clean JSON reply does not switch back; [reset] does.
class ResponseProtocolSelector {
  ResponseProtocolSelector({this.malformedLimit = 2});

  final int malformedLimit;
  int _malformedInRow = 0;
  ResponseProtocol _current = ResponseProtocol.lines;

  ResponseProtocol get current => _current;

  /// Records a reply that could not be parsed in the [current] protocol.
  void recordMalformed() {
    if (_current != ResponseProtocol.lines) return;
    _malformedInRow++;
    if (_malformedInRow >= malformedLimit) _current = ResponseProtocol.json;
  }

  /// Records a reply that parsed.
  void recordClean() {
    if (_current == ResponseProtocol.lines) _malformedInRow = 0;
  }

  void reset() {
    _malformedInRow = 0;
    _current = ResponseProtocol.lines;
  }
}
