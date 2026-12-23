import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/cancel_token.dart';

/// Why a translation request failed, in the terms the engine acts on.
enum ErrorClass {
  /// Server or network hiccup; retry with backoff.
  transient,

  /// Per-minute rate limit; slow down and retry after the pause.
  rateLimited,

  /// Daily or account quota used up; stop using this provider for now.
  dailyQuota,

  /// Missing, invalid or revoked credentials; the user must act.
  auth,

  /// Bad endpoint, model or request settings; the user must act.
  config,

  /// The reply could not be read as the expected protocol.
  malformed,

  /// The model or its safety filter refused the content.
  refusal,

  /// No network, or the host could not be reached.
  offline,

  /// The work was cancelled on purpose.
  cancelled,
}

/// A classified failure. [message] is short and must already be redacted.
class ClassifiedError {
  const ClassifiedError(
    this.errorClass, {
    this.message = '',
    this.statusCode,
    this.retryAfter,
  });

  final ErrorClass errorClass;
  final String message;
  final int? statusCode;

  /// How long the server asked us to wait, when it said.
  final Duration? retryAfter;

  /// Whether retrying the same request later can succeed without the user
  /// doing anything.
  bool get retryable =>
      errorClass == ErrorClass.transient ||
      errorClass == ErrorClass.rateLimited ||
      errorClass == ErrorClass.malformed ||
      errorClass == ErrorClass.offline;

  /// For example `transient, HTTP 503, quota_unavailable`.
  String get summary => <String>[
        errorClass.name,
        if (statusCode != null) 'HTTP $statusCode',
        if (retryAfter != null) 'retry after ${retryAfter!.inMilliseconds} ms',
        if (message.isNotEmpty) message,
      ].join(', ');

  @override
  String toString() => 'ClassifiedError($summary)';
}

/// An exception carrying a [ClassifiedError].
class TranslationFailure implements Exception {
  const TranslationFailure(this.error);

  final ClassifiedError error;

  @override
  String toString() => 'TranslationFailure: $error';
}

/// Deterministic mapping of HTTP responses, response bodies and exceptions
/// to [ErrorClass]. Messages it produces never include the body itself,
/// only recognised error codes, so they are safe to log.
class ErrorClassifier {
  const ErrorClassifier._();

  static final RegExp _dailyMarkers = RegExp(
    r'per ?day|perday|daily|insufficient_quota|quota_exhausted|'
    r'daily_quota_exceeded|credits?\b',
    caseSensitive: false,
  );
  static final RegExp _minuteMarkers = RegExp(
    r'per ?minute|perminute|rate.?limit|too many requests',
    caseSensitive: false,
  );
  static final RegExp _invalidKey = RegExp(
    r'API_KEY_INVALID|API key not valid|invalid[_ ]api[_ ]key|'
    r'incorrect api key|unauthenticated|invalid authentication',
    caseSensitive: false,
  );
  static final RegExp _serviceDisabled = RegExp(
    r'SERVICE_DISABLED|has not been used in project|not found for API version|'
    r'model_not_found|is not found|does not exist|unsupported',
    caseSensitive: false,
  );
  static final RegExp _retryDelay =
      RegExp(r'"retryDelay"\s*:\s*"(\d+(?:\.\d+)?)s"');

  /// Classifies a non-success HTTP response. [now] is used to resolve an
  /// HTTP-date `Retry-After`.
  static ClassifiedError fromHttp({
    required int status,
    Map<String, String> headers = const <String, String>{},
    String? body,
    DateTime? now,
  }) {
    final text = body ?? '';
    final retryAfter =
        parseRetryAfter(_header(headers, 'retry-after'), now: now) ??
            parseGeminiRetryDelay(text);
    final code = _errorCode(text);
    ClassifiedError make(ErrorClass errorClass) => ClassifiedError(
          errorClass,
          statusCode: status,
          retryAfter: retryAfter,
          message: code ?? '',
        );

    if (status == 401) return make(ErrorClass.auth);
    if (status == 402) return make(ErrorClass.dailyQuota);
    if (status == 403) {
      if (_serviceDisabled.hasMatch(text)) return make(ErrorClass.config);
      if (_dailyMarkers.hasMatch(text)) return make(ErrorClass.dailyQuota);
      return make(ErrorClass.auth);
    }
    if (status == 429) {
      if (_dailyMarkers.hasMatch(text) && !_isPerMinuteOnly(text)) {
        return make(ErrorClass.dailyQuota);
      }
      return make(ErrorClass.rateLimited);
    }
    if (status == 400) {
      if (_invalidKey.hasMatch(text)) return make(ErrorClass.auth);
      return make(ErrorClass.config);
    }
    if (status == 404 || status == 405 || status == 413 || status == 422) {
      return make(ErrorClass.config);
    }
    if (status == 408 || status == 425 || status >= 500) {
      return make(ErrorClass.transient);
    }
    return make(ErrorClass.config);
  }

