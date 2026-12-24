import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/cancel_token.dart';
import '../contract/line_protocol.dart';
import '../contract/prompt_builder.dart';
import '../provider.dart';
import '../provider_config.dart';
import '../validation/error_taxonomy.dart';
import 'http_support.dart';

/// Returns the signed-in user's access token (JWT), or null for a guest.
/// Throws when a signed-in user's token cannot be had right now.
typedef AccessTokenProvider = Future<String?> Function();

/// Client for Orvix Managed v2: the additive `v: 2` request path of the
/// `translate-subtitle-si` Edge Function (decisions D1 and D2).
///
/// Request: `POST` JSON
/// `{v: 2, target, tone, sourceLanguage, metadata, glossary, before: [{en, si}], after: [en], items: [{id, en}]}`
/// with `Authorization: Bearer <user JWT>` and the project's public
/// `apikey`. The server builds the prompt itself and uses the Orvix key, so
/// the client sends no prompt text and **never sends a user Gemini key**.
///
/// Reply: `text/event-stream`. Each `data:` payload is one `<id>|<Sinhala>`
/// line; `event: error` carries `{error, status?, retryAfterSeconds?}`;
/// `event: done` may carry `{finishReason}`; `data: [DONE]` ends the stream.
///
/// Guests (no token) get [ErrorClass.auth] without any network request. A
/// token that the server does not accept is renewed once.
class OrvixManagedProvider implements SubtitleTranslationProvider {
  OrvixManagedProvider({
    required String endpoint,
    required String publicApiKey,
    required AccessTokenProvider accessToken,
    AccessTokenProvider? renewedAccessToken,
    this.tone = TranslationTone.spoken,
    ProviderHttp? http,
  })  : _endpoint = EndpointPolicy.validate(endpoint),
        _publicApiKey = publicApiKey,
        _accessToken = accessToken,
        _renewedAccessToken = renewedAccessToken,
        _http = http ?? ProviderHttp();

  final Uri _endpoint;
  final String _publicApiKey;
  final AccessTokenProvider _accessToken;
  final AccessTokenProvider? _renewedAccessToken;
  final ProviderHttp _http;
  final TranslationTone tone;

  static const ClassifiedError signInRequired =
      ClassifiedError(ErrorClass.auth, message: 'sign-in required');

  /// Whether [error] means that the server side is not there yet, which
  /// neither a retry nor the user can change: the function is not deployed
  /// or does not know `v: 2` requests, or it has no quota storage or key.
  static bool isNotSetUp(ClassifiedError error) =>
      error.errorClass == ErrorClass.config ||
      error.message == 'quota_unavailable' ||
      error.message == 'ai_not_configured';

  @override
  ProviderDescriptor get descriptor => const ProviderDescriptor(
        kind: ProviderKind.orvixManaged,
        id: 'orvix',
        displayName: 'Orvix Managed',
        requiresKey: false,
      );

  /// The request body for [request].
  Map<String, Object> buildBody(TranslationRequest request) {
    final context = request.prompt.context;
    return <String, Object>{
      'v': 2,
      'target': request.targetLanguage,
      'tone': request.prompt.tone.name,
      'sourceLanguage': request.prompt.sourceLanguage,
      'protocol': 'lines',
      'metadata': context.metadata.toJson(),
      'glossary': context.glossary,
      'before': <Object>[
        for (final pair in context.before)
          <String, String>{'en': pair.english, 'si': pair.sinhala},
      ],
      'after': context.after,
      'items': <Object>[
        for (final item in request.items)
          <String, String>{
            'id': item.id,
            'en': PromptBuilder.cap(item.english)
          },
      ],
    };
  }

  Future<String?> _token([AccessTokenProvider? source]) async {
    final token = await (source ?? _accessToken)();
    if (token == null || token.trim().isEmpty) return null;
    _http.redactor.registerSecret(token);
    return token.trim();
  }

  Map<String, String> _headers(String token) => <String, String>{
        'Authorization': 'Bearer $token',
        'apikey': _publicApiKey,
        'Content-Type': 'application/json; charset=utf-8',
        'Accept': 'text/event-stream',
      };

