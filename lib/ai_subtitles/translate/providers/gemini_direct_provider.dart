import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/cancel_token.dart';
import '../contract/json_protocol.dart';
import '../contract/line_protocol.dart';
import '../contract/prompt_builder.dart';
import '../provider.dart';
import '../provider_config.dart';
import '../validation/error_taxonomy.dart';
import 'http_support.dart';

/// Google Gemini called directly with the user's own API key (BYOK).
///
/// - Streams with `:streamGenerateContent?alt=sse` and emits each
///   `<id>|<Sinhala>` line as soon as it is complete.
/// - Uses `:generateContent` with a JSON response schema for the JSON
///   fallback protocol and for [probe].
/// - Sends the key only in the `x-goog-api-key` header, never in the URL.
/// - Asks for minimal thinking and relaxes the standard harm-category
///   filters (`BLOCK_NONE`), as film dialogue routinely contains violence
///   and strong language; a remaining refusal is reported as
///   [ErrorClass.refusal].
class GeminiDirectProvider implements SubtitleTranslationProvider {
  GeminiDirectProvider({
    required String apiKey,
    this.model = defaultModel,
    String endpoint = defaultEndpoint,
    this.temperature = 0.3,
    ProviderHttp? http,
  })  : _apiKey = apiKey,
        _base = EndpointPolicy.validate(endpoint),
        _http = http ?? ProviderHttp() {
    if (!_modelName.hasMatch(model)) {
      throw const ProviderConfigException('invalid Gemini model name');
    }
    _http.redactor.registerSecret(apiKey);
  }

  static const String defaultEndpoint =
      'https://generativelanguage.googleapis.com/v1beta';
  static const String defaultModel = 'gemini-3.1-flash-lite';

  static final RegExp _modelName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

  static const List<String> _harmCategories = <String>[
    'HARM_CATEGORY_HARASSMENT',
    'HARM_CATEGORY_HATE_SPEECH',
    'HARM_CATEGORY_SEXUALLY_EXPLICIT',
    'HARM_CATEGORY_DANGEROUS_CONTENT',
  ];

  final String _apiKey;
  final Uri _base;
  final ProviderHttp _http;
  final String model;
  final double temperature;

  @override
  ProviderDescriptor get descriptor => const ProviderDescriptor(
        kind: ProviderKind.geminiDirect,
        id: 'gemini',
        displayName: 'Google Gemini (your key)',
        supportsJsonSchema: true,
      );

  Uri _url(String method, {bool sse = false}) {
    final path = '${_base.path}/models/$model:$method';
    return _base.replace(
      path: path,
      queryParameters: sse ? <String, String>{'alt': 'sse'} : null,
    );
  }

  Map<String, String> get _headers => <String, String>{
        'x-goog-api-key': _apiKey,
        'Content-Type': 'application/json; charset=utf-8',
      };

  Map<String, Object> _thinkingConfig() {
    // Gemini 2.x takes a token budget; later models take a level.
    if (model.startsWith('gemini-2.')) {
      return model.contains('pro')
          ? const <String, Object>{'thinkingBudget': 128}
          : const <String, Object>{'thinkingBudget': 0};
    }
    return const <String, Object>{'thinkingLevel': 'minimal'};
  }

  /// The request body for [request].
  Map<String, Object> buildBody(TranslationRequest request) {
    final json = request.protocol == ResponseProtocol.json;
    return <String, Object>{
      'systemInstruction': <String, Object>{
        'parts': <Object>[
          <String, Object>{'text': request.prompt.system},
        ],
      },
      'contents': <Object>[
        <String, Object>{
          'role': 'user',
          'parts': <Object>[
            <String, Object>{'text': request.prompt.user},
          ],
        },
      ],
      'safetySettings': <Object>[
        for (final category in _harmCategories)
          <String, String>{'category': category, 'threshold': 'BLOCK_NONE'},
      ],
      'generationConfig': <String, Object>{
        'temperature': temperature,
        'candidateCount': 1,
        if (request.maxOutputTokens != null)
          'maxOutputTokens': request.maxOutputTokens!,
        'thinkingConfig': _thinkingConfig(),
        if (json) 'responseMimeType': 'application/json',
        if (json) 'responseJsonSchema': JsonProtocolParser.responseSchema(),
      },
    };
  }

  http.Request _post(Uri url, Map<String, Object> body) =>
      http.Request('POST', url)
        ..headers.addAll(_headers)
        ..body = jsonEncode(body);

