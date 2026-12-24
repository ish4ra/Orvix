import 'dart:async';

import '../../core/cancel_token.dart';
import '../contract/prompt_builder.dart';
import '../provider.dart';
import '../validation/error_taxonomy.dart';
import 'orvix_managed_provider.dart';

/// How Orvix Managed and the user's own key are doing in one playback
/// session. A session can set up its provider more than once; all of them
/// share this.
class ManagedSession {
  ManagedSession({Duration Function()? clock}) : _now = clock ?? _stopwatch();

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  /// How long Orvix Managed is left alone after a passing problem. The time
  /// doubles while the problem stays, up to [longestRest].
  static const Duration firstRest = Duration(seconds: 30);
  static const Duration longestRest = Duration(minutes: 5);

  final Duration Function() _now;
  ClassifiedError? _leftFor;
  ClassifiedError? _restingFor;
  Duration _restUntil = Duration.zero;
  int _failures = 0;

  /// Requests that Orvix Managed is answering.
  int _asking = 0;

  /// The user's own key cannot be used either.
  bool _keyFailed = false;

  /// Why the user's own key translates at the moment, or null while Orvix
  /// Managed does.
  ClassifiedError? get leftFor => _leftFor ?? _restingFor;

  /// Whether the next request goes to Orvix Managed.
  bool get _asksManaged {
    if (_leftFor != null) return false;
    if (_restingFor == null || _keyFailed) return true;
    // One request is enough to find out whether it is back.
    return _now() >= _restUntil && _asking == 0;
  }

  void _worked() {
    _restingFor = null;
    _failures = 0;
  }

  /// Takes note of what Orvix Managed answered. True when the own key should
  /// translate what is missing.
  bool _failed(ClassifiedError error) {
    if (KeyFallbackProvider.isUnavailable(error)) {
      _leftFor ??= error;
      return true;
    }
    switch (error.errorClass) {
      case ErrorClass.transient:
      case ErrorClass.rateLimited:
      case ErrorClass.malformed:
      case ErrorClass.offline:
        var rest = firstRest * (1 << (_failures > 4 ? 4 : _failures));
        if (rest > longestRest) rest = longestRest;
        final asked = error.retryAfter;
        if (asked != null && asked > rest) rest = asked;
        _failures++;
        _restingFor = error;
        _restUntil = _now() + rest;
        return !_keyFailed;
      case ErrorClass.auth:
      case ErrorClass.config:
      case ErrorClass.dailyQuota:
      // The own key goes to the same kind of model, which would refuse too.
      case ErrorClass.refusal:
      case ErrorClass.cancelled:
        return false;
    }
  }
}

/// Orvix Managed with the user's own Gemini key behind it.
///
/// When Orvix Managed does not deliver, the own key translates what is
/// missing of the very same request, so the viewer never notices. The key
/// goes to Google only, never to Orvix.
///
/// Some reasons stay for the whole session: the user is signed out, the
/// daily limit is used up, or the server does not offer the V2 path. After
/// anything else (a rate limit, a timeout, a server that cannot be reached)
/// Orvix Managed rests for a while and is then asked again, one request at
/// first.
class KeyFallbackProvider implements SubtitleTranslationProvider {
  KeyFallbackProvider({
    required this.primary,
    required this.fallback,
    ManagedSession? session,
  }) : _session = session ?? ManagedSession();

  final SubtitleTranslationProvider primary;
  final SubtitleTranslationProvider fallback;
  final ManagedSession _session;

  /// Whether [fallback] translates at the moment.
  bool get usingFallback => _session.leftFor != null;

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
    final startedAt = _session._now();
    var prompt = request.prompt;
    if (_session._asksManaged) {
      ClassifiedError? failure;
      final received = <String>{};
      _session._asking++;
      try {
        await for (final event in primary.translate(request)) {
          if (event is BatchFailed) {
            failure = event.error;
            break;
          }
          if (event is ItemOk) received.add(event.id.toLowerCase());
          yield event;
        }
      } finally {
        _session._asking--;
      }
      if (failure == null) {
        _session._worked();
        return;
      }
      final missing = <PromptItem>[
        for (final item in request.items)
          if (!received.contains(item.id.toLowerCase())) item,
      ];
      if (!_session._failed(failure) ||
          missing.isEmpty ||
          request.cancel.isCancelled) {
        yield BatchFailed(failure);
        return;
      }
      if (received.isNotEmpty) prompt = prompt.withItems(missing);
    }
    // The limit covers the whole request, both providers together.
    final left = request.timeout - (_session._now() - startedAt);
    if (left <= Duration.zero) {
      yield const BatchFailed(
        ClassifiedError(ErrorClass.transient, message: 'timeout'),
      );
      return;
    }
    await for (final event in fallback.translate(TranslationRequest(
      prompt: prompt,
      cancel: request.cancel,
      timeout: left,
      targetLanguage: request.targetLanguage,
      maxOutputTokens: request.maxOutputTokens,
    ))) {
      if (event is BatchFailed && isUnavailable(event.error)) {
        _session._keyFailed = true;
        // Orvix Managed only rests: that is no reason to stop.
        final resting = _session._leftFor == null ? _session._restingFor : null;
        yield resting == null ? event : BatchFailed(resting);
        return;
      }
      yield event;
    }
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
