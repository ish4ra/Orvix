// The shared AI subtitle test fakes must themselves be deterministic.
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_playback_clock.dart';
import 'fakes/manual_time_source.dart';

void main() {
  group('ManualTimeSource', () {
    test('fires callbacks in due order, then scheduling order', () {
      final time = ManualTimeSource();
      final fired = <String>[];
      time.schedule(const Duration(seconds: 2),
          () => fired.add('b@${time.now.inSeconds}'));
      time.schedule(const Duration(seconds: 1),
          () => fired.add('a@${time.now.inSeconds}'));
      time.schedule(const Duration(seconds: 2),
          () => fired.add('c@${time.now.inSeconds}'));
      time.advance(const Duration(seconds: 1));
      expect(fired, <String>['a@1']);
      time.advance(const Duration(seconds: 5));
      expect(fired, <String>['a@1', 'b@2', 'c@2']);
      expect(time.now, const Duration(seconds: 6));
      expect(time.pendingTimers, 0);
    });

    test('cancelled timers never fire; nested timers fire in the same call',
        () {
      final time = ManualTimeSource();
      final fired = <String>[];
      final cancelled =
          time.schedule(const Duration(seconds: 1), () => fired.add('x'));
      time.schedule(const Duration(seconds: 1), () {
        fired.add('outer');
        time.schedule(const Duration(seconds: 1), () => fired.add('inner'));
      });
      cancelled.cancel();
      expect(cancelled.isActive, isFalse);
      time.advance(const Duration(seconds: 3));
      expect(fired, <String>['outer', 'inner']);
    });

    test('time cannot move backwards', () {
      expect(() => ManualTimeSource().advance(const Duration(seconds: -1)),
          throwsArgumentError);
    });
  });

  group('FakePlaybackClock', () {
    test('advances only while playing, at the current speed', () {
      final clock = FakePlaybackClock();
      clock.time.advance(const Duration(seconds: 5));
      expect(clock.position, Duration.zero);

      clock.play();
      clock.time.advance(const Duration(seconds: 2));
      expect(clock.position, const Duration(seconds: 2));

      clock.setSpeed(1.5);
      clock.time.advance(const Duration(seconds: 2));
      expect(clock.position, const Duration(seconds: 5));

      clock.pause();
      clock.time.advance(const Duration(seconds: 10));
      expect(clock.position, const Duration(seconds: 5));
    });

    test('seek, track change and end are recorded in order', () {
      final clock = FakePlaybackClock(
        duration: const Duration(seconds: 30),
        trackId: 'en',
      );
      final seen = <String>[];
      clock.onChange.listen((change) => seen.add(change.toString()));

      clock.play();
      clock.time.advance(const Duration(seconds: 1));
      clock.seek(const Duration(seconds: 20));
      clock.switchTrack('si');
      clock.time.advance(const Duration(seconds: 60));
      expect(clock.position, const Duration(seconds: 30),
          reason: 'position stops at the media duration');
      clock.end();

      expect(seen, <String>[
        'play @0',
        'seek 1000->20000',
        'track si @20000',
        'ended @30000',
      ]);
      expect(clock.changes.map((c) => c.toString()), seen);
      expect(clock.playing, isFalse);
      expect(clock.ended, isTrue);
    });

    test('seeks are clamped to the media', () {
      final clock = FakePlaybackClock(duration: const Duration(seconds: 10));
      clock.seek(const Duration(seconds: -3));
      expect(clock.position, Duration.zero);
      clock.seek(const Duration(minutes: 5));
      expect(clock.position, const Duration(seconds: 10));
    });
  });
}