  /// Whether a 429 body names only per-minute limits even though it also
  /// says "quota" in passing.
  static bool _isPerMinuteOnly(String text) =>
      _minuteMarkers.hasMatch(text) &&
      !RegExp(r'per ?day|perday|daily|insufficient_quota|credits?\b',
              caseSensitive: false)
          .hasMatch(text);

  static String? _header(Map<String, String> headers, String name) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == name) return entry.value;
    }
    return null;
  }

  /// A short machine error code from a JSON error body, if there is one:
  /// Gemini `error.status`, OpenAI `error.code`/`error.type`, or an Orvix
  /// `error` string made of identifier characters.
  static String? _errorCode(String body) {
    if (body.isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final error = decoded['error'];
      if (error is String) return _identifier(error);
      if (error is Map) {
        for (final key in const <String>['status', 'code', 'type']) {
          final value = error[key];
          if (value is String) {
            final id = _identifier(value);
            if (id != null) return id;
          } else if (value is int) {
            return 'code $value';
          }
        }
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  static String? _identifier(String value) =>
      RegExp(r'^[A-Za-z0-9_.-]{1,64}$').hasMatch(value) ? value : null;

  /// Parses a `Retry-After` value: delay seconds or an HTTP-date.
  static Duration? parseRetryAfter(String? value, {DateTime? now}) {
    if (value == null) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final seconds = num.tryParse(trimmed);
    if (seconds != null) {
      if (seconds < 0) return null;
      return Duration(milliseconds: (seconds * 1000).round());
    }
    try {
      final date = HttpDate.parse(trimmed);
      final delta = date.difference((now ?? DateTime.now()).toUtc());
      return delta.isNegative ? Duration.zero : delta;
    } on HttpException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Parses Gemini's `RetryInfo.retryDelay` (`"37s"`, `"1.5s"`) from a body.
  static Duration? parseGeminiRetryDelay(String body) {
    final match = _retryDelay.firstMatch(body);
    if (match == null) return null;
    final seconds = double.parse(match.group(1)!);
    return Duration(milliseconds: (seconds * 1000).round());
  }

  /// Gemini `finishReason` / `blockReason` values and the OpenAI
  /// `content_filter` finish reason that mean the content was refused.
  static const Set<String> refusalReasons = <String>{
    'SAFETY',
    'PROHIBITED_CONTENT',
    'BLOCKLIST',
    'SPII',
    'RECITATION',
    'IMAGE_SAFETY',
    'OTHER',
    'content_filter',
  };

  /// Whether a finish or block reason means a refusal.
  static bool isRefusalReason(String? reason) =>
      reason != null && refusalReasons.contains(reason);

  /// Classifies an exception thrown while making a request.
  static ClassifiedError fromException(Object error) {
    if (error is TranslationFailure) return error.error;
    if (error is CancelledException) {
      return const ClassifiedError(ErrorClass.cancelled);
    }
    if (error is SocketException) {
      return const ClassifiedError(ErrorClass.offline,
          message: 'network unreachable');
    }
    if (error is TimeoutException) {
      return const ClassifiedError(ErrorClass.transient, message: 'timeout');
    }
    if (error is HandshakeException || error is TlsException) {
      return const ClassifiedError(ErrorClass.transient,
          message: 'TLS handshake failed');
    }
    if (error is FormatException) {
      return const ClassifiedError(ErrorClass.malformed,
          message: 'unreadable response');
    }
    final text = error.toString();
    if (RegExp(
      r'Failed host lookup|No address associated|nodename nor servname|'
      r'Network is unreachable|Connection refused|Connection reset|'
      r'SocketException|No route to host|errno = (7|101|111|113)',
      caseSensitive: false,
    ).hasMatch(text)) {
      return const ClassifiedError(ErrorClass.offline,
          message: 'network unreachable');
    }
    if (RegExp(r'Connection closed|closed before|aborted', caseSensitive: false)
        .hasMatch(text)) {
      return const ClassifiedError(ErrorClass.transient,
          message: 'connection closed');
    }
    return const ClassifiedError(ErrorClass.transient,
        message: 'request failed');
  }
}
