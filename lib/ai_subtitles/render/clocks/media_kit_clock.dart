import 'dart:async';

import 'package:media_kit/media_kit.dart' as mk;

import '../../core/playback_clock.dart';

/// The `media_kit` player streams and current values a [MediaKitClock]
/// reads. Lets tests drive the clock without a native player.
class MediaKitClockSource {
  const MediaKitClockSource({
    required this.position,
    required this.rate,
    required this.playing,
    required this.completed,
    this.initialPosition = Duration.zero,
    this.initialRate = 1.0,
    this.initialPlaying = false,
  });

  /// Reads the streams and current state of [player].
  factory MediaKitClockSource.fromPlayer(mk.Player player) {
    final state = player.state;
    return MediaKitClockSource(
      position: player.stream.position,
      rate: player.stream.rate,
      playing: player.stream.playing,
      completed: player.stream.completed,
      initialPosition: state.position,
      initialRate: state.rate,
      initialPlaying: state.playing,
    );
  }

  final Stream<Duration> position;
  final Stream<double> rate;
  final Stream<bool> playing;
  final Stream<bool> completed;
  final Duration initialPosition;
  final double initialRate;
  final bool initialPlaying;
}

/// [PlaybackClock] over a `media_kit` (MPV) player.
///
/// MPV reports the position a few times a second. Between reports, while
/// playing, the position is extrapolated with a monotonic stopwatch at the
/// current rate, capped at [maxExtrapolation] so a stalled stream never
/// runs subtitles ahead of the picture. A report further than
/// [seekThreshold] from the expected position is reported as a seek.
///
/// A resumed film is opened at its beginning, and moved to where it goes on
/// a moment later. With `startingAt` the clock waits there meanwhile, for at
/// most [startPatience].
class MediaKitClock implements PlaybackClock {
  MediaKitClock(
    mk.Player player, {
    Duration startingAt = Duration.zero,
    Duration Function()? monotonicNow,
    Duration seekThreshold = const Duration(milliseconds: 1500),
    Duration maxExtrapolation = const Duration(seconds: 1),
  }) : this.fromSource(
          MediaKitClockSource.fromPlayer(player),
          startingAt: startingAt,
          monotonicNow: monotonicNow,
          seekThreshold: seekThreshold,
          maxExtrapolation: maxExtrapolation,
        );

  MediaKitClock.fromSource(
    MediaKitClockSource source, {
    Duration startingAt = Duration.zero,
    Duration Function()? monotonicNow,
    this.seekThreshold = const Duration(milliseconds: 1500),
    this.maxExtrapolation = const Duration(seconds: 1),
    this.startPatience = const Duration(seconds: 10),
  })  : _now = monotonicNow ?? _stopwatch(),
        _startingAt = startingAt > Duration.zero ? startingAt : null,
        _reported =
            startingAt > Duration.zero ? startingAt : source.initialPosition,
        _speed = source.initialRate > 0 ? source.initialRate : 1.0,
        _playing = source.initialPlaying {
    _reportedAt = _now();
    _subscriptions.addAll(<StreamSubscription<Object?>>[
      source.position.listen(_onPosition),
      source.rate.listen(_onRate),
      source.playing.listen(_onPlaying),
      source.completed.listen(_onCompleted),
    ]);
  }

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  /// A position report this far from the expected position is a seek.
  final Duration seekThreshold;

  /// Longest time the position runs on without a report.
  final Duration maxExtrapolation;

  /// How long the player may play from elsewhere before that counts.
  final Duration startPatience;

  final Duration Function() _now;
  final List<StreamSubscription<Object?>> _subscriptions =
      <StreamSubscription<Object?>>[];
  final StreamController<ClockEvent> _events =
      StreamController<ClockEvent>.broadcast();

  /// Where the film goes on, while the player has not been there yet.
  Duration? _startingAt;
  Duration? _firstReportAt;

  Duration _reported;
  late Duration _reportedAt;
  double _speed;
  bool _playing;
  bool _ended = false;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  @override
  Stream<ClockEvent> get events => _events.stream;

  @override
  double get speed => _speed;

  @override
  bool get playing => _playing && !_ended;

  @override
  Duration get position => _positionAt(_now());

  Duration _positionAt(Duration now) {
    if (!playing) return _reported;
    var elapsed = now - _reportedAt;
    if (elapsed.isNegative) elapsed = Duration.zero;
    if (elapsed > maxExtrapolation) elapsed = maxExtrapolation;
    return _reported +
        Duration(microseconds: (elapsed.inMicroseconds * _speed).round());
  }

  void _onPosition(Duration reported) {
    if (_disposed) return;
    final now = _now();
    final start = _startingAt;
    if (start != null) {
      final since = now - (_firstReportAt ??= now);
      final isThere = (reported - start).abs() < const Duration(seconds: 10);
      if (!isThere && since < startPatience) return;
      _startingAt = null;
    }
    final expected = _positionAt(now);
    _reported = reported;
    _reportedAt = now;
    if ((reported - expected).abs() > seekThreshold) {
      _ended = false;
      _emit(ClockEvent.seek(from: expected, position: reported));
    }
  }

  void _onRate(double rate) {
    if (_disposed || rate <= 0 || rate == _speed) return;
    _reanchor();
    _speed = rate;
    _emit(ClockEvent.rateChange(speed: rate, position: _reported));
  }

  void _onPlaying(bool value) {
    if (_disposed || value == _playing) return;
    _reanchor();
    _playing = value;
    if (value) _ended = false;
    _emit(ClockEvent.playStateChange(playing: value, position: _reported));
  }

  void _onCompleted(bool completed) {
    if (_disposed || !completed || _ended) return;
    _reanchor();
    _ended = true;
    _emit(ClockEvent.ended(position: _reported));
  }

  /// Freezes the extrapolated position as the new anchor.
  void _reanchor() {
    final now = _now();
    _reported = _positionAt(now);
    _reportedAt = now;
  }

  void _emit(ClockEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  /// Cancels every player subscription and closes [events].
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final subscriptions = List<StreamSubscription<Object?>>.of(_subscriptions);
    _subscriptions.clear();
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
    await _events.close();
  }
}
