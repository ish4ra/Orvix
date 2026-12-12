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

/// Any OpenAI-compatible `<endpoint>/chat/completions` API: OpenRouter,
/// Groq, DeepSeek, Together, or a local Ollama, LM Studio or llama.cpp
/// server.
///
/// - Streams with `stream: true` (`data: ...` events ending in `[DONE]`),
///   and falls back to reading a plain JSON reply when the server ignores
///   streaming or [supportsStreaming] is false.
/// - Sends `Authorization: Bearer <key>` only when a key is set, so
///   keyless local servers work.
/// - Enforces [EndpointPolicy]: `https://`, or `http://` on the local
///   network only.
class OpenAiCompatibleProvider implements SubtitleTranslationProvider {
  OpenAiCompatibleProvider({
    required String endpoint,
    required this.model,
    String? apiKey,
    this.id = 'openai-compatible',
    this.displayName = 'OpenAI-compatible endpoint',
    this.temperature = 0.3,
    this.supportsStreaming = true,
    this.supportsJsonSchema = false,
    this.isLocalExperimental = false,
    Map<String, String> extraHeaders = const <String, String>{},
    ProviderHttp? http,
  })  : _base = EndpointPolicy.validate(endpoint),
        _apiKey =
            (apiKey == null || apiKey.trim().isEmpty) ? null : apiKey.trim(),
        _extraHeaders = Map<String, String>.unmodifiable(extraHeaders),
        _http = http ?? ProviderHttp() {
    if (model.trim().isEmpty) {
      throw const ProviderConfigException('model is required');
    }
    ProviderConfig(
      kind: ProviderKind.openAiCompatible,
      id: id,
      model: model,
      endpoint: endpoint,
      extraHeaders: extraHeaders,
    ).validate();
    _http.redactor.registerSecret(_apiKey);
  }

  final Uri _base;
  final String? _apiKey;
  final Map<String, String> _extraHeaders;
  final ProviderHttp _http;
  final String model;
  final String id;
  final String displayName;
  final double temperature;
  final bool supportsStreaming;
  final bool supportsJsonSchema;
  final bool isLocalExperimental;

  @override
  ProviderDescriptor get descriptor => ProviderDescriptor(
        kind: ProviderKind.openAiCompatible,
        id: id,
        displayName: displayName,
        supportsStreaming: supportsStreaming,
        supportsJsonSchema: supportsJsonSchema,
        isLocalExperimental: isLocalExperimental,
        requiresKey: _apiKey != null,
      );

  Uri get _completions => _base.replace(path: '${_base.path}/chat/completions');

  Map<String, String> _headers({required bool stream}) => <String, String>{
        ..._extraHeaders,
        'Content-Type': 'application/json; charset=utf-8',
        'Accept': stream ? 'text/event-stream' : 'application/json',
        if (_apiKey != null) 'Authorization': 'Bearer $_apiKey',
      };

  /// The request body for [request].
  Map<String, Object> buildBody(TranslationRequest request,
      {required bool stream}) {
    final json = request.protocol == ResponseProtocol.json;
    return <String, Object>{
      'model': model,
      'messages': <Object>[
        <String, String>{'role': 'system', 'content': request.prompt.system},
        <String, String>{'role': 'user', 'content': request.prompt.user},
      ],
      'temperature': temperature,
      'stream': stream,
      if (request.maxOutputTokens != null)
        'max_tokens': request.maxOutputTokens!,
      if (json && supportsJsonSchema)
        'response_format': <String, Object>{
          'type': 'json_schema',
          'json_schema': <String, Object>{
            'name': 'subtitle_items',
            'strict': true,
            'schema': JsonProtocolParser.responseSchema(),
          },
        },
    };
  }

  http.Request _post(Map<String, Object> body, {required bool stream}) =>
      http.Request('POST', _completions)
        ..headers.addAll(_headers(stream: stream))
        ..body = jsonEncode(body);

