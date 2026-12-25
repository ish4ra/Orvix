// AI Sinhala V2 Phase 5: ExoClock (the PlaybackClock over the native
// ExoPlayer) and ExoAiSubtitleV2 (what the ExoPlayer screen creates). No
// platform channel is used: the player is a plain value notifier and time is
// a ManualTimeSource.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:orvix/ai_subtitles/ai_subtitle_controller.dart';
import 'package:orvix/ai_subtitles/core/playback_clock.dart';
import 'package:orvix/ai_subtitles/render/clocks/exo_clock.dart';
import 'package:orvix/ai_subtitles/render/exo_ai_subtitle_v2.dart';
import 'package:orvix/ai_subtitles/render/mpv_ai_subtitle_v2.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:orvix/services/orvix_exo_player.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/manual_time_source.dart';

const Duration _ms100 = Duration(milliseconds: 100);

Duration _ms(int value) => Duration(milliseconds: value);

OrvixExoValue _value({
  int positionMs = 0,
  double speed = 1.0,
  bool playing = true,
  OrvixExoState state = OrvixExoState.ready,
}) =>
    OrvixExoValue(
      state: state,
      playing: playing,
      playWhenReady: playing,
      position: _ms(positionMs),
      speed: speed,
    );

/// A stand-in for the native player's controller that counts listeners.
class _Player extends ValueNotifier<OrvixExoValue> {
  _Player([OrvixExoValue? initial]) : super(initial ?? const OrvixExoValue());

  int listeners = 0;

  bool get listened => listeners > 0;

  @override
  void addListener(VoidCallback listener) {
    listeners++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listeners--;
    super.removeListener(listener);
  }
}

class _Rig {
  _Rig({OrvixExoValue? initial})
      : time = ManualTimeSource(),
        player = _Player(initial ?? _value()) {
    clock = ExoClock(
      source: ExoPlayerClockSource(player),
      monotonicNow: () => time.now,
    );
    sub = clock.events.listen(events.add);
  }

  final ManualTimeSource time;
  final _Player player;
  late final ExoClock clock;
  final List<ClockEvent> events = <ClockEvent>[];
  late final StreamSubscription<ClockEvent> sub;