  @override
  Stream<TranslatedItem> translate(TranslationRequest request) async* {
    final String? token;
    try {
      token = await _token();
    } catch (error) {
      yield BatchFailed(ErrorClassifier.fromException(error));
      return;
    }
    if (token == null) {
      yield const BatchFailed(signInRequired);
      return;
    }
    BatchFailed? refused;
    await for (final event in _send(request, token)) {
      if (event is BatchFailed && event.error.statusCode == 401) {
        refused = event;
        break;
      }
      yield event;
    }
    if (refused == null) return;
    final renew = _renewedAccessToken;
    if (renew == null) {
      yield refused;
      return;
    }
    final String? renewed;
    try {
      renewed = await _token(renew);
    } catch (error) {
      yield BatchFailed(ErrorClassifier.fromException(error));
      return;
    }
    if (renewed == null || renewed == token) {
      yield refused;
      return;
    }
    if (request.cancel.isCancelled) return;
    yield* _send(request, renewed);
  }

  Stream<TranslatedItem> _send(TranslationRequest request, String token) {
    final body = jsonEncode(buildBody(request));
    final gate = ItemGate(request.items);
    return _http.run(
      label: 'orvix v2',
      request: () => http.Request('POST', _endpoint)
        ..headers.addAll(_headers(token))
        ..body = body,
      cancel: request.cancel,
      timeout: request.timeout,
      onSuccess: (response, bytes, emit) async {
        final parser = LineProtocolParser();
        String? finishReason;
        await for (final event in decodeSse(bytes)) {
          final data = event.data.trim();
          if (event.event == 'error') {
            emit(BatchFailed(_serverError(data)));
            return;
          }
          if (event.event == 'done') {
            finishReason = _finishReason(data);
            continue;
          }
          if (data == '[DONE]') break;
          for (final item in parser.add('${event.data}\n')) {
            emit(gate.admit(item));
          }
        }
        for (final item in parser.close()) {
          emit(gate.admit(item));
        }
        if (ErrorClassifier.isRefusalReason(finishReason)) {
          emit(BatchFailed(ClassifiedError(ErrorClass.refusal,
              message: 'finish: $finishReason')));
        } else if (gate.acceptedCount == 0) {
          emit(const BatchFailed(ClassifiedError(ErrorClass.malformed,
              message: 'no items in reply')));
        }
      },
    );
  }

  ClassifiedError _serverError(String data) {
    var status = 500;
    final headers = <String, String>{};
    try {
      final decoded = jsonDecode(data);
      if (decoded is Map) {
        final s = decoded['status'];
        if (s is int) status = s;
        final retry = decoded['retryAfterSeconds'];
        if (retry is num) headers['retry-after'] = '$retry';
      }
    } on FormatException {
      // Classified from the status alone.
    }
    return _http.classify(status, data, headers);
  }

  static String? _finishReason(String data) {
    try {
      final decoded = jsonDecode(data);
      final reason = decoded is Map ? decoded['finishReason'] : null;
      return reason is String ? reason : null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<ProbeResult> probe({CancelToken? cancel}) async {
    final watch = Stopwatch()..start();
    final String? token;
    try {
      token = await _token();
    } catch (error) {
      return ProbeResult(
          ok: false, error: ErrorClassifier.fromException(error));
    }
    if (token == null) {
      return const ProbeResult(ok: false, error: signInRequired);
    }
    final bearer = token;
    try {
      final result = await _http.fetch(
        request: () => http.Request('POST', _endpoint)
          ..headers.addAll(_headers(bearer))
          ..body = jsonEncode(<String, Object>{'v': 2, 'probe': true}),
        cancel: cancel ?? CancelToken.none,
        timeout: const Duration(seconds: 20),
      );
      if (result.status < 200 || result.status >= 300) {
        return ProbeResult(
            ok: false,
            error: _http.classify(result.status, result.body, result.headers),
            latency: watch.elapsed);
      }
      return ProbeResult(ok: true, latency: watch.elapsed);
    } on TranslationFailure catch (failure) {
      return ProbeResult(
          ok: false, error: failure.error, latency: watch.elapsed);
    }
  }
}
