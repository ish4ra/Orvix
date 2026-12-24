import 'dart:async';

/// Thrown by [CancelToken.throwIfCancelled] once work has been cancelled.
class CancelledException implements Exception {
  const CancelledException([this.reason]);

  /// Why the work was cancelled, if the canceller said.
  final String? reason;

  @override
  String toString() =>
      reason == null ? 'CancelledException' : 'CancelledException: $reason';
}

/// Read-only view of a cancellation signal, handed to the work that should
/// stop. Only the owning [CancelTokenSource] can cancel it.
///
/// Cancellation is cooperative: long-running work checks [isCancelled] or
/// calls [throwIfCancelled] between steps, or registers [onCancel] to abort
/// something in flight (an HTTP request, a timer).
class CancelToken {
  CancelToken._();

  /// A token that is never cancelled, for callers that need no cancellation.
  static final CancelToken none = CancelToken._();

  bool _cancelled = false;
  String? _reason;
  List<void Function(String? reason)>? _callbacks =
      <void Function(String? reason)>[];
  Completer<void>? _whenCancelled;

  bool get isCancelled => _cancelled;

  /// The reason passed to [CancelTokenSource.cancel], if any.
  String? get reason => _reason;

  /// Completes when the token is cancelled. Never completes for [none].
  Future<void> get whenCancelled {
    final existing = _whenCancelled;
    if (existing != null) return existing.future;
    final completer = Completer<void>();
    if (_cancelled) completer.complete();
    _whenCancelled = completer;
    return completer.future;
  }

  /// Throws [CancelledException] if the token has been cancelled.
  void throwIfCancelled() {
    if (_cancelled) throw CancelledException(_reason);
  }

  /// Runs [callback] when the token is cancelled, or straight away if it
  /// already is. Returns a function that unregisters the callback; calling
  /// it after cancellation does nothing.
  void Function() onCancel(void Function(String? reason) callback) {
    if (_cancelled) {
      callback(_reason);
      return _noop;
    }
    // [none] is never cancelled; keeping its callbacks would only leak them.
    if (identical(this, none)) return _noop;
    final callbacks = _callbacks!;
    callbacks.add(callback);
    return () => _callbacks?.remove(callback);
  }

  void _cancel(String? reason) {
    if (_cancelled) return;
    _cancelled = true;
    _reason = reason;
    final callbacks = _callbacks!;
    _callbacks = null;
    final pending = _whenCancelled;
    if (pending != null && !pending.isCompleted) pending.complete();
    Object? firstError;
    StackTrace? firstStack;
    for (final callback in callbacks) {
      try {
        callback(reason);
      } catch (error, stack) {
        if (firstError == null) {
          firstError = error;
          firstStack = stack;
        }
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }

  static void _noop() {}
}

/// Owns a [CancelToken] and decides when it is cancelled.
///
/// A source created with a [parent] token is cancelled when the parent is,
/// with the parent's reason. Call [dispose] when the work finishes to stop
/// listening to the parent.
class CancelTokenSource {
  CancelTokenSource({CancelToken? parent}) {
    if (parent != null && !identical(parent, CancelToken.none)) {
      _unlinkParent = parent.onCancel(cancel);
    }
  }

  final CancelToken token = CancelToken._();
  void Function()? _unlinkParent;

  bool get isCancelled => token.isCancelled;

  /// Cancels [token]. Every registered callback runs, in registration order,
  /// even if an earlier one throws; the first error is rethrown afterwards.
  /// Calling this again has no effect.
  void cancel([String? reason]) {
    dispose();
    token._cancel(reason);
  }

  /// Stops following the parent token. Does not cancel [token].
  void dispose() {
    final unlink = _unlinkParent;
    _unlinkParent = null;
    unlink?.call();
  }
}

/// Waits for a while or until the token is cancelled, whichever is first.
typedef CancellableDelay = Future<void> Function(
  Duration delay,
  CancelToken cancel,
);

/// The [CancellableDelay] outside of tests.
Future<void> cancellableDelay(Duration delay, CancelToken cancel) {
  final done = Completer<void>();
  final timer = Timer(delay, done.complete);
  final unlink = cancel.onCancel((_) {
    timer.cancel();
    if (!done.isCompleted) done.complete();
  });
  return done.future.whenComplete(unlink);
}