  /// The native 500 ms state report.
  void tick({
    required int positionMs,
    double speed = 1.0,
    bool playing = true,
    OrvixExoState state = OrvixExoState.ready,
  }) {
    player.value = _value(
      positionMs: positionMs,
      speed: speed,
      playing: playing,
      state: state,
    );
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  Future<void> close() async {
    await sub.cancel();
    await clock.dispose();
    player.dispose();
  }
}

void main() {
  group('ExoClock interpolation', () {
    test('runs on between 500 ms reports while playing', () async {
      final rig = _Rig(initial: _value(positionMs: 10000));
      expect(rig.clock.playing, isTrue);
      expect(rig.clock.position, _ms(10000));
      rig.time.advance(_ms(250));
      expect(rig.clock.position, _ms(10250));
      rig.time.advance(_ms(250));
      expect(rig.clock.position, _ms(10500));
      rig.tick(positionMs: 10500);
      expect(rig.clock.position, _ms(10500));
      rig.time.advance(_ms100);
      expect(rig.clock.position, _ms(10600));
      await rig.flush();
      expect(rig.events, isEmpty, reason: 'regular ticks are not events');
      await rig.close();
    });

    test('freezes while paused and resumes from the paused position',
        () async {
      final rig = _Rig(initial: _value(positionMs: 5000));
      rig.time.advance(_ms(300));
      rig.tick(positionMs: 5300, playing: false);
      expect(rig.clock.playing, isFalse);
      rig.time.advance(const Duration(seconds: 5));
      expect(rig.clock.position, _ms(5300));
      rig.tick(positionMs: 5300, playing: true);
      expect(rig.clock.playing, isTrue);
      rig.time.advance(_ms(200));
      expect(rig.clock.position, _ms(5500));
      await rig.flush();
      expect(rig.events, <ClockEvent>[
        ClockEvent.playStateChange(playing: false, position: _ms(5300)),
        ClockEvent.playStateChange(playing: true, position: _ms(5300)),
      ]);
      await rig.close();
    });

    test('freezes while buffering even though playWhenReady stays on',
        () async {
      final rig = _Rig(initial: _value(positionMs: 60000));
      rig.time.advance(_ms(400));
      expect(rig.clock.position, _ms(60400));
      // Media3 reports buffering with the position it stalled at.
      rig.tick(
        positionMs: 60400,
        playing: false,
        state: OrvixExoState.buffering,
      );
      rig.time.advance(const Duration(seconds: 3));
      expect(rig.clock.position, _ms(60400));
      expect(rig.clock.playing, isFalse);
      // A buffering report that still says playing is not moving either.
      rig.tick(
        positionMs: 60400,
        playing: true,
        state: OrvixExoState.buffering,
      );
      rig.time.advance(_ms(500));
      expect(rig.clock.position, _ms(60400));
      rig.tick(positionMs: 60400);
      rig.time.advance(_ms(250));
      expect(rig.clock.position, _ms(60650));
      await rig.close();
    });

    test('scales with the playback rate (0.5x, 1.5x, 2.0x)', () async {
      for (final speed in <double>[0.5, 1.5, 2.0]) {
        final rig = _Rig(initial: _value(positionMs: 1000));
        rig.tick(positionMs: 1000, speed: speed);
        expect(rig.clock.speed, speed);
        rig.time.advance(_ms(400));
        expect(
          rig.clock.position,
          _ms(1000 + (400 * speed).round()),
          reason: 'speed $speed',
        );
        await rig.flush();
        expect(
          rig.events,
          <ClockEvent>[ClockEvent.rateChange(speed: speed, position: _ms(1000))],
        );
        await rig.close();
      }
    });

    test('a rate change keeps the position reached at the old rate', () async {
      final rig = _Rig(initial: _value(positionMs: 0));
      rig.time.advance(_ms(400));
      // A report that only changes the rate (no new position).
      rig.player.value = rig.player.value.copyWith(speed: 2.0);
      expect(rig.clock.position, _ms(400));
      rig.time.advance(_ms(100));
      expect(rig.clock.position, _ms(600));
      await rig.close();
    });

    test('never runs more than 750 ms of wall time past the last report',
        () async {
      final rig = _Rig(initial: _value(positionMs: 20000));
      expect(rig.clock.maxInterpolation, _ms(750));
      rig.time.advance(const Duration(seconds: 5));
      expect(rig.clock.position, _ms(20750));
      final fast = _Rig(initial: _value(positionMs: 20000, speed: 2.0));
      fast.time.advance(const Duration(seconds: 5));
      expect(fast.clock.position, _ms(21500));
      await rig.close();
      await fast.close();
    });

    test('notifications without a new report (cues, tracks) change nothing',
        () async {
      final rig = _Rig(initial: _value(positionMs: 30000));
      rig.time.advance(_ms(400));
      rig.player.value = rig.player.value.copyWith(
        cueText: const <String>['Say my name.'],
        cueEvents: 1,
      );
      expect(rig.clock.position, _ms(30400),
          reason: 'a cue event must not pull the clock back to 30000');
      rig.time.advance(_ms(100));
      expect(rig.clock.position, _ms(30500));
      await rig.close();
    });
  });

  group('ExoClock events', () {
    test('a jump is a seek; a regular report is not', () async {
      final rig = _Rig(initial: _value(positionMs: 10000));
      rig.time.advance(_ms(500));
      rig.tick(positionMs: 10480);
      rig.time.advance(_ms(500));
      rig.tick(positionMs: 600000);
      rig.time.advance(_ms(500));
      rig.tick(positionMs: 5000);
      await rig.flush();
      expect(rig.events, <ClockEvent>[
        ClockEvent.seek(from: _ms(10980), position: _ms(600000)),
        ClockEvent.seek(from: _ms(600500), position: _ms(5000)),
      ]);
      await rig.close();
    });

    test('a seek while paused is reported and the clock stays paused',
        () async {
      final rig = _Rig(initial: _value(positionMs: 10000, playing: false));
      rig.tick(positionMs: 90000, playing: false);
      await rig.flush();
      expect(rig.events.single,
          ClockEvent.seek(from: _ms(10000), position: _ms(90000)));
      rig.time.advance(const Duration(seconds: 2));
      expect(rig.clock.position, _ms(90000));
      await rig.close();
    });

    test('the end of the media is reported once, and a seek back restarts',
        () async {
      final rig = _Rig(initial: _value(positionMs: 100000));
      rig.tick(
        positionMs: 100000,
        playing: false,
        state: OrvixExoState.ended,
      );
      rig.tick(
        positionMs: 100000,
        playing: false,
        state: OrvixExoState.ended,
      );
      expect(rig.clock.playing, isFalse);
      rig.tick(positionMs: 0);
      expect(rig.clock.playing, isTrue);
      await rig.flush();
      expect(rig.events.whereType<ClockEnded>(), hasLength(1));
      expect(rig.events.last, isA<ClockPlayStateChange>());
      await rig.close();
    });
  });

  group('ExoClock binding', () {
    test('a replaced player is followed without jumping to zero', () async {
      final rig = _Rig(initial: _value(positionMs: 42000));
      final retried = _Player(const OrvixExoValue());
      rig.clock.bindPlayer(retried);
      expect(rig.player.listened, isFalse);
      expect(retried.listened, isTrue);
      // The fresh player has not reported yet: the clock keeps its place.
      expect(rig.clock.position, _ms(42000));
      // Its first report (the resume position) is not a seek.
      retried.value = _value(positionMs: 42000);
      rig.time.advance(_ms(200));
      expect(rig.clock.position, _ms(42200));
      await rig.flush();
      expect(rig.events.whereType<ClockSeek>(), isEmpty);
      // The old player no longer moves the clock.
      rig.player.value = _value(positionMs: 999000);
      expect(rig.clock.position, _ms(42200));
      await rig.close();
      retried.dispose();
    });

    test('binding the same player twice keeps a single listener', () async {
      final rig = _Rig();
      expect(rig.player.listeners, 1);
      rig.clock.bindPlayer(rig.player);
      rig.clock.bindPlayer(rig.player);
      expect(rig.player.listeners, 1);
      await rig.clock.dispose();
      expect(rig.player.listeners, 0);
      await rig.close();
    });

    test('a resumed film: the clock is there before the player is', () async {
      final time = ManualTimeSource();
      const start = Duration(hours: 1);
      final clock = ExoClock.forPlayer(null,
          startingAt: start, monotonicNow: () => time.now);
      final events = <ClockEvent>[];
      final sub = clock.events.listen(events.add);
      expect(clock.position, start);

      // The player exists now, and says nothing about the position yet.
      final player = _Player();
      clock.bindPlayer(player);
      player.value = _value(playing: false, state: OrvixExoState.buffering);
      expect(clock.position, start);
      player.value = _value(
          positionMs: start.inMilliseconds - 400,
          playing: false,
          state: OrvixExoState.buffering);
      await pumpEventQueue();
      expect(clock.position, start - _ms(400));
      expect(events.whereType<ClockSeek>(), isEmpty,
          reason: 'nothing starts over because of it');
      await sub.cancel();
      await clock.dispose();
      player.dispose();
    });

    test('a player that is already playing knows better', () {
      final player = _Player(_value(positionMs: 5000));
      final clock =
          ExoClock.forPlayer(player, startingAt: const Duration(hours: 1));
      expect(clock.position, greaterThanOrEqualTo(_ms(5000)));
      expect(clock.position, lessThan(_ms(6000)));
      unawaited(clock.dispose());
      player.dispose();
    });

    test('dispose detaches the player and closes the event stream', () async {
      final rig = _Rig(initial: _value(positionMs: 1000));
      var done = false;
      rig.clock.events.listen(null, onDone: () => done = true);
      await rig.clock.dispose();
      expect(rig.clock.isDisposed, isTrue);
      expect(rig.player.listened, isFalse);
      rig.tick(positionMs: 900000);
      await rig.flush();
      expect(done, isTrue);
      expect(rig.events, isEmpty);
      await rig.clock.dispose();
      await rig.sub.cancel();
      rig.player.dispose();
    });

    test('an unbound clock stays at zero until a player is bound', () async {
      final time = ManualTimeSource();
      final clock = ExoClock.forPlayer(null, monotonicNow: () => time.now);
      expect(clock.isBound, isFalse);
      expect(clock.playing, isFalse);
      time.advance(const Duration(seconds: 1));
      expect(clock.position, Duration.zero);
      final player = _Player(_value(positionMs: 7000));
      clock.bindPlayer(player);
      player.value = _value(positionMs: 7500);
      expect(clock.playing, isTrue);
      expect(clock.position, _ms(7500));
      await clock.dispose();
      expect(player.listened, isFalse);
      player.dispose();
    });
  });

  group('ExoAiSubtitleV2 gate', () {
    tearDown(() => ExoAiSubtitleV2.debugControllerFactory = null);

    test('the kill switch defaults to false: nothing is created', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      expect(V2EnginePreferences.engineEnabledDefault, isFalse);
      var asked = false;
      var created = false;
      ExoAiSubtitleV2.debugControllerFactory = (prefs) {
        created = true;
        return AiSubtitleController(preferences: prefs);
      };
      final player = _Player(const OrvixExoValue());
      final v2 = await ExoAiSubtitleV2.attachIfEnabled(
        player: player,
        title: 'Film',
        aiSinhalaEnabled: () async {
          asked = true;
          return true;
        },
        mediaContext: () => throw StateError('must not be described'),
      );
      expect(v2, isNull);
      expect(asked, isFalse, reason: 'AI Sinhala is not even asked');
      expect(created, isFalse);
      expect(player.listened, isFalse);
      final stored = await SharedPreferences.getInstance();
      expect(stored.containsKey(V2EnginePreferences.engineEnabledKey), isFalse);
      player.dispose();
    });

    test('kill switch on: attaches only with AI Sinhala on', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        V2EnginePreferences.engineEnabledKey: true,
      });
      final prefs = V2EnginePreferences();
      expect(
        await ExoAiSubtitleV2.shouldAttach(
            preferences: prefs, aiSinhalaEnabled: () async => false),
        isFalse,
      );
      expect(
        await ExoAiSubtitleV2.shouldAttach(
            preferences: prefs,
            aiSinhalaEnabled: () async => throw StateError('x')),
        isFalse,
      );
      expect(
        await ExoAiSubtitleV2.shouldAttach(
            preferences: prefs, aiSinhalaEnabled: () async => true),
        isTrue,
      );
    });

    test('attach, offset, rebinding and a clean dispose', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        V2EnginePreferences.engineEnabledKey: true,
      });
      ExoAiSubtitleV2.debugControllerFactory =
          (prefs) => AiSubtitleController(
                preferences: prefs,
                storeRoot: () async => null,
              );
      final player = _Player(_value(positionMs: 3000));
      final v2 = await ExoAiSubtitleV2.attachIfEnabled(
        player: player,
        title: 'Film',
        aiSinhalaEnabled: () async => true,
        userOffset: _ms(-1500),
      );
      expect(v2, isNotNull);
      expect(identical(v2!.controller.clock, v2.clock), isTrue);
      expect(v2.controller.userOffset, _ms(-1500));
      expect(player.listened, isTrue);
      v2.setOffset(_ms(500));
      expect(v2.controller.userOffset, _ms(500));

      final retried = _Player(const OrvixExoValue());
      v2.bindPlayer(retried);
      expect(player.listened, isFalse);
      expect(retried.listened, isTrue);

      await v2.dispose();
      expect(v2.isDisposed, isTrue);
      expect(v2.clock.isDisposed, isTrue);
      expect(v2.controller.isDisposed, isTrue);
      expect(retried.listened, isFalse);
      // Safe after dispose.
      v2.setOffset(_ms(100));
      v2.bindPlayer(player);
      expect(player.listened, isFalse);
      await v2.dispose();
      player.dispose();
      retried.dispose();
    });

    test('the stand-in is the English text that V2 reads', () {
      OrvixExoTrack track(
        int group, {
        String? language,
        String? label,
        String mime = 'application/x-subrip',
        bool supported = true,
        bool forced = false,
      }) =>
          OrvixExoTrack(
            type: 'text',
            group: group,
            track: 0,
            language: language,
            label: label,
            mimeType: mime,
            supported: supported,
            forced: forced,
          );
      final pictures = track(1, language: 'en', mime: 'application/pgs');
      final forced = track(2, language: 'en', forced: true);
      final french = track(3, language: 'fr');
      final broken = track(4, language: 'en', supported: false);
      final sdh = track(5, language: 'en', label: 'English SDH');
      final full = track(6, language: 'en', label: 'English');
      final unlabeled = track(7);
      final all = <OrvixExoTrack>[pictures, forced, french, broken, sdh, full];
      expect(ExoAiSubtitleV2.standInFrom(all), same(full));
      expect(ExoAiSubtitleV2.standInFrom([french, unlabeled]), same(unlabeled));
      expect(ExoAiSubtitleV2.standInFrom([forced, french, pictures]),
          same(pictures));
      expect(ExoAiSubtitleV2.standInFrom([forced, french, broken]), isNull);

      const mpv = <mk.SubtitleTrack>[
        mk.SubtitleTrack('auto', null, null),
        mk.SubtitleTrack('no', null, null),
        mk.SubtitleTrack('1', null, 'fre'),
        mk.SubtitleTrack('2', 'English (forced)', 'eng'),
        mk.SubtitleTrack('3', null, 'eng', codec: 'hdmv_pgs_subtitle'),
      ];
      expect(MpvAiSubtitleV2.standInFrom(mpv)?.id, '3');
      expect(
        MpvAiSubtitleV2.standInFrom(
          <mk.SubtitleTrack>[...mpv, mk.SubtitleTrack('4', 'Full', 'eng')],
        )?.id,
        '4',
      );
      expect(MpvAiSubtitleV2.standInFrom(mpv.sublist(0, 4)), isNull);
    });

    test('media context follows the MPV rules for the local engine', () {
      final media = ExoAiSubtitleV2.mediaContextFor(
        url: 'http://127.0.0.1:11470/'
            '0123456789abcdef0123456789abcdef01234567/3',
        title: 'Film',
        releaseHint: 'Film.2024.1080p.mkv',
      );
      expect(media.infoHash, '0123456789abcdef0123456789abcdef01234567');
      expect(media.fileIndex, 3);
      expect(media.streamServerBaseUrl, 'http://127.0.0.1:11470');
      expect(media.releaseName, 'Film.2024.1080p.mkv');
    });
  });
}
