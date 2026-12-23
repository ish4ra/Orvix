import 'dart:async';

import '../../core/cancel_token.dart';
import '../provider.dart';
import '../validation/error_taxonomy.dart';
import 'orvix_managed_provider.dart';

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
  KeyFallbackProvider({
    required this.primary,
    required this.fallback,
    bool useFallback = false,
    this.onFallback,
  }) : _useFallback = useFallback;

  final SubtitleTranslationProvider primary;
  final SubtitleTranslationProvider fallback;

  /// Called once, when the session moves to [fallback].
  final void Function()? onFallback;
  bool _useFallback;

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
        return OrvixManagedProvider.isNotSetUp(error);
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
    var remaining = request.timeout;
    if (!_useFallback) {
      // Decided per call: another call in flight may already have moved the
      // session, and what this one received stays valid.
      ClassifiedError? unavailable;
      final spent = Stopwatch()..start();
      await for (final event in primary.translate(request)) {
        if (event is BatchFailed && isUnavailable(event.error)) {
          unavailable = event.error;
          break;
        }
        yield event;
      }
      if (unavailable == null) return;
      if (!_useFallback) {
        _useFallback = true;
        onFallback?.call();
      }
      if (request.cancel.isCancelled) return;
      // The limit covers the whole request, both providers together.
      remaining -= spent.elapsed;
      if (remaining <= Duration.zero) {
        yield const BatchFailed(
          ClassifiedError(ErrorClass.transient, message: 'timeout'),
        );
        return;
      }
    }
    yield* fallback.translate(TranslationRequest(
      prompt: request.prompt,
      cancel: request.cancel,
      timeout: remaining,
      targetLanguage: request.targetLanguage,
      maxOutputTokens: request.maxOutputTokens,
    ));
  }

  @override
  Future<ProbeResult> probe({CancelToken? cancel}) async {
    final result = await primary.probe(cancel: cancel);
    final error = result.error;
    if (result.ok || error == null || !isUnavailable(error)) return result;
    final own = await fallback.probe(cancel: cancel);
    return ProbeResult(
      ok: own.ok,
      error: own.error,
      latency: own.latency,
      model: own.model,
      insteadOf: error,
    );
  }
}
