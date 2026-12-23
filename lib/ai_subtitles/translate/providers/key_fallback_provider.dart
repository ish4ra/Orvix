import 'dart:async';

import '../../core/cancel_token.dart';
import '../provider.dart';
import '../validation/error_taxonomy.dart';
import 'orvix_managed_provider.dart';

/// How Orvix Managed is doing in one playback session. The session gets a
/// new provider for every new transcript; all of them share this.
class ManagedSession {
  ManagedSession({Duration Function()? clock}) : _now = clock ?? _stopwatch();

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  /// How long Orvix Managed may go on failing without a single line before
  /// the user's own key takes over.
  static const Duration patience = Duration(seconds: 20);

  final Duration Function() _now;
  Duration? _lastLineAt;
  Duration? _failingSince;
  ClassifiedError? _leftFor;

  /// Why the session moved to the user's own key, for good. Null while it
  /// uses Orvix Managed.
  ClassifiedError? get leftFor => _leftFor;

  void _gotLine() {
    _lastLineAt = _now();
    _failingSince = null;
  }

  /// Whether [error], from a request sent at [sentAt], ends the use of Orvix
  /// Managed.
  bool _leavesFor(ClassifiedError error, Duration sentAt) {
    if (KeyFallbackProvider.isUnavailable(error)) return true;
    switch (error.errorClass) {
      case ErrorClass.transient:
      case ErrorClass.rateLimited:
      case ErrorClass.malformed:
        final line = _lastLineAt;
        final quietSince = line != null && line > sentAt ? line : sentAt;
        final since = _failingSince ??= quietSince;
        return _now() - since >= patience;
      case ErrorClass.auth:
      case ErrorClass.config:
      case ErrorClass.dailyQuota:
      case ErrorClass.refusal:
      case ErrorClass.offline:
      case ErrorClass.cancelled:
        return false;
    }
  }
}

/// Orvix Managed with the user's own Gemini key behind it.
///
/// Orvix Managed can be out of reach for reasons a retry does not fix: the
/// user is signed out, the daily limit is used up, or the server does not
/// offer the V2 path. When that happens and the user has saved a Gemini key
/// for AI Sinhala, the rest of the session translates with that key instead
/// of stopping. The key goes to Google only, never to Orvix.
///
/// Passing problems (a rate limit, a timeout) stay with [primary] and are
/// retried by the scheduler as usual. If they do not pass within
/// [ManagedSession.patience], the session moves as well: the key Orvix
/// Managed shares between all users can stay rate limited for hours. Without
/// a network it stays, because the own key would not work either.
class KeyFallbackProvider implements SubtitleTranslationProvider {
  KeyFallbackProvider({
    required this.primary,
    required this.fallback,
    ManagedSession? session,
  }) : _session = session ?? ManagedSession();

  final SubtitleTranslationProvider primary;
  final SubtitleTranslationProvider fallback;
  final ManagedSession _session;

  /// Whether the session moved to [fallback]. It never moves back.
  bool get usingFallback => _session._leftFor != null;

  @override
  ProviderDescriptor get descriptor =>
      (usingFallback ? fallback : primary).descriptor;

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
    if (!usingFallback) {
      // Decided per call: another call in flight may already have moved the
      // session, and what this one received stays valid.
      ClassifiedError? leftFor;
      final sentAt = _session._now();
      final spent = Stopwatch()..start();
      await for (final event in primary.translate(request)) {
        if (event is ItemOk) _session._gotLine();
        if (event is BatchFailed && _session._leavesFor(event.error, sentAt)) {
          leftFor = event.error;
          break;
        }
        yield event;
      }
      if (leftFor == null) return;
      _session._leftFor ??= leftFor;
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
