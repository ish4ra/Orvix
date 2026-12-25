// The outside services AI Sinhala V2 talks to, answering as the real ones do.

import 'dart:convert';
import 'dart:io';

import 'local_internet.dart';
import 'local_orvix_cloud.dart';

/// An English subtitle file: one cue every three seconds, two seconds long,
/// starting at 0:01.
String englishSrt({required int cues}) {
  String time(int seconds) => '00:${(seconds ~/ 60).toString().padLeft(2, '0')}:'
      '${(seconds % 60).toString().padLeft(2, '0')},000';
  return [
    for (var i = 0; i < cues; i++)
      '${i + 1}\n${time(i * 3 + 1)} --> ${time(i * 3 + 3)}\n'
          'This is what they say, ${_words[i % 10]} ${_words[i ~/ 10 % 10]}.\n',
  ].join('\n');
}

const _words = [
  'morning', 'river', 'window', 'garden', 'letter', //
  'doctor', 'kitchen', 'summer', 'bridge', 'mirror',
];

/// The OpenSubtitles addon hosts, with one English subtitle for the title.
class LocalOpenSubtitles {
  LocalOpenSubtitles(LocalInternet internet, {required this.srt}) {
    internet
      ..host('opensubtitles-v3.strem.io', (request, response) {
        searches.add(request);
        replyJson(response, {
          'subtitles': [
            if (srt != null)
              {
                'id': '1954677189',
                'url': 'https://subs5.strem.io/en/download/file/1954677189',
                'SubEncoding': 'UTF-8',
                'lang': 'eng',
                'm': 'i',
                'g': '0',
              },
          ],
        });
      })
      ..host('opensubtitles.strem.io',
          (request, response) => replyJson(response, {'subtitles': <Object>[]}))
      ..host('subs5.strem.io', (request, response) {
        downloads.add(request);
        replyText(response, srt ?? '', status: srt == null ? 404 : 200);
      });
  }

  /// The subtitle file, or null when the title has none.
  String? srt;
  final List<WireRequest> searches = [];
  final List<WireRequest> downloads = [];
}

/// The Sinhala every local translation service gives for prompt item [id].
/// Items count from 1, so this is the line of the [id]th cue.
String sinhalaFor(int id) => 'මෙය සිංහල පරිවර්තනයකි ($id)';

/// Answers each item of a translation prompt with `<id>|<Sinhala>`.
List<String> _translate(String prompt) => [
      for (final match in RegExp(r'^(\d+)\|', multiLine: true)
          .allMatches(prompt.split('ITEMS:\n').last))
        '${match[1]}|${sinhalaFor(int.parse(match[1]!))}\n',
    ];

/// Google's Gemini endpoint. Accepts [key] only and answers every item of
/// the prompt with [sinhalaFor], streamed as `streamGenerateContent` does.
class LocalGemini {
  LocalGemini(LocalInternet internet, {required this.key}) {
    internet.host('generativelanguage.googleapis.com', _serve);
  }

  String key;
  final List<WireRequest> requests = [];

  void _serve(WireRequest request, HttpResponse response) {
    requests.add(request);
    if (request.headers['x-goog-api-key'] != key) {
      return replyJson(
        response,
        {
          'error': {
            'code': 400,
            'message': 'API key not valid. Please pass a valid API key.',
            'status': 'INVALID_ARGUMENT',
            'details': [
              {
                '@type': 'type.googleapis.com/google.rpc.ErrorInfo',
                'reason': 'API_KEY_INVALID',
                'domain': 'googleapis.com',
              },
            ],
          },
        },
        status: 400,
      );
    }
    if (!request.url.path.endsWith(':streamGenerateContent')) {
      return replyJson(response, _chunk('OK', done: true));
    }
    final contents = (request.json as Map)['contents'] as List;
    final prompt = ((contents.single as Map)['parts'] as List).single as Map;
    final lines = _translate('${prompt['text']}');
    response.headers.set('content-type', 'text/event-stream');
    for (var i = 0; i < lines.length; i++) {
      final chunk = jsonEncode(_chunk(lines[i], done: i == lines.length - 1));
      response.add(utf8.encode('data: $chunk\r\n\r\n'));
    }
  }

