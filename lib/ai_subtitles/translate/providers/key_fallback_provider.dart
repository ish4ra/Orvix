import 'dart:async';

import '../../core/cancel_token.dart';
import '../provider.dart';
import '../validation/error_taxonomy.dart';

/// Orvix Managed with the user's own Gemini key behind it.
///
/// Orvix Managed can be out of reach for reasons a retry does not fix: the
/// user is signed out, the daily limit is used up, or the server does not
/// offer the V2 path. When that happens and the user has saved a Gemini key
/// for AI Sinhala, the rest of the session translates with that key instead
/// of stopping. The key goes to Google only, never to Orvix.
///
/// Passing problems (offline, rate limit, a timeout) stay with [primary] and
/// are retried by the scheduler as usual.
class KeyFallbackProvider implements SubtitleTranslationProvider {
  KeyFallbackProvider({required this.primary, required this.fallback});

  final SubtitleTranslationProvider primary;
  final SubtitleTranslationProvider fallback;
  bool _useFallback = false;

  /// Whether the session moved to [fallback]. It never moves back.
  bool get usingFallback => _useFallback;

  @override
  ProviderDescriptor get descriptor =>
      (_useFallback ? fallback : primary).descriptor;

  /// Whether [error] means [primary] will not work for this session.
  static bool isUnavailable(ClassifiedError error) {
    switch (error.errorClass) {
      case ErrorClass.auth:
      case ErrorClass.config:
      case ErrorClass.dailyQuota:
        return true;
      case ErrorClass.transient:
        return error.message == 'quota_unavailable' ||
            error.message == 'ai_not_configured';
      case ErrorClass.rateLimited:
      case ErrorClass.malformed:
      case ErrorClass.refusal:
      case ErrorClass.offline:
      case ErrorClass.cancelled:
        return false;
    }
  }

  @override
  Stream<TranslatedItem> translate(TranslationRequest request) async* {
    if (!_useFallback) {
      await for (final event in primary.translate(request)) {
        if (event is BatchFailed && isUnavailable(event.error)) {
          _useFallback = true;
          break;
        }
        yield event;
      }
      if (!_useFallback || request.cancel.isCancelled) return;
    }
    yield* fallback.translate(request);
  }

  @override
  Future<ProbeResult> probe({CancelToken? cancel}) async {
    final result = await primary.probe(cancel: cancel);
    final error = result.error;
    if (result.ok || error == null || !isUnavailable(error)) return result;
    return fallback.probe(cancel: cancel);
  }
}
