/// The video player's clock as the V2 subtitle engine sees it, independent
/// of the player engine (MPV or ExoPlayer).
///
/// Implementations adapt one engine. [position] must be cheap to read: the
/// subtitle layer polls it every frame. [events] reports discontinuities
/// that the engine must react to (dropping a prefetch window after a seek,
/// for example) and must not be used for regular position ticks.
abstract interface class PlaybackClock {
  /// Current media position.
  Duration get position;

  /// Playback rate; 1.0 is normal speed.
  double get speed;

  /// Whether the media is playing (not paused, not ended).
  bool get playing;

  /// Discontinuities, in the order they happened. A broadcast stream.
  Stream<ClockEvent> get events;
}

/// A discontinuity reported by a [PlaybackClock].
sealed class ClockEvent {
  const ClockEvent({required this.position});

  const factory ClockEvent.seek({
    required Duration from,
    required Duration position,
  }) = ClockSeek;

  const factory ClockEvent.rateChange({
    required double speed,
    required Duration position,
  }) = ClockRateChange;

  const factory ClockEvent.playStateChange({
    required bool playing,
    required Duration position,
  }) = ClockPlayStateChange;

  const factory ClockEvent.trackChange({
    required String? trackId,
    required Duration position,
  }) = ClockTrackChange;

  const factory ClockEvent.ended({required Duration position}) = ClockEnded;

  /// Media position right after the event.
  final Duration position;
}

/// The user or the player jumped from [from] to [position].
final class ClockSeek extends ClockEvent {
  const ClockSeek({required this.from, required super.position});

  final Duration from;

  @override
  bool operator ==(Object other) =>
      other is ClockSeek && other.from == from && other.position == position;

  @override
  int get hashCode => Object.hash('seek', from, position);

  @override
  String toString() =>
      'ClockSeek(${from.inMilliseconds} -> ${position.inMilliseconds} ms)';
}

/// Playback speed changed to [speed].
final class ClockRateChange extends ClockEvent {
  const ClockRateChange({required this.speed, required super.position});

  final double speed;

  @override
  bool operator ==(Object other) =>
      other is ClockRateChange &&
      other.speed == speed &&
      other.position == position;

  @override
  int get hashCode => Object.hash('rate', speed, position);

  @override
  String toString() =>
      'ClockRateChange($speed at ${position.inMilliseconds} ms)';
}

/// Playback started ([playing] true) or paused.
final class ClockPlayStateChange extends ClockEvent {
  const ClockPlayStateChange({required this.playing, required super.position});

  final bool playing;

  @override
  bool operator ==(Object other) =>
      other is ClockPlayStateChange &&
      other.playing == playing &&
      other.position == position;

  @override
  int get hashCode => Object.hash('play', playing, position);

  @override
  String toString() => 'ClockPlayStateChange(${playing ? 'playing' : 'paused'}'
      ' at ${position.inMilliseconds} ms)';
}

/// The selected subtitle or audio track changed; null means no track.
final class ClockTrackChange extends ClockEvent {
  const ClockTrackChange({required this.trackId, required super.position});

  final String? trackId;

  @override
  bool operator ==(Object other) =>
      other is ClockTrackChange &&
      other.trackId == trackId &&
      other.position == position;

  @override
  int get hashCode => Object.hash('track', trackId, position);

  @override
  String toString() =>
      'ClockTrackChange($trackId at ${position.inMilliseconds} ms)';
}

/// Playback reached the end of the media.
final class ClockEnded extends ClockEvent {
  const ClockEnded({required super.position});

  @override
  bool operator ==(Object other) =>
      other is ClockEnded && other.position == position;

  @override
  int get hashCode => Object.hash('ended', position);

  @override
  String toString() => 'ClockEnded(at ${position.inMilliseconds} ms)';
}
