// A deterministic stand-in for a video player's clock (MPV or ExoPlayer),
// for the AI Sinhala V2 scheduling, prefetch and rendering tests.
//
// Position is computed from a ManualTimeSource: while playing it advances at
// [speed] times source time, and it stops at [duration] when one is set.
// Every state change is recorded in [changes] and broadcast on [onChange];
// [events] reports the same changes as PlaybackClock ClockEvents.
import 'dart:async';

import 'package:orvix/ai_subtitles/core/playback_clock.dart';

import 'manual_time_source.dart';

/// What changed on a [FakePlaybackClock].
enum FakeClockChangeKind {
  seek,
  rateChange,
  playStateChange,
  trackChange,
  ended
}

/// One recorded change on a [FakePlaybackClock].
class FakeClockChange {
  const FakeClockChange(
    this.kind, {
    required this.position,
    this.from,
    this.speed,
    this.playing,
    this.trackId,
  });

  final FakeClockChangeKind kind;

  /// Playback position right after the change.
  final Duration position;

  /// Position before a seek.
  final Duration? from;

  /// New speed, for [FakeClockChangeKind.rateChange].
  final double? speed;

  /// New play state, for [FakeClockChangeKind.playStateChange].
  final bool? playing;

  /// New track, for [FakeClockChangeKind.trackChange] (null: no track).
  final String? trackId;

  @override
  String toString() {
    switch (kind) {
      case FakeClockChangeKind.seek:
        return 'seek ${from?.inMilliseconds}->${position.inMilliseconds}';
      case FakeClockChangeKind.rateChange:
        return 'rate $speed @${position.inMilliseconds}';
      case FakeClockChangeKind.playStateChange:
        return '${playing == true ? 'play' : 'pause'} '
            '@${position.inMilliseconds}';
      case FakeClockChangeKind.trackChange:
        return 'track $trackId @${position.inMilliseconds}';
      case FakeClockChangeKind.ended:
        return 'ended @${position.inMilliseconds}';
    }
  }
}

class FakePlaybackClock implements PlaybackClock {
  FakePlaybackClock({
    ManualTimeSource? time,
    Duration position = Duration.zero,
    double speed = 1.0,
    bool playing = false,
    this.duration,
    String? trackId,
  })  : time = time ?? ManualTimeSource(),
        _anchorPosition = position,
        _speed = speed,
        _playing = playing,
        _trackId = trackId {
    _anchorAt = this.time.now;
  }

  /// The source of time; advance it to move playback forward.
  final ManualTimeSource time;

  /// Media duration, if known. Position never goes past it.
  final Duration? duration;

  Duration _anchorPosition;
  late Duration _anchorAt;
  double _speed;
  bool _playing;
  bool _ended = false;
  String? _trackId;

  final List<FakeClockChange> changes = <FakeClockChange>[];
  final StreamController<FakeClockChange> _changes =
      StreamController<FakeClockChange>.broadcast(sync: true);

  /// Every change, delivered synchronously as it happens.
  Stream<FakeClockChange> get onChange => _changes.stream;

  @override
  Stream<ClockEvent> get events => onChange.map(toClockEvent);

  /// The [ClockEvent] a [PlaybackClock] adapter reports for [change].
  static ClockEvent toClockEvent(FakeClockChange change) {
    switch (change.kind) {
      case FakeClockChangeKind.seek:
        return ClockEvent.seek(from: change.from!, position: change.position);
      case FakeClockChangeKind.rateChange:
        return ClockEvent.rateChange(
            speed: change.speed!, position: change.position);
      case FakeClockChangeKind.playStateChange:
        return ClockEvent.playStateChange(
            playing: change.playing!, position: change.position);
      case FakeClockChangeKind.trackChange:
        return ClockEvent.trackChange(
            trackId: change.trackId, position: change.position);
      case FakeClockChangeKind.ended:
        return ClockEvent.ended(position: change.position);
    }
  }

  @override
  double get speed => _speed;
  @override
  bool get playing => _playing;
  bool get ended => _ended;
  String? get trackId => _trackId;

  @override
  Duration get position {
    var value = _anchorPosition;
    if (_playing) {
      final elapsed = time.now - _anchorAt;
      value +=
          Duration(microseconds: (elapsed.inMicroseconds * _speed).round());
    }
    final limit = duration;
    if (limit != null && value > limit) value = limit;
    return value;
  }

  void play() => _setPlaying(true);

  void pause() => _setPlaying(false);

  void seek(Duration to) {
    final from = position;
    var target = to < Duration.zero ? Duration.zero : to;
    final limit = duration;
    if (limit != null && target > limit) target = limit;
    _reanchor(target);
    _ended = false;
    _record(FakeClockChange(FakeClockChangeKind.seek,
        position: target, from: from));
  }

  void setSpeed(double value) {
    if (value <= 0) {
      throw ArgumentError.value(value, 'value', 'speed must be positive');
    }
    if (value == _speed) return;
    _reanchor(position);
    _speed = value;
    _record(FakeClockChange(FakeClockChangeKind.rateChange,
        position: position, speed: value));
  }

  void switchTrack(String? id) {
    if (id == _trackId) return;
    _trackId = id;
    _record(FakeClockChange(FakeClockChangeKind.trackChange,
        position: position, trackId: id));
  }

  /// Reports the end of the media and pauses.
  void end() {
    final at = duration ?? position;
    _reanchor(at);
    _playing = false;
    _ended = true;
    _record(FakeClockChange(FakeClockChangeKind.ended, position: at));
  }

  Future<void> dispose() => _changes.close();

  void _setPlaying(bool value) {
    if (value == _playing) return;
    _reanchor(position);
    _playing = value;
    if (value) _ended = false;
    _record(FakeClockChange(FakeClockChangeKind.playStateChange,
        position: position, playing: value));
  }

  void _reanchor(Duration at) {
    _anchorPosition = at;
    _anchorAt = time.now;
  }

  void _record(FakeClockChange change) {
    changes.add(change);
    if (!_changes.isClosed) _changes.add(change);
  }
}
