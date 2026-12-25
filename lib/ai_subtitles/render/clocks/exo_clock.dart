import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../services/orvix_exo_player.dart';
import '../../core/playback_clock.dart';

/// The part of an ExoPlayer state report an [ExoClock] reads.
@immutable
class ExoClockSnapshot {
  const ExoClockSnapshot({
    this.position = Duration.zero,
    this.speed = 1.0,
    this.playing = false,
    this.buffering = false,
    this.ended = false,
  });

  /// Reads the native player's last report.
  factory ExoClockSnapshot.fromValue(OrvixExoValue value) => ExoClockSnapshot(
        position: value.position,
        speed: value.speed,
        playing: value.playing,
        buffering: value.buffering,
        ended: value.state == OrvixExoState.ended,
      );

  final Duration position;
  final double speed;

  /// Media3's `isPlaying`: playing and not paused.
  final bool playing;
  final bool buffering;
  final bool ended;

  /// Whether the picture is moving: playing, not buffering, not ended.
  bool get moving => playing && !buffering && !ended;

  @override
  bool operator ==(Object other) =>
      other is ExoClockSnapshot &&
      other.position == position &&
      other.speed == speed &&
      other.playing == playing &&
      other.buffering == buffering &&
      other.ended == ended;

  @override
  int get hashCode => Object.hash(position, speed, playing, buffering, ended);
}

/// Where an [ExoClock] reads its reports: anything that holds a current
/// [snapshot] and notifies its listeners when it may have changed. Tests
/// use a plain notifier; the app wraps the native player's controller.
abstract interface class ExoClockSource implements Listenable {
  ExoClockSnapshot get snapshot;
}

/// An [ExoClockSource] over the native player's value
/// ([OrvixExoController] in the app).
class ExoPlayerClockSource implements ExoClockSource {
  ExoPlayerClockSource(this.player);

  final ValueListenable<OrvixExoValue> player;

  @override
  ExoClockSnapshot get snapshot => ExoClockSnapshot.fromValue(player.value);

  @override
  void addListener(VoidCallback listener) => player.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => player.removeListener(listener);
}

/// [PlaybackClock] over the native ExoPlayer (Media3).
///
/// The native player reports its state every 500 ms, and also whenever the
/// playback state changes. Between reports, while the picture is moving
/// (playing, not buffering, not ended), the position is extrapolated with a
/// monotonic stopwatch at the current speed. The extrapolation stops
/// [maxInterpolation] of wall time after the last report, so a stalled
/// stream never runs subtitles ahead of the picture. While paused,
/// buffering or ended the position stays at the last report.
///
/// The player's value also changes for reasons that carry no new position
/// (subtitle cues, tracks, diagnostics); those notifications are ignored, so
/// they never pull the position back to the last report.
///
/// A report further than [seekThreshold] from the expected position is a
/// seek. The clock survives the screen replacing its native player (a
/// retried stream): [bind] moves it to the new one.
class ExoClock implements PlaybackClock {
  /// [startingAt]: where a resumed film goes on, until the player says so
  /// itself.
  ExoClock({
    ExoClockSource? source,
    Duration startingAt = Duration.zero,
    Duration Function()? monotonicNow,
    this.seekThreshold = const Duration(milliseconds: 1500),
    this.maxInterpolation = const Duration(milliseconds: 750),
  })  : _now = monotonicNow ?? _stopwatch(),
        _anchor = startingAt {
    _anchorAt = _now();
    if (source != null) {
      final initial = source.snapshot;
      if (initial.position > Duration.zero) _anchor = initial.position;
      _speed = initial.speed > 0 ? initial.speed : 1.0;
      _moving = initial.moving;
      _ended = initial.ended;
      _last = initial;
      _source = source;
      source.addListener(_onSourceChanged);
    }
  }

