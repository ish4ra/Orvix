// AI Sinhala V2 Phase 3: the kill switch and V2 preferences, MediaKitClock,
// SinhalaSubtitleLayer and AiSubtitleController. No native player, network
// or keychain is used: the clock, provider and time are fakes.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/ai_subtitle_controller.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/core/playback_clock.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/core/subtitle_timeline.dart';
import 'package:orvix/ai_subtitles/render/clocks/media_kit_clock.dart';
import 'package:orvix/ai_subtitles/render/mpv_ai_subtitle_v2.dart';
import 'package:orvix/ai_subtitles/render/sinhala_subtitle_layer.dart';
import 'package:orvix/ai_subtitles/schedule/session_state.dart';
import 'package:orvix/ai_subtitles/translate/contract/prompt_builder.dart';
import 'package:orvix/ai_subtitles/translate/provider_registry.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:orvix/models/media_item.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_playback_clock.dart';
import 'fakes/manual_time_source.dart';
import 'fakes/scripted_provider.dart';

const String _fakeKey = 'AIzaSyFAKE-orvix-test-key-000000000000000';

const SourceIdentity _embedded = SourceIdentity(
  kind: 'embedded',
  locator: '2',
  timingTrust: TimingTrust.exact,
);

class _Harness {
  _Harness({
    Map<String, Object> prefs = const <String, Object>{},
    ProviderResolver? resolver,
  }) : time = ManualTimeSource() {
    SharedPreferences.setMockInitialValues(prefs);
    clock = FakePlaybackClock(time: time);
    provider = ScriptedProvider();
    controller = AiSubtitleController(
      preferences: V2EnginePreferences(),
      providerResolver: resolver ??
          (_) async => ResolvedProvider(
                provider: provider,
                config: ProviderRegistry.gemini,
              ),
      storeRoot: () async => null,
      timerFactory: manualTimers(time),
      monotonicNow: () => time.now,
    );
  }

  final ManualTimeSource time;
  late final FakePlaybackClock clock;
  late final ScriptedProvider provider;
  late final AiSubtitleController controller;

  Future<void> start(List<NormalizedCue> cues) async {
    controller.attachClock(clock);
    await controller.startSession(
      mediaIdentity: 'movie:tt0000001',
      metadata: const TitleMetadata(title: 'Test'),
    );
    await controller.setTranscript(SubtitleTimeline(cues), source: _embedded);
  }
}

Widget _host(AiSubtitleController controller) => Directionality(
      textDirection: TextDirection.ltr,
      child: SinhalaSubtitleLayer(controller: controller),
    );

List<String> _texts(WidgetTester tester) => tester
    .widgetList<Text>(find.descendant(
      of: find.byType(SinhalaSubtitleLayer),
      matching: find.byType(Text),
    ))
    .map((text) => text.data ?? '')
    .toList();

Text _textByKey(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey<String>(key)));

NormalizedCue _cue(int startMs, int endMs, String text,
        {CueFlags flags = CueFlags.none}) =>
    NormalizedCue(
      start: Duration(milliseconds: startMs),
      end: Duration(milliseconds: endMs),
      lines: <CueLine>[CueLine(text)],
      flags: flags,
    );

