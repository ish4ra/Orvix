// Deterministic time for AI subtitle tests: time only moves when a test calls
// advance(), and scheduled callbacks fire in due-time order, then in the
// order they were scheduled. Nothing here touches real timers or the wall
// clock, so tests never sleep and never flake on slow CI runners.

/// A callback scheduled on a [ManualTimeSource].
class ManualTimer {
  ManualTimer._(this._source, this.dueAt, this._callback, this._sequence);

  final ManualTimeSource _source;

  /// Source time at which the callback fires.
  final Duration dueAt;
  final void Function() _callback;
  final int _sequence;
  bool _active = true;

  /// Whether the callback has neither fired nor been cancelled.
  bool get isActive => _active;

  /// Stops the callback from firing. Safe to call more than once.
  void cancel() {
    if (!_active) return;
    _active = false;
    _source._timers.remove(this);
  }
}

/// A monotonic, manually advanced clock.
class ManualTimeSource {
  ManualTimeSource([Duration start = Duration.zero]) : _now = start;

  Duration _now;
  int _nextSequence = 0;
  final List<ManualTimer> _timers = <ManualTimer>[];

  /// Current source time.
  Duration get now => _now;

  /// Number of callbacks waiting to fire.
  int get pendingTimers => _timers.length;

  /// Schedules [callback] to run once [delay] from now. A zero or negative
  /// delay fires on the next [advance] call, including `advance(Duration.zero)`.
  ManualTimer schedule(Duration delay, void Function() callback) {
    final dueAt = delay <= Duration.zero ? _now : _now + delay;
    final timer = ManualTimer._(this, dueAt, callback, _nextSequence++);
    _timers.add(timer);
    return timer;
  }

  /// Moves time forward by [by], firing every callback that becomes due.
  /// Callbacks see [now] equal to their own due time. Callbacks scheduled by
  /// other callbacks fire in the same call if they fall due within it.
  void advance(Duration by) {
    if (by < Duration.zero) {
      throw ArgumentError.value(by, 'by', 'time cannot move backwards');
    }
    final target = _now + by;
    while (true) {
      ManualTimer? next;
      for (final timer in _timers) {
        if (timer.dueAt > target) continue;
        if (next == null ||
            timer.dueAt < next.dueAt ||
            (timer.dueAt == next.dueAt && timer._sequence < next._sequence)) {
          next = timer;
        }
      }
      if (next == null) break;
      _timers.remove(next);
      next._active = false;
      if (next.dueAt > _now) _now = next.dueAt;
      next._callback();
    }
    _now = target;
  }
}