  /// A clock over the native player's controller, or an unbound clock when
  /// [player] is null (call [bindPlayer] once the player exists).
  factory ExoClock.forPlayer(
    ValueListenable<OrvixExoValue>? player, {
    Duration startingAt = Duration.zero,
    Duration Function()? monotonicNow,
  }) =>
      ExoClock(
        source: player == null ? null : ExoPlayerClockSource(player),
        startingAt: startingAt,
        monotonicNow: monotonicNow,
      );

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  /// A report this far from the expected position is a seek.
  final Duration seekThreshold;

  /// Longest wall time the position runs on after a report.
  final Duration maxInterpolation;

  final Duration Function() _now;
  final StreamController<ClockEvent> _events =
      StreamController<ClockEvent>.broadcast();

  ExoClockSource? _source;
  ExoClockSnapshot? _last;
  Duration _anchor;
  late Duration _anchorAt;
  double _speed = 1.0;
  bool _moving = false;
  bool _ended = false;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  /// Whether a source is attached.
  bool get isBound => _source != null;

  @override
  Stream<ClockEvent> get events => _events.stream;

  @override
  double get speed => _speed;

  @override
  bool get playing => _moving && !_ended;

  @override
  Duration get position => _positionAt(_now());

  Duration _positionAt(Duration now) {
    if (!playing) return _anchor;
    var elapsed = now - _anchorAt;
    if (elapsed.isNegative) elapsed = Duration.zero;
    if (elapsed > maxInterpolation) elapsed = maxInterpolation;
    return _anchor +
        Duration(microseconds: (elapsed.inMicroseconds * _speed).round());
  }

  /// Follows [source] from now on, and stops listening to the previous one.
  /// Its current snapshot is only a baseline: the clock keeps its position
  /// until the new source reports something different, so a fresh player
  /// that has not reported yet never moves the subtitles to zero.
  void bind(ExoClockSource? source) {
    if (_disposed || identical(source, _source)) return;
    _source?.removeListener(_onSourceChanged);
    _source = source;
    _last = source?.snapshot;
    source?.addListener(_onSourceChanged);
  }

  /// [bind] for the native player's controller; null detaches.
  void bindPlayer(ValueListenable<OrvixExoValue>? player) {
    if (_disposed) return;
    final current = _source;
    if (player != null &&
        current is ExoPlayerClockSource &&
        identical(current.player, player)) {
      return;
    }
    bind(player == null ? null : ExoPlayerClockSource(player));
  }

  void _onSourceChanged() {
    final source = _source;
    if (source == null) return;
    report(source.snapshot);
  }

  /// Takes one state report. Reports equal to the previous one are ignored.
  void report(ExoClockSnapshot snapshot) {
    if (_disposed) return;
    final last = _last;
    if (last != null && snapshot == last) return;
    _last = snapshot;
    final now = _now();

    if (snapshot.speed > 0 && snapshot.speed != _speed) {
      _reanchor(now);
      _speed = snapshot.speed;
      _emit(ClockEvent.rateChange(speed: _speed, position: _anchor));
    }

    if (last == null || snapshot.position != last.position) {
      final expected = _positionAt(now);
      _anchor = snapshot.position;
      _anchorAt = now;
      if ((snapshot.position - expected).abs() > seekThreshold) {
        _emit(ClockEvent.seek(from: expected, position: snapshot.position));
      }
    }

    if (_ended && !snapshot.ended) _ended = false;

    final moving = snapshot.moving;
    if (moving != _moving) {
      _reanchor(now);
      _moving = moving;
      _emit(ClockEvent.playStateChange(playing: moving, position: _anchor));
    }

    if (snapshot.ended && !_ended) {
      _reanchor(now);
      _ended = true;
      _emit(ClockEvent.ended(position: _anchor));
    }
  }

  /// Freezes the extrapolated position as the new anchor.
  void _reanchor(Duration now) {
    _anchor = _positionAt(now);
    _anchorAt = now;
  }

  void _emit(ClockEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  /// Stops listening to the player and closes [events].
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _source?.removeListener(_onSourceChanged);
    _source = null;
    await _events.close();
  }
}