void main() {
  group('V2EnginePreferences', () {
    test('the kill switch defaults to false and reading never writes it',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = V2EnginePreferences();
      expect(V2EnginePreferences.engineEnabledKey, 'orvix_ai_sub_engine_v2_v1');
      expect(V2EnginePreferences.engineEnabledDefault, isFalse);
      expect(await prefs.isV2EngineEnabled(), isFalse);
      final stored = await SharedPreferences.getInstance();
      expect(stored.containsKey(V2EnginePreferences.engineEnabledKey), isFalse);
    });

    test('only an explicit true switches V2 on', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        V2EnginePreferences.engineEnabledKey: 'true',
      });
      expect(await V2EnginePreferences().isV2EngineEnabled(), isFalse);
      SharedPreferences.setMockInitialValues(<String, Object>{
        V2EnginePreferences.engineEnabledKey: true,
      });
      expect(await V2EnginePreferences().isV2EngineEnabled(), isTrue);
    });

    test('unreadable preferences mean off', () async {
      final prefs = V2EnginePreferences(
        prefs: () => Future<SharedPreferences>.error(StateError('no prefs')),
      );
      expect(await prefs.isV2EngineEnabled(), isFalse);
      final settings = await prefs.load();
      expect(settings.providerId, V2EnginePreferences.defaultProviderId);
    });

    test('V2 keys are separate from the legacy engine keys', () {
      for (final key in V2EnginePreferences.allKeys) {
        expect(key, startsWith('orvix_ai_sub_'));
        expect(key, isNot(startsWith('orvix_ai_sinhala_')));
        expect(key, endsWith('_v1'));
      }
      expect(V2EnginePreferences.allKeys.toSet(), hasLength(8));
    });

    test('settings round-trip with defaults and clamping', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = V2EnginePreferences();
      final defaults = await prefs.load();
      expect(defaults.tone, TranslationTone.spoken);
      expect(defaults.hardGate, isFalse);
      expect(defaults.dualSubtitles, isFalse);
      expect(defaults.cacheBudgetMb, 150);
      await prefs.save(const V2EngineSettings(
        providerId: 'gemini',
        model: 'gemini-x',
        tone: TranslationTone.formal,
        hardGate: true,
        dualSubtitles: true,
        cacheBudgetMb: 99999,
      ));
      final loaded = await prefs.load();
      expect(loaded.providerId, 'gemini');
      expect(loaded.model, 'gemini-x');
      expect(loaded.tone, TranslationTone.formal);
      expect(loaded.hardGate, isTrue);
      expect(loaded.dualSubtitles, isTrue);
      expect(loaded.cacheBudgetMb, V2EnginePreferences.maxCacheBudgetMb);
      // Saving settings never turns the engine on.
      expect(await prefs.isV2EngineEnabled(), isFalse);
    });
  });

  group('MpvAiSubtitleV2 gate', () {
    test('kill switch off: AI Sinhala is not even asked', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      var asked = false;
      final attach = await MpvAiSubtitleV2.shouldAttach(
        preferences: V2EnginePreferences(),
        aiSinhalaEnabled: () async {
          asked = true;
          return true;
        },
      );
      expect(attach, isFalse);
      expect(asked, isFalse);
    });

    test('kill switch on: attaches only when AI Sinhala is enabled', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        V2EnginePreferences.engineEnabledKey: true,
      });
      final prefs = V2EnginePreferences();
      expect(
        await MpvAiSubtitleV2.shouldAttach(
            preferences: prefs, aiSinhalaEnabled: () async => false),
        isFalse,
      );
      expect(
        await MpvAiSubtitleV2.shouldAttach(
            preferences: prefs,
            aiSinhalaEnabled: () async => throw StateError('x')),
        isFalse,
      );
      expect(
        await MpvAiSubtitleV2.shouldAttach(
            preferences: prefs, aiSinhalaEnabled: () async => true),
        isTrue,
      );
    });

    test('media identity and metadata', () {
      const episode = EpisodeItem(
        id: 'tt1:2:3',
        season: 2,
        episode: 3,
        title: 'Ep',
      );
      expect(
        MpvAiSubtitleV2.mediaIdentityFor(title: 'Film'),
        'title:Film',
      );
      expect(
        MpvAiSubtitleV2.mediaIdentityFor(title: 'Show', episode: episode),
        'title:Show:2:3',
      );
      final meta = MpvAiSubtitleV2.metadataFor(title: 'Show', episode: episode);
      expect(meta.season, 2);
      expect(meta.episode, 3);
      expect(meta.title, 'Show');
    });
  });

  group('MediaKitClock', () {
    late StreamController<Duration> position;
    late StreamController<double> rate;
    late StreamController<bool> playing;
    late StreamController<bool> completed;
    late Duration now;
    late MediaKitClock clock;
    late List<ClockEvent> events;

    setUp(() {
      position = StreamController<Duration>.broadcast(sync: true);
      rate = StreamController<double>.broadcast(sync: true);
      playing = StreamController<bool>.broadcast(sync: true);
      completed = StreamController<bool>.broadcast(sync: true);
      now = Duration.zero;
      clock = MediaKitClock.fromSource(
        MediaKitClockSource(
          position: position.stream,
          rate: rate.stream,
          playing: playing.stream,
          completed: completed.stream,
          initialPosition: const Duration(seconds: 10),
        ),
        monotonicNow: () => now,
      );
      events = <ClockEvent>[];
      clock.events.listen(events.add);
    });

    tearDown(() async {
      await clock.dispose();
    });

    test('interpolates while playing, capped without fresh reports', () async {
      expect(clock.position, const Duration(seconds: 10));
      playing.add(true);
      now += const Duration(milliseconds: 300);
      expect(clock.position, const Duration(milliseconds: 10300));
      rate.add(2.0);
      now += const Duration(milliseconds: 200);
      expect(clock.position, const Duration(milliseconds: 10700));
      // No report for a long time (a stall): never more than 1 s ahead.
      now += const Duration(seconds: 5);
      expect(clock.position, const Duration(milliseconds: 12300));
      await pumpEventQueue();
      expect(events.whereType<ClockPlayStateChange>(), hasLength(1));
      expect(events.whereType<ClockRateChange>().single.speed, 2.0);
    });

    test('a jump in the reported position is a seek; small drift is not',
        () async {
      playing.add(true);
      now += const Duration(milliseconds: 250);
      position.add(const Duration(milliseconds: 10240));
      now += const Duration(milliseconds: 250);
      position.add(const Duration(minutes: 30));
      await pumpEventQueue();
      final seeks = events.whereType<ClockSeek>().toList();
      expect(seeks, hasLength(1));
      expect(seeks.single.position, const Duration(minutes: 30));
      expect(clock.position, const Duration(minutes: 30));
    });

    test('pause holds the position; completion ends playback', () async {
      playing.add(true);
      now += const Duration(milliseconds: 500);
      playing.add(false);
      final held = clock.position;
      now += const Duration(seconds: 3);
      expect(clock.position, held);
      completed.add(true);
      await pumpEventQueue();
      expect(events.last, isA<ClockEnded>());
      expect(clock.playing, isFalse);
    });

    group('with a film that goes on at 1:00:00', () {
      const start = Duration(hours: 1);

      setUp(() async {
        await clock.dispose();
        clock = MediaKitClock.fromSource(
          MediaKitClockSource(
            position: position.stream,
            rate: rate.stream,
            playing: playing.stream,
            completed: completed.stream,
          ),
          startingAt: start,
          monotonicNow: () => now,
        );
        clock.events.listen(events.add);
      });

      test('its first seconds, before the player goes there, do not count',
          () async {
        expect(clock.position, start);
        // MPV opens the file, plays from the beginning and then goes there.
        playing.add(true);
        for (var ms = 0; ms < 3000; ms += 250) {
          position.add(Duration(milliseconds: ms));
          now += const Duration(milliseconds: 250);
          expect(clock.position, greaterThanOrEqualTo(start));
          expect(clock.position, lessThan(start + const Duration(seconds: 2)));
        }
        position.add(start - const Duration(milliseconds: 300));
        expect(clock.position, start - const Duration(milliseconds: 300));
        await pumpEventQueue();
        expect(events.whereType<ClockSeek>(), isEmpty);
        // From now on every jump counts.
        position.add(const Duration(seconds: 3));
        await pumpEventQueue();
        expect(events.whereType<ClockSeek>(), hasLength(1));
      });

      test('a player that never goes there is followed after 10 seconds',
          () async {
        playing.add(true);
        for (var s = 0; s <= 9; s++) {
          position.add(Duration(seconds: s));
          now += const Duration(seconds: 1);
        }
        expect(clock.position, greaterThanOrEqualTo(start));
        position.add(const Duration(seconds: 10));
        expect(clock.position, const Duration(seconds: 10));
        await pumpEventQueue();
        expect(events.whereType<ClockSeek>().single.position,
            const Duration(seconds: 10));
      });
    });

    test('dispose cancels every player subscription', () async {
      expect(position.hasListener, isTrue);
      await clock.dispose();
      expect(position.hasListener, isFalse);
      expect(rate.hasListener, isFalse);
      expect(playing.hasListener, isFalse);
      expect(completed.hasListener, isFalse);
      expect(clock.isDisposed, isTrue);
    });
  });

  group('SinhalaSubtitleLayer', () {
    testWidgets('shows a cue only within its time, Sinhala once it arrives',
        (tester) async {
      final h = _Harness();
      await h.start(<NormalizedCue>[
        _cue(1000, 3000, 'This is the first line here'),
        _cue(4000, 6000, 'This is the second line here'),
      ]);
      await tester.pumpWidget(_host(h.controller));
      expect(_texts(tester).where((t) => !t.startsWith('සිංහල •')), isEmpty);

      h.clock.seek(const Duration(milliseconds: 1500));
      await tester.pump();
      expect(_texts(tester), contains('This is the first line here'));
      // Still catching up: the English is dimmed.
      final english = _textByKey(tester, 'ai-sub-en');
      expect(english.style!.color!.a, closeTo(0.6, 0.01));

      h.provider.calls.first.item('1');
      await tester.pump();
      await tester.pump();
      expect(_texts(tester), contains(fakeSinhalaFor('1')));
      expect(_texts(tester), isNot(contains('This is the first line here')));

      h.clock.seek(const Duration(milliseconds: 3500));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('ai-sub-si')), findsNothing);
      expect(find.byKey(const ValueKey<String>('ai-sub-en')), findsNothing);
      h.controller.dispose();
    });

    testWidgets('overlapping cues stack in start order; top cues go up',
        (tester) async {
      final h = _Harness();
      await h.start(<NormalizedCue>[
        _cue(0, 4000, 'Alpha speaks first in this scene'),
        _cue(1000, 3000, 'Bravo answers right after that'),
        _cue(1000, 3000, 'SIGN ON THE WALL',
            flags: const CueFlags(top: true, sign: true)),
      ]);
      h.clock.seek(const Duration(milliseconds: 1500));
      await tester.pumpWidget(_host(h.controller));
      final texts =
          _texts(tester).where((t) => !t.startsWith('සිංහල •')).toList();
      expect(texts.indexOf('Alpha speaks first in this scene'),
          lessThan(texts.indexOf('Bravo answers right after that')));
      final topY = tester.getTopLeft(find.text('SIGN ON THE WALL')).dy;
      final bottomY =
          tester.getTopLeft(find.text('Alpha speaks first in this scene')).dy;
      expect(topY, lessThan(bottomY));
      h.controller.dispose();
    });

    testWidgets('the user offset shifts every cue', (tester) async {
      final h = _Harness();
      await h.start(<NormalizedCue>[
        _cue(1000, 2000, 'Offset line that we can see'),
      ]);
      h.clock.seek(const Duration(milliseconds: 1500));
      await tester.pumpWidget(_host(h.controller));
      expect(find.text('Offset line that we can see'), findsOneWidget);

      h.controller.setUserOffset(const Duration(seconds: 2));
      await tester.pump();
      await tester.pump();
      expect(find.text('Offset line that we can see'), findsNothing);
      h.clock.seek(const Duration(milliseconds: 3500));
      await tester.pump();
      expect(find.text('Offset line that we can see'), findsOneWidget);
      h.controller.dispose();
    });

    testWidgets('dual subtitles add a small English line under the Sinhala',
        (tester) async {
      final h = _Harness(prefs: <String, Object>{
        V2EnginePreferences.dualSubtitlesKey: true,
      });
      await h.start(<NormalizedCue>[
        _cue(0, 2000, 'Dual line for both languages here'),
      ]);
      h.provider.calls.first.item('1');
      await tester.pumpWidget(_host(h.controller));
      await tester.pump();
      final si = _textByKey(tester, 'ai-sub-si');
      final en = _textByKey(tester, 'ai-sub-dual-en');
      expect(si.data, fakeSinhalaFor('1'));
      expect(en.data, 'Dual line for both languages here');
      expect(en.style!.fontSize, lessThan(si.style!.fontSize!));
      h.controller.dispose();
    });

    testWidgets('Sinhala ZWJ conjuncts reach the screen intact',
        (tester) async {
      const conjuncts = 'ශ්‍රී ලංකාවේ ක්‍රිකට් ක්‍රීඩකයා ක්‍යාම්පස් එකට ගියා';
      final h = _Harness();
      await h.start(<NormalizedCue>[
        _cue(0, 3000, 'The Sri Lankan cricket player went to campus'),
      ]);
      h.provider.calls.first.item('1', conjuncts);
      await tester.pumpWidget(_host(h.controller));
      await tester.pump();
      final shown = _textByKey(tester, 'ai-sub-si').data!;
      expect(shown, conjuncts);
      expect(shown, contains('ශ්‍රී'));
      expect(shown, contains('ක්‍ර'));
      expect(shown, contains('ක්‍ය'));
      final layerText = _textByKey(tester, 'ai-sub-si');
      expect(layerText.style!.fontFamily, 'OrvixSubtitle');
      h.controller.dispose();
    });

    testWidgets('italic cues render italic', (tester) async {
      final h = _Harness();
      await h.start(<NormalizedCue>[
        _cue(0, 2000, 'A voice speaks from far away now',
            flags: const CueFlags(italicAll: true)),
      ]);
      await tester.pumpWidget(_host(h.controller));
      expect(
          _textByKey(tester, 'ai-sub-en').style!.fontStyle, FontStyle.italic);
      h.controller.dispose();
    });

    testWidgets('never takes pointer input or DPAD focus', (tester) async {
      final h = _Harness();
      await h.start(<NormalizedCue>[_cue(0, 2000, 'Focus test line here now')]);
      await tester.pumpWidget(_host(h.controller));
      final layer = find.byType(SinhalaSubtitleLayer);
      final ignore = tester.widget<IgnorePointer>(
        find.descendant(of: layer, matching: find.byType(IgnorePointer)).first,
      );
      expect(ignore.ignoring, isTrue);
      final exclude = tester.widget<ExcludeFocus>(
        find.descendant(of: layer, matching: find.byType(ExcludeFocus)).first,
      );
      expect(exclude.excluding, isTrue);
      expect(
        find.descendant(of: layer, matching: find.byType(RepaintBoundary)),
        findsWidgets,
      );
      // The only Focus is ExcludeFocus's own, which blocks its subtree.
      final focusWidgets = tester
          .widgetList<Focus>(
              find.descendant(of: layer, matching: find.byType(Focus)))
          .toList();
      expect(focusWidgets, hasLength(1));
      expect(focusWidgets.single.descendantsAreFocusable, isFalse);
      expect(focusWidgets.single.canRequestFocus, isFalse);
      h.controller.dispose();
    });

    /// The film plays for [seconds]; [check] looks at every one of them.
    Future<void> play(WidgetTester tester, _Harness h, int seconds,
        [void Function()? check]) async {
      for (var i = 0; i < seconds; i++) {
        h.time.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        check?.call();
      }
    }

    final chip = find.byKey(const ValueKey<String>('ai-sub-hud'));

    testWidgets('HUD chip: preparing until the first line, and never "ready"',
        (tester) async {
      final h = _Harness();
      h.controller.attachClock(h.clock);
      await h.controller.startSession(mediaIdentity: 'movie:tt0000002');
      await tester.pumpWidget(_host(h.controller));
      await tester.pump();
      expect(find.text('සිංහල • preparing'), findsOneWidget);

      await h.controller.setTranscript(
        SubtitleTimeline(dialogueCues(400)),
        source: _embedded,
      );
      h.clock.play();
      h.provider.calls.first.item('1');
      await tester.pump();
      expect(chip, findsNothing);
      // Lines keep coming, sometimes just in time, for ten minutes.
      for (var i = 0; i < 40; i++) {
        await play(tester, h, 15, () => expect(chip, findsNothing));
        for (final call in h.provider.open) {
          call.replyAll();
        }
      }
      h.controller.dispose();
    });

    testWidgets('HUD chip: why Sinhala stopped, once, when it runs out',
        (tester) async {
      final h = _Harness();
      await h.start(dialogueCues(200));
      h.clock.play();
      await tester.pumpWidget(_host(h.controller));
      // Eight lines, up to 0:24.
      h.provider.calls.first.replyAll();
      h.provider.calls[1].fail(ErrorClass.dailyQuota);
      await play(tester, h, 20, () {
        expect(chip, findsNothing, reason: 'the next lines are translated');
      });
      await play(tester, h, 6);
      expect(find.text('සිංහල paused • daily limit reached'), findsOneWidget);
      await play(tester, h, 8);
      expect(chip, findsNothing);
      // Back to where it is in Sinhala, and on again.
      h.clock.seek(Duration.zero);
      await play(tester, h, 60, () => expect(chip, findsNothing));
      h.controller.dispose();
    });

    testWidgets('degraded HUD copy is actionable and never leaks a key',
        (tester) async {
      final h = _Harness(
        resolver: (_) async => throw const TranslationFailure(
          ClassifiedError(ErrorClass.auth, message: 'bad key $_fakeKey'),
        ),
      );
      await h.start(<NormalizedCue>[_cue(0, 2000, 'Any line at all here')]);
      await tester.pumpWidget(_host(h.controller));
      await tester.pump();
      expect(h.controller.snapshot.phase, AiSubtitleSessionPhase.degraded);
      expect(find.text('සිංහල paused • check your AI key in Settings'),
          findsOneWidget);
      for (final text in _texts(tester)) {
        expect(text, isNot(contains(_fakeKey)));
        expect(text, isNot(contains('AIza')));
      }
      h.controller.dispose();
    });

    test('HUD copy for every state is fixed text without secrets or URLs', () {
      final snapshots = <AiSubtitleSessionSnapshot>[
        for (final phase in AiSubtitleSessionPhase.values)
          AiSubtitleSessionSnapshot(phase: phase, translatedCueCount: 3),
        for (final reason in ErrorClass.values)
          AiSubtitleSessionSnapshot(
            phase: AiSubtitleSessionPhase.degraded,
            degradedReason: reason,
          ),
      ];
      for (final snapshot in snapshots) {
        final text = aiSubtitleHudText(snapshot);
        if (text == null) continue;
        expect(text, startsWith('සිංහල'));
        expect(text, isNot(contains('http')));
        expect(text, isNot(contains('key=')));
        expect(text.length, lessThan(60));
      }
      expect(
        aiSubtitleHudText(const AiSubtitleSessionSnapshot(
          phase: AiSubtitleSessionPhase.catchingUp,
          translatedCueCount: 5,
          readyAhead: Duration(seconds: 15),
        )),
        'සිංහල • 50% ready ahead',
      );
      expect(aiSubtitleHudText(const AiSubtitleSessionSnapshot()), isNull);
    });
  });

  group('AiSubtitleController lifecycle', () {
    test('start, transcript, seek, stop', () async {
      final h = _Harness();
      expect(h.controller.snapshot.phase, AiSubtitleSessionPhase.idle);
      h.controller.attachClock(h.clock);
      await h.controller.startSession(mediaIdentity: 'movie:tt0000003');
      expect(h.controller.snapshot.phase, AiSubtitleSessionPhase.acquiring);
      expect(h.controller.sessionGen, 1);

      await h.controller.setTranscript(
        SubtitleTimeline(dialogueCues(400)),
        source: _embedded,
      );
      await pumpEventQueue();
      expect(h.provider.calls, isNotEmpty);
      final firstCall = h.provider.calls.first;
      expect(h.controller.snapshot.phase, AiSubtitleSessionPhase.catchingUp);
      expect(h.controller.snapshot.timingTrust, TimingTrust.exact);

      h.clock.seek(const Duration(minutes: 15));
      h.time.advance(const Duration(milliseconds: 300));
      await pumpEventQueue();
      expect(h.controller.snapshot.timelineGen, 1);
      expect(firstCall.cancelled, isTrue);

      final open = h.provider.open;
      await h.controller.stop();
      expect(open.every((call) => call.cancelled), isTrue);
      expect(h.controller.snapshot.phase, AiSubtitleSessionPhase.stopped);
      expect(h.controller.displayAt(const Duration(minutes: 15)), isEmpty);
      // A transcript after stop is ignored.
      final calls = h.provider.calls.length;
      await h.controller.setTranscript(
        SubtitleTimeline(dialogueCues(10)),
        source: _embedded,
      );
      await pumpEventQueue();
      expect(h.provider.calls.length, calls);
      h.controller.dispose();
    });

    test('a new session cancels the previous one and drops its results',
        () async {
      final h = _Harness();
      await h.start(dialogueCues(30));
      await pumpEventQueue();
      final old = h.provider.calls.first;
      await h.controller.startSession(mediaIdentity: 'series:tt9:1:2');
      expect(old.cancelled, isTrue);
      expect(h.controller.sessionGen, 2);
      expect(h.controller.snapshot.phase, AiSubtitleSessionPhase.acquiring);
      expect(h.controller.displayAt(Duration.zero), isEmpty);
      h.controller.dispose();
    });

    test('a transcript given before the clock starts once it is attached',
        () async {
      final h = _Harness();
      await h.controller.startSession(mediaIdentity: 'movie:tt0000004');
      await h.controller.setTranscript(
        SubtitleTimeline(dialogueCues(10)),
        source: _embedded,
      );
      await pumpEventQueue();
      expect(h.provider.calls, isEmpty);
      h.controller.attachClock(h.clock);
      await pumpEventQueue();
      expect(h.provider.calls, hasLength(greaterThan(0)));
      h.controller.dispose();
    });

    test('dispose is final, idempotent and leaves nothing running', () async {
      final h = _Harness();
      await h.start(dialogueCues(60));
      await pumpEventQueue();
      final open = h.provider.open;
      expect(open, isNotEmpty);
      h.controller.dispose();
      h.controller.dispose();
      await pumpEventQueue();
      expect(open.every((call) => call.cancelled), isTrue);
      expect(h.controller.isDisposed, isTrue);
      expect(h.time.pendingTimers, 0);
      // Everything after dispose is a safe no-op.
      await h.controller.startSession(mediaIdentity: 'x');
      await h.controller.setTranscript(
        SubtitleTimeline(dialogueCues(3)),
        source: _embedded,
      );
      h.controller.setUserOffset(const Duration(seconds: 1));
      await h.controller.stop();
      expect(h.controller.displayAt(Duration.zero), isEmpty);
      expect(await h.controller.startGate(), isNotNull);
    });

    test('stop before any transcript is a clean no-op', () async {
      final h = _Harness();
      await h.controller.stop();
      expect(h.controller.snapshot.phase, AiSubtitleSessionPhase.stopped);
      h.controller.dispose();
    });

    test('a missing key degrades the session to auth', () async {
      final h = _Harness(
        resolver: (_) async => throw const TranslationFailure(
          ClassifiedError(ErrorClass.auth, message: 'no key saved'),
        ),
      );
      await h.start(dialogueCues(5));
      final snapshot = h.controller.snapshot;
      expect(snapshot.phase, AiSubtitleSessionPhase.degraded);
      expect(snapshot.degradedReason, ErrorClass.auth);
      expect(h.provider.calls, isEmpty);
      h.controller.dispose();
    });
  });
}
