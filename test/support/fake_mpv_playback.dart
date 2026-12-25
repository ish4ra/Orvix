import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:orvix/services/playback_service.dart';

/// A film that plays in MPV without its native library, so that a widget
/// test can show the real MPV player screen.
class FakeMpvPlayback implements PlaybackService {
  FakeMpvPlayback({
    this.position = const Duration(minutes: 47, seconds: 19),
    this.duration = const Duration(hours: 2, minutes: 8, seconds: 14),
    this.buffer = const Duration(minutes: 52),
    this.openError,
  });

  final Duration position;
  final Duration duration;
  final Duration buffer;

  /// The tracks that the film reports.
  static const tracks = Tracks(
    audio: [
      AudioTrack('1', 'Surround 5.1', 'eng', codec: 'eac3'),
      AudioTrack('2', 'Stereo', 'eng', codec: 'aac'),
    ],
    subtitle: [
      SubtitleTrack('3', null, 'eng', codec: 'subrip'),
      SubtitleTrack('4', null, 'sin', codec: 'subrip'),
    ],
  );

  /// Set to make the source fail to open.
  final Object? openError;

  /// How often a source was opened.
  int opens = 0;

  @override
  final FakeMpvPlayer player = FakeMpvPlayer();

  @override
  late final VideoController controller = _FakeVideoController(player);

  @override
  Future<void> open(
    String url, {
    String? title,
    Map<String, String>? httpHeaders,
    bool play = true,
    bool Function()? isCancelled,
  }) async {
    opens++;
    final error = openError;
    if (error != null) throw error;
    player.emit(
      playing: play,
      duration: duration,
      buffer: buffer,
      position: position,
    );
  }

  @override
  Future<void> stop() => player.stop();

  @override
  Future<void> dispose() => player.dispose();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// The part of media_kit's player that the MPV screen uses.
class FakeMpvPlayer implements Player {
  PlayerState _state = const PlayerState(tracks: FakeMpvPlayback.tracks);

  final _playing = StreamController<bool>.broadcast();
  final _completed = StreamController<bool>.broadcast();
  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _buffer = StreamController<Duration>.broadcast();
  final _volume = StreamController<double>.broadcast();
  final _rate = StreamController<double>.broadcast();

  /// Every position the screen asked for.
  final List<Duration> seeks = [];

  @override
  PlatformPlayer? platform;

  @override
  PlayerState get state => _state;

  @override
  late final PlayerStream stream = PlayerStream(
    const Stream.empty(),
    _playing.stream,
    _completed.stream,
    _position.stream,
    _duration.stream,
    _volume.stream,
    _rate.stream,
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    _buffer.stream,
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
  );

  void emit({
    bool? playing,
    bool? completed,
    Duration? duration,
    Duration? buffer,
    Duration? position,
  }) {
    _state = _state.copyWith(
      playing: playing,
      completed: completed,
      duration: duration,
      buffer: buffer,
      position: position,
    );
    if (duration != null) _duration.add(duration);
    if (buffer != null) _buffer.add(buffer);
    if (playing != null) _playing.add(playing);
    if (position != null) _position.add(position);
    if (completed != null) _completed.add(completed);
  }

  @override
  Future<void> play() async => emit(playing: true);

  @override
  Future<void> pause() async => emit(playing: false);

  @override
  Future<void> playOrPause() async => emit(playing: !_state.playing);

  @override
  Future<void> stop() async => emit(playing: false);

  @override
  Future<void> seek(Duration duration) async {
    seeks.add(duration);
    emit(position: duration);
  }

  @override
  Future<void> setRate(double rate) async {
    _state = _state.copyWith(rate: rate);
    _rate.add(rate);
  }

  @override
  Future<void> setVolume(double volume) async {
    _state = _state.copyWith(volume: volume);
    _volume.add(volume);
  }

  @override
  Future<void> dispose() async {
    await Future.wait([
      _playing.close(),
      _completed.close(),
      _position.close(),
      _duration.close(),
      _buffer.close(),
      _volume.close(),
      _rate.close(),
    ]);
  }

  // Everything else (tracks, audio devices, playlists) does nothing here.
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.isMethod ? Future<void>.value() : null;
}

/// Shows no picture: there is no texture in a widget test.
class _FakeVideoController implements VideoController {
  _FakeVideoController(this.player);

  @override
  final Player player;

  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);

  @override
  final id = ValueNotifier<int?>(null);

  @override
  final rect = ValueNotifier<Rect?>(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