  @override
  Stream<TranslatedItem> translate(TranslationRequest request) {
    final json = request.protocol == ResponseProtocol.json;
    final stream = supportsStreaming && !json;
    final body = buildBody(request, stream: stream);
    final gate = ItemGate(request.items);
    return _http.run(
      label: '$id ${stream ? 'stream' : 'request'}',
      request: () => _post(body, stream: stream),
      cancel: request.cancel,
      timeout: request.timeout,
      onSuccess: (response, bytes, emit) async {
        final contentType = response.headers['content-type'] ?? '';
        if (stream && contentType.contains('text/event-stream')) {
          await _readStream(bytes, gate, emit);
        } else {
          final text = await readBounded(bytes, limit: 4 * 1024 * 1024);
          _readWhole(text, json, gate, emit);
        }
      },
    );
  }

  Future<void> _readStream(
    Stream<List<int>> bytes,
    ItemGate gate,
    void Function(TranslatedItem) emit,
  ) async {
    final parser = LineProtocolParser();
    String? finishReason;
    await for (final event in decodeSse(bytes)) {
      final data = event.data.trim();
      if (data.isEmpty) continue;
      if (data == '[DONE]') break;
      final decoded = jsonDecode(data);
      if (decoded is! Map) continue;
      final error = decoded['error'];
      if (error != null) {
        final code = error is Map ? error['code'] : null;
        emit(BatchFailed(_http.classify(
            code is int ? code : 500, data, const <String, String>{})));
        return;
      }
      final choices = decoded['choices'];
      if (choices is! List || choices.isEmpty || choices.first is! Map)
        continue;
      final choice = choices.first as Map;
      final delta = choice['delta'];
      final content = delta is Map ? delta['content'] : null;
      if (content is String && content.isNotEmpty) {
        for (final item in parser.add(content)) {
          emit(gate.admit(item));
        }
      }
      final finish = choice['finish_reason'];
      if (finish is String) finishReason = finish;
    }
    for (final item in parser.close()) {
      emit(gate.admit(item));
    }
    _finish(finishReason, gate, emit);
  }

  void _readWhole(
    String text,
    bool json,
    ItemGate gate,
    void Function(TranslatedItem) emit,
  ) {
    final decoded = jsonDecode(text);
    if (decoded is! Map) throw const FormatException('reply is not an object');
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) {
      throw const FormatException('reply has no choices');
    }
    final choice = choices.first as Map;
    final message = choice['message'];
    final content = message is Map ? message['content'] : null;
    final finish = choice['finish_reason'];
    if (ErrorClassifier.isRefusalReason(finish is String ? finish : null)) {
      emit(BatchFailed(
          ClassifiedError(ErrorClass.refusal, message: 'finish: $finish')));
      return;
    }
    if (content is! String) throw const FormatException('reply has no content');
    final items = json
        ? JsonProtocolParser.parse(content)
        : LineProtocolParser.parseAll(content);
    for (final item in items) {
      emit(gate.admit(item));
    }
    _finish(finish is String ? finish : null, gate, emit);
  }

  void _finish(
      String? finishReason, ItemGate gate, void Function(TranslatedItem) emit) {
    if (ErrorClassifier.isRefusalReason(finishReason)) {
      emit(BatchFailed(ClassifiedError(ErrorClass.refusal,
          message: 'finish: $finishReason')));
    } else if (gate.acceptedCount == 0) {
      emit(const BatchFailed(
          ClassifiedError(ErrorClass.malformed, message: 'no items in reply')));
    }
  }

  @override
  Future<ProbeResult> probe({CancelToken? cancel}) async {
    final watch = Stopwatch()..start();
    try {
      final result = await _http.fetch(
        request: () => _post(<String, Object>{
          'model': model,
          'messages': <Object>[
            <String, String>{
              'role': 'user',
              'content': 'Reply with the single word OK.'
            },
          ],
          'max_tokens': 8,
          'stream': false,
        }, stream: false),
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