  @override
  Stream<TranslatedItem> translate(TranslationRequest request) {
    final body = buildBody(request);
    final gate = ItemGate(request.items);
    if (request.protocol == ResponseProtocol.json) {
      return _http.run(
        label: 'gemini json',
        request: () => _post(_url('generateContent'), body),
        cancel: request.cancel,
        timeout: request.timeout,
        onSuccess: (response, stream, emit) async {
          final text = await readBounded(stream, limit: 4 * 1024 * 1024);
          final reply = _Reply()..absorb(jsonDecode(text));
          final refusal = reply.refusal;
          if (refusal != null) {
            emit(BatchFailed(refusal));
            return;
          }
          final items = JsonProtocolParser.parse(reply.text.toString());
          for (final item in items) {
            emit(gate.admit(item));
          }
          if (gate.acceptedCount == 0) {
            emit(const BatchFailed(ClassifiedError(ErrorClass.malformed,
                message: 'no items in reply')));
          }
        },
      );
    }
    return _http.run(
      label: 'gemini stream',
      request: () => _post(_url('streamGenerateContent', sse: true), body),
      cancel: request.cancel,
      timeout: request.timeout,
      onSuccess: (response, stream, emit) async {
        final parser = LineProtocolParser();
        final reply = _Reply();
        await for (final event in decodeSse(stream)) {
          final data = event.data.trim();
          if (data.isEmpty || data == '[DONE]') continue;
          final decoded = jsonDecode(data);
          if (decoded is Map && decoded['error'] is Map) {
            final error = decoded['error'] as Map;
            final status = error['code'];
            emit(BatchFailed(_http.classify(
                status is int ? status : 500, data, const <String, String>{})));
            return;
          }
          final before = reply.text.length;
          reply.absorb(decoded);
          final added = reply.text.toString().substring(before);
          for (final item in parser.add(added)) {
            emit(gate.admit(item));
          }
        }
        for (final item in parser.close()) {
          emit(gate.admit(item));
        }
        final refusal = reply.refusal;
        if (refusal != null) {
          emit(BatchFailed(refusal));
        } else if (gate.acceptedCount == 0) {
          emit(const BatchFailed(ClassifiedError(ErrorClass.malformed,
              message: 'no items in reply')));
        }
      },
    );
  }

  @override
  Future<ProbeResult> probe({CancelToken? cancel}) async {
    final watch = Stopwatch()..start();
    try {
      final result = await _http.fetch(
        request: () => _post(_url('generateContent'), <String, Object>{
          'contents': <Object>[
            <String, Object>{
              'role': 'user',
              'parts': <Object>[
                <String, Object>{'text': 'Reply with the single word OK.'},
              ],
            },
          ],
          'generationConfig': <String, Object>{
            'maxOutputTokens': 16,
            'thinkingConfig': _thinkingConfig(),
          },
        }),
        cancel: cancel ?? CancelToken.none,
        timeout: const Duration(seconds: 20),
      );
      if (result.status < 200 || result.status >= 300) {
        return ProbeResult(
            ok: false,
            error: _http.classify(result.status, result.body, result.headers),
            latency: watch.elapsed);
      }
      return ProbeResult(ok: true, latency: watch.elapsed, model: model);
    } on TranslationFailure catch (failure) {
      return ProbeResult(
          ok: false, error: failure.error, latency: watch.elapsed);
    }
  }
}

/// Accumulates Gemini response chunks.
class _Reply {
  final StringBuffer text = StringBuffer();
  String? blockReason;
  String? finishReason;

  void absorb(Object? chunk) {
    if (chunk is List) {
      for (final part in chunk) {
        absorb(part);
      }
      return;
    }
    if (chunk is! Map) return;
    final feedback = chunk['promptFeedback'];
    if (feedback is Map && feedback['blockReason'] is String) {
      blockReason = feedback['blockReason'] as String;
    }
    final candidates = chunk['candidates'];
    if (candidates is! List || candidates.isEmpty) return;
    final candidate = candidates.first;
    if (candidate is! Map) return;
    final finish = candidate['finishReason'];
    if (finish is String) finishReason = finish;
    final content = candidate['content'];
    final parts = content is Map ? content['parts'] : null;
    if (parts is! List) return;
    for (final part in parts) {
      if (part is Map && part['thought'] != true && part['text'] is String) {
        text.write(part['text'] as String);
      }
    }
  }

  ClassifiedError? get refusal {
    if (blockReason != null) {
      final reason = blockReason!.replaceAll(RegExp(r'[^A-Z_]'), '');
      return ClassifiedError(ErrorClass.refusal, message: 'blocked: $reason');
    }
    if (ErrorClassifier.isRefusalReason(finishReason)) {
      return ClassifiedError(ErrorClass.refusal,
          message: 'finish: $finishReason');
    }
    return null;
  }
}
