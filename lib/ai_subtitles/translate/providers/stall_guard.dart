import 'dart:async';

import '../../core/cancel_token.dart';
import '../contract/prompt_builder.dart';
import '../provider.dart';
import '../validation/error_taxonomy.dart';

/// Runs [callback] after [delay]; returns a function that cancels it.
typedef GuardTimerFactory = void Function() Function(
  Duration delay,
  void Function() callback,
);

/// Ends a request that has gone quiet, so its lines can be asked for again
/// while there is still time.
///
/// Replies come in line by line. When a connection dies without a word, as
/// on a television that loses its Wi-Fi for a moment, nothing else comes,
/// and waiting for the limit of the whole request would keep up to 40 lines
/// off the screen for a minute and a half.
///
/// A service that simply needs longer is left alone: the limit is twice the
/// longest wait that turned out well, and it doubles after every request
/// that was given up.
class StallGuard implements SubtitleTranslationProvider {
  StallGuard(
    this.inner, {
    this.firstLine = const Duration(seconds: 15),
    this.nextLine = const Duration(seconds: 12),
    this.wholeReply = const Duration(seconds: 45),
    GuardTimerFactory? startTimer,
    Duration Function()? monotonicNow,
  })  : _startTimer = startTimer ?? _dartTimer,
        _now = monotonicNow ?? _stopwatch();

  static void Function() _dartTimer(Duration delay, void Function() callback) =>
      Timer(delay, callback).cancel;

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final SubtitleTranslationProvider inner;

  /// Longest wait for the first line of a streamed reply, and between two.
  final Duration firstLine;
  final Duration nextLine;

  /// Longest wait for a reply that comes in one piece.
  final Duration wholeReply;
  final GuardTimerFactory _startTimer;
  final Duration Function() _now;

  Duration _longestGoodWait = Duration.zero;
  int _stalls = 0;

  @override
  ProviderDescriptor get descriptor => inner.descriptor;

  @override
  Future<ProbeResult> probe({CancelToken? cancel}) =>
      inner.probe(cancel: cancel);

  /// Whether [request] is answered line by line. Many services behind the
  /// OpenAI interface are asked to and send everything at the end anyway.
  bool _streams(TranslationRequest request) =>
      request.protocol == ResponseProtocol.lines &&
      descriptor.supportsStreaming &&
      descriptor.kind != ProviderKind.openAiCompatible;

  Duration _limit(Duration base, Duration most) {
    var limit = _longestGoodWait * 2;
    if (limit < base) limit = base;
    limit *= 1 << (_stalls > 4 ? 4 : _stalls);
    return limit < most ? limit : most;
  }

  @override
  Stream<TranslatedItem> translate(TranslationRequest request) {
    // A model on the user's own computer may have to be loaded first.
    if (descriptor.isLocalExperimental) return inner.translate(request);
    final cancel = CancelTokenSource(parent: request.cancel);
    final events = StreamController<TranslatedItem>();
    final streams = _streams(request);
    StreamSubscription<TranslatedItem>? reply;
    void Function()? stopWaiting;
    var askedAt = _now();
    var heard = false;

    void finish() {
      stopWaiting?.call();
      stopWaiting = null;
      cancel.dispose();
      unawaited(events.close());
    }

    void waitForLine() {
      stopWaiting?.call();
      final base = streams ? (heard ? nextLine : firstLine) : wholeReply;
      stopWaiting = _startTimer(_limit(base, request.timeout), () {
        if (events.isClosed) return;
        _stalls++;
        events.add(const BatchFailed(
          ClassifiedError(ErrorClass.transient, message: 'stalled'),
        ));
        cancel.cancel('stalled');
        unawaited(reply?.cancel());
        finish();
      });
    }

    events
      ..onListen = () {
        askedAt = _now();
        waitForLine();
        reply = inner
            .translate(TranslationRequest(
          prompt: request.prompt,
          cancel: cancel.token,
          timeout: request.timeout,
          targetLanguage: request.targetLanguage,
          maxOutputTokens: request.maxOutputTokens,
        ))
            .listen(
          (event) {
            if (events.isClosed) return;
            if (event is! BatchFailed) {
              _stalls = 0;
              if (!heard) {
                heard = true;
                final waited = _now() - askedAt;
                if (waited > _longestGoodWait) _longestGoodWait = waited;
              }
              waitForLine();
            }
            events.add(event);
          },
          onError: (Object error, StackTrace stack) {
            if (!events.isClosed) events.addError(error, stack);
          },
          onDone: () {
            if (!events.isClosed) finish();
          },
        );
      }
      ..onCancel = () {
        if (events.isClosed) return null;
        stopWaiting?.call();
        stopWaiting = null;
        cancel.cancel('not needed');
        final stopped = reply?.cancel();
        unawaited(events.close());
        return stopped;
      };
    return events.stream;
  }
}
