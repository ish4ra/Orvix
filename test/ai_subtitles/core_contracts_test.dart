import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/core/playback_clock.dart';

import 'fakes/fake_playback_clock.dart';

void main() {
  group('CancelToken', () {
    test('starts live and cancels once', () {
      final source = CancelTokenSource();
      final token = source.token;
      expect(token.isCancelled, isFalse);
      token.throwIfCancelled();

      final reasons = <String?>[];
      token.onCancel(reasons.add);
      source.cancel('seek');
      source.cancel('again');

      expect(token.isCancelled, isTrue);
      expect(token.reason, 'seek');
      expect(reasons, <String?>['seek']);
      expect(
          token.throwIfCancelled,
          throwsA(isA<CancelledException>()
              .having((e) => e.reason, 'reason', 'seek')));
    });

    test('callbacks registered after cancel run immediately', () {
      final source = CancelTokenSource()..cancel();
      var ran = false;
      source.token.onCancel((_) => ran = true);
      expect(ran, isTrue);
    });

    test('unregistered callbacks do not run', () {
      final source = CancelTokenSource();
      var ran = false;
      final unregister = source.token.onCancel((_) => ran = true);
      unregister();
      source.cancel();
      expect(ran, isFalse);
    });

    test('every callback runs even if one throws; the first error surfaces',
        () {
      final source = CancelTokenSource();
      final order = <int>[];
      source.token.onCancel((_) {
        order.add(1);
        throw StateError('first');
      });
      source.token.onCancel((_) {
        order.add(2);
        throw StateError('second');
      });
      source.token.onCancel((_) => order.add(3));
      expect(
          () => source.cancel(),
          throwsA(
              isA<StateError>().having((e) => e.message, 'message', 'first')));
      expect(order, <int>[1, 2, 3]);
      expect(source.isCancelled, isTrue);
    });

    test('whenCancelled completes, before or after cancellation', () async {
      final before = CancelTokenSource();
      final pending = before.token.whenCancelled;
      before.cancel();
      await pending;

      final after = CancelTokenSource()..cancel();
      await after.token.whenCancelled;
    });

    test('a child follows its parent until disposed', () {
      final parent = CancelTokenSource();
      final child = CancelTokenSource(parent: parent.token);
      final detached = CancelTokenSource(parent: parent.token)..dispose();
      parent.cancel('closed');
      expect(child.token.isCancelled, isTrue);
      expect(child.token.reason, 'closed');
      expect(detached.token.isCancelled, isFalse);
    });

    test('cancelling a child leaves the parent alone', () {
      final parent = CancelTokenSource();
      CancelTokenSource(parent: parent.token).cancel();
      expect(parent.isCancelled, isFalse);
    });

    test('CancelToken.none never cancels', () {
      var ran = false;
      CancelToken.none.onCancel((_) => ran = true);
      final child = CancelTokenSource(parent: CancelToken.none);
      expect(CancelToken.none.isCancelled, isFalse);
      expect(ran, isFalse);
      child.cancel();
      expect(CancelToken.none.isCancelled, isFalse);
    });
  });

  group('PlaybackClock contract (FakePlaybackClock)', () {
    test('reports discontinuities as ClockEvents in order', () async {
      final clock = FakePlaybackClock(duration: const Duration(seconds: 30));
      final PlaybackClock contract = clock;
      final events = <ClockEvent>[];
      final subscription = contract.events.listen(events.add);

      clock.play();
      clock.time.advance(const Duration(seconds: 2));
      clock.seek(const Duration(seconds: 10));
      clock.setSpeed(2);
      clock.switchTrack('si');
      clock.time.advance(const Duration(seconds: 1));
      clock.pause();
      clock.end();
      await subscription.cancel();

      expect(events, const <ClockEvent>[
        ClockEvent.playStateChange(playing: true, position: Duration.zero),
        ClockEvent.seek(
            from: Duration(seconds: 2), position: Duration(seconds: 10)),
        ClockEvent.rateChange(speed: 2, position: Duration(seconds: 10)),
        ClockEvent.trackChange(trackId: 'si', position: Duration(seconds: 10)),
        ClockEvent.playStateChange(
            playing: false, position: Duration(seconds: 12)),
        ClockEvent.ended(position: Duration(seconds: 30)),
      ]);
      expect(contract.position, const Duration(seconds: 30));
      expect(contract.playing, isFalse);
      expect(contract.speed, 2);
    });

    test('ClockEvent is sealed: switches are exhaustive', () {
      String describe(ClockEvent event) => switch (event) {
            ClockSeek(:final from) => 'seek from ${from.inSeconds}',
            ClockRateChange(:final speed) => 'rate $speed',
            ClockPlayStateChange(:final playing) => 'playing $playing',
            ClockTrackChange(:final trackId) => 'track $trackId',
            ClockEnded() => 'ended',
          };
      expect(
          describe(const ClockEvent.seek(
              from: Duration(seconds: 3), position: Duration.zero)),
          'seek from 3');
      expect(
          describe(const ClockEvent.ended(position: Duration.zero)), 'ended');
    });

    test('events is a broadcast stream', () {
      final clock = FakePlaybackClock();
      final a = <ClockEvent>[];
      final b = <ClockEvent>[];
      final s1 = clock.events.listen(a.add);
      final s2 = clock.events.listen(b.add);
      clock.play();
      expect(a, hasLength(1));
      expect(b, hasLength(1));
      unawaited(s1.cancel());
      unawaited(s2.cancel());
    });
  });
}