  static Map<String, Object?> _chunk(String text, {bool done = false}) => {
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': text},
              ],
              'role': 'model',
            },
            if (done) 'finishReason': 'STOP',
            'index': 0,
          },
        ],
        'modelVersion': 'gemini-3.1-flash-lite',
      };
}

/// An OpenAI-compatible chat completions API at [host], as Groq, OpenRouter
/// and local LLM servers offer it. With a [key] it accepts no other.
class LocalChatCompletions {
  LocalChatCompletions(LocalInternet internet, String host, {this.key}) {
    internet.host(host, _serve);
  }

  String? key;
  final List<WireRequest> requests = [];

  void _serve(WireRequest request, HttpResponse response) {
    requests.add(request);
    if (key != null && request.bearer != key) {
      return replyJson(
        response,
        {
          'error': {
            'message': 'Invalid API Key',
            'type': 'invalid_request_error',
            'code': 'invalid_api_key',
          },
        },
        status: 401,
      );
    }
    final body = request.json as Map;
    if (body['stream'] != true) {
      return replyJson(response, {
        'object': 'chat.completion',
        'choices': [
          {
            'index': 0,
            'message': {'role': 'assistant', 'content': 'OK'},
            'finish_reason': 'stop',
          },
        ],
      });
    }
    response.headers.set('content-type', 'text/event-stream');
    void send(Map<String, Object?> delta, [String? finish]) =>
        response.add(utf8.encode('data: ${jsonEncode({
              'object': 'chat.completion.chunk',
              'choices': [
                {'index': 0, 'delta': delta, 'finish_reason': finish},
              ],
            })}\n\n'));
    final prompt = (body['messages'] as List).last as Map;
    for (final line in _translate('${prompt['content']}')) {
      send({'content': line});
    }
    send(const {}, 'stop');
    response.add(utf8.encode('data: [DONE]\n\n'));
  }
}

/// The `translate-subtitle-si` answers the app can meet in production. The
/// bodies are what the function in this repository sends (see its tests).
extension LocalManagedTranslation on LocalOrvixCloud {
  /// The subtitle lookups besides OpenSubtitles, with nothing to offer.
  void subtitleHosts() {
    functions['subdl-transcript'] =
        (request, response) => replyJson(response, {'candidates': <Object>[]});
    internet.host(
        'api.introdb.app', (request, response) => response.statusCode = 404);
  }

  /// V2 works. It answers each line of a signed-in user with [sinhalaFor].
  void managedWorking() =>
      functions['translate-subtitle-si'] = (request, response) {
        if (!isSignedIn(request)) {
          return replyJson(response, {'error': 'auth_required'}, status: 401);
        }
        final body = request.json as Map;
        if (body['probe'] == true) return replyJson(response, {'ok': true});
        response.headers.set('content-type', 'text/event-stream');
        void send(String event) => response.add(utf8.encode('$event\n\n'));
        for (final item in body['items'] as List) {
          final id = '${(item as Map)['id']}';
          send('data: $id|${sinhalaFor(int.parse(id))}');
        }
        send('data: [DONE]');
      };

  /// V2 is deployed, but the quota storage its README asks for does not
  /// exist yet: every V2 request fails closed.
  void managedWithoutQuotaStorage() =>
      functions['translate-subtitle-si'] = (request, response) {
        if (!isSignedIn(request)) {
          return replyJson(response, {'error': 'auth_required'}, status: 401);
        }
        replyJson(response, {'error': 'quota_unavailable'}, status: 503);
      };

  /// Only the older version of the function is deployed: it does not know
  /// `v: 2` bodies.
  void managedWithoutV2() =>
      functions['translate-subtitle-si'] = (request, response) =>
          replyJson(response, {'error': 'invalid_text'}, status: 400);
}
