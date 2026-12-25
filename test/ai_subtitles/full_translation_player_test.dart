// "Translate full subtitle before playing" in the two real player screens:
// the film stays closed until its whole subtitle is translated, the remote
// reaches both buttons, and the film starts by itself at the end.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/acquire/sources/transcript_source.dart';
import 'package:orvix/ai_subtitles/ai_subtitle_controller.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/render/exo_ai_subtitle_v2.dart';
import 'package:orvix/ai_subtitles/render/full_translation_hold.dart';
import 'package:orvix/ai_subtitles/render/full_translation_screen.dart';
import 'package:orvix/ai_subtitles/render/mpv_ai_subtitle_v2.dart';
import 'package:orvix/ai_subtitles/translate/provider_registry.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:orvix/screens/android_exo_player_screen.dart';
import 'package:orvix/screens/player_screen.dart';
import 'package:orvix/services/desktop_fullscreen_service.dart';
import 'package:orvix/services/online_subtitle_service.dart';
import 'package:orvix/services/orvix_exo_player.dart';
import 'package:orvix/services/platform_profile.dart';
import 'package:orvix/tv/tv_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_exo_backend.dart';
import '../support/fake_mpv_playback.dart';
import '../support/tv_surface_audit.dart';
import '../support/tv_visual.dart';
import 'fakes/fake_transcript_source.dart';
import 'fakes/manual_time_source.dart';
import 'fakes/scripted_provider.dart';

const _on = <String, Object>{
  V2EnginePreferences.engineEnabledKey: true,
  V2EnginePreferences.pretranslateFullKey: true,
  'orvix_ai_sinhala_enabled_v5': true,
};

final _film = dialogueCues(100, spacing: const Duration(seconds: 6));

const _tv = Size(960, 540);

/// One of the two player screens with its fake player and a V2 engine whose
/// subtitle source and translation service the test controls.
abstract class _Player {
  final ManualTimeSource time = ManualTimeSource();
  final ScriptedProvider provider = ScriptedProvider();
  final FakeTranscriptSource embedded =
      FakeTranscriptSource('embedded', tier: SourceTier.exact);
  final List<AiSubtitleController> engines = <AiSubtitleController>[];
  final GlobalKey<NavigatorState> _navigator = GlobalKey<NavigatorState>();
  bool hasLeft = false;

  String get name;

  /// Whether the player was given the film.
  bool get isOpened;

  Widget build();

  void install();

  AiSubtitleController engine(V2EnginePreferences preferences) {
    final controller = AiSubtitleController(
      preferences: preferences,
      providerResolver: (_) async => ResolvedProvider(
        provider: provider,
        config: ProviderRegistry.gemini,
      ),
      storeRoot: () async => null,
      timerFactory: manualTimers(time),
      monotonicNow: () => time.now,
      resolverTimerFactory: (delay, callback) =>
          time.schedule(delay, callback).cancel,
      transcriptSources: (_) => <TranscriptSource>[embedded],
    );
    engines.add(controller);
    return controller;
  }

  Future<void> open(WidgetTester tester, {Size size = _tv}) async {
    install();
    await loadTvFonts();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: _navigator,
      theme: PlatformProfile.isAndroidTv ? orvixTvTheme() : null,
      home: const SizedBox.shrink(),
    ));
    unawaited(_navigator.currentState!
        .push(MaterialPageRoute<Object?>(builder: (_) => build()))
        .then((_) => hasLeft = true));
    await settle(tester);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 30));
    });
  }

  Future<void> settle(WidgetTester tester, [int rounds = 12]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  void readAll() => embedded.emit(CueChunk(
        'embedded',
        cues: _film,
        identity: const SourceIdentity(
          kind: 'embedded',
          locator: '2',
          timingTrust: TimingTrust.exact,
        ),
        coveredFrom: Duration.zero,
        coveredTo: const Duration(minutes: 11),
        isFinal: true,
        wholeTrackIsComing: true,
      ));

  /// Answers one round of requests.
  Future<void> translate(WidgetTester tester) async {
    for (final call in provider.open) {
      call.replyAll();
    }
    await settle(tester, 3);
  }

  Future<void> translateAll(WidgetTester tester) async {
    for (var i = 0; i < 20 && provider.open.isNotEmpty; i++) {
      await translate(tester);
    }
  }
}

class _Exo extends _Player {
  final FakeExoBackend backend = FakeExoBackend();

  @override
  String get name => 'ExoPlayer';

  @override
  bool get isOpened => backend.created.isNotEmpty;

  @override
  void install() {
    OrvixExoController.defaultBackend = backend;
    AndroidExoPlayerScreen.debugEngineAnswering = () async => true;
    AndroidExoPlayerScreen.debugSearchSubtitles = ({
      required item,
      episode,
      releaseHint,
      videoSize,
      videoHash,
      preferredLanguage = 'eng',
    }) async =>
        const <OnlineSubtitleResult>[];
    ExoAiSubtitleV2.debugControllerFactory = engine;
  }

  @override
  Widget build() => const AndroidExoPlayerScreen(
        url: 'https://films.test/film.mkv',
        title: 'The Last Lantern',
        item: exoTestMovie,
        allowAiSinhalaV2: true,
      );
}

class _Mpv extends _Player {
  final FakeMpvPlayback playback = FakeMpvPlayback();

  @override
  String get name => 'MPV';

  @override
  bool get isOpened => playback.opens > 0;

  @override
  void install() => MpvAiSubtitleV2.debugControllerFactory = engine;

  @override
  Widget build() => PlayerScreen(
        playback: playback,
        url: 'https://films.test/film.mkv',
        title: 'The Last Lantern',
      );
}

final _screen = find.byType(FullTranslationScreen);
const _play = ValueKey('full-translation-play');
const _cancel = ValueKey('full-translation-cancel');

String _textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey('full-translation-$key'))).data!;

bool _isFocused(WidgetTester tester, Key key) {
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus == null || find.byKey(key).evaluate().isEmpty) return false;
  final target = tester.element(find.byKey(key));
  var isInside = focus == target;
  focus.visitAncestorElements((element) {
    isInside |= element == target;
    return !isInside;
  });
  return isInside;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(_on);
    PlatformProfile.debugAndroidTvOverride = true;
    // It queues its work, and the queue of the last test never moves again.
    DesktopFullscreenService.instance = DesktopFullscreenService();
  });
  tearDown(() {
    ExoAiSubtitleV2.debugControllerFactory = null;
    MpvAiSubtitleV2.debugControllerFactory = null;
    PlatformProfile.debugAndroidTvOverride = null;
  });

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  for (final create in <_Player Function()>[_Exo.new, _Mpv.new]) {
    group(create().name, () {
      testWidgets(
          'waits for the whole subtitle, tells how far it is, and starts by '
          'itself', (tester) async {
        final player = create();
        await player.open(tester);
        expect(_screen, findsOneWidget);
        expect(_textOf(tester, 'headline'), 'Finding & reading full subtitle…');
        expect(player.isOpened, isFalse);

        player.readAll();
        await player.settle(tester);
        expect(_textOf(tester, 'headline'),
            'Translating full subtitle to Sinhala — 0 / 100 lines (0%)');
        expect(_textOf(tester, 'provider'), 'Translated by Scripted');
        final first = player.provider.open.first..replyAll();
        await player.settle(tester);
        final done = first.ids.length;
        expect(
            _textOf(tester, 'headline'),
            'Translating full subtitle to Sinhala — '
            '$done / 100 lines ($done%)');
        final bar = tester.widget<AnimatedFractionallySizedBox>(
            find.byKey(const ValueKey('full-translation-bar')));
        expect(bar.widthFactor, closeTo(done / 100, 0.001));
        expect(player.isOpened, isFalse, reason: 'still waiting');
        expectTvLook(tester, '${player.name}: full translation');
        await captureTv(tester, 'full_translation_${player.name}');

        await player.translateAll(tester);
        await player.settle(tester);
        expect(player.isOpened, isTrue);
        expect(_screen, findsNothing);
        expect(player.engines, hasLength(1));
        expect(player.engines.single.isPreparing, isFalse);
        final requests = player.provider.calls.length;
        for (var i = 0; i < 20; i++) {
          player.time.advance(const Duration(seconds: 30));
          await player.settle(tester, 1);
        }
        expect(player.provider.calls, hasLength(requests));
      });

      testWidgets('the remote reaches "Play now" and "Cancel", and no more',
          (tester) async {
        final player = create();
        await player.open(tester);
        expect(_isFocused(tester, _play), isTrue);
        expectTvFocusIsLime(tester, '${player.name}: Play now');
        await press(tester, LogicalKeyboardKey.arrowRight);
        expect(_isFocused(tester, _cancel), isTrue);
        expectTvFocusIsLime(tester, '${player.name}: Cancel');
        for (final key in [
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.arrowDown,
          LogicalKeyboardKey.arrowUp,
          LogicalKeyboardKey.mediaPlayPause,
        ]) {
          await press(tester, key);
          expect(
              _isFocused(tester, _cancel) || _isFocused(tester, _play), isTrue,
              reason: key.debugName);
        }
        await press(tester, LogicalKeyboardKey.arrowRight);
        await press(tester, LogicalKeyboardKey.arrowLeft);
        expect(_isFocused(tester, _play), isTrue);
        expect(player.isOpened, isFalse);
      });

      testWidgets('"Play now" starts with what is ready', (tester) async {
        final player = create();
        await player.open(tester);
        player.readAll();
        await player.settle(tester);
        await player.translate(tester);
        await press(tester, LogicalKeyboardKey.select);
        await player.settle(tester);
        expect(player.isOpened, isTrue);
        expect(_screen, findsNothing);
        expect(player.hasLeft, isFalse);
        await player.translateAll(tester);
        expect(player.engines.single.fullTranslation.isDone, isTrue,
            reason: 'the rest is translated while the film plays');
      });

      for (final (how, leave)
          in <(String, Future<void> Function(WidgetTester))>[
        (
          '"Cancel"',
          (tester) async {
            await press(tester, LogicalKeyboardKey.arrowRight);
            await press(tester, LogicalKeyboardKey.select);
          }
        ),
        (
          'Back',
          (tester) async {
            unawaited(tester.binding.handlePopRoute());
          }
        ),
      ]) {
        testWidgets('$how leaves without opening the film or a request running',
            (tester) async {
          final player = create();
          await player.open(tester);
          player.readAll();
          await player.settle(tester);
          final open = player.provider.open;
          expect(open, isNotEmpty);
          await leave(tester);
          await player.settle(tester, 30);
          expect(player.hasLeft, isTrue);
          expect(player.isOpened, isFalse);
          expect(open.every((call) => call.cancelled), isTrue);
          final requests = player.provider.calls.length;
          player.time.advance(const Duration(minutes: 5));
          await player.settle(tester);
          expect(player.provider.calls, hasLength(requests));
        });
      }

      testWidgets('at the daily limit it says so and lets the viewer choose',
          (tester) async {
        final player = create();
        await player.open(tester);
        player.readAll();
        await player.settle(tester);
        await player.translate(tester);
        for (final call in player.provider.open) {
          call.fail(ErrorClass.dailyQuota);
        }
        await player.settle(tester);
        expect(_textOf(tester, 'headline'), 'Daily translation limit reached');
        expect(_textOf(tester, 'detail'), contains('of 100 lines are ready'));
        expect(find.text("Play with what's ready"), findsOneWidget);
        expect(_isFocused(tester, _play), isTrue);
        expectTvLook(tester, '${player.name}: daily limit');
        await captureTv(tester, 'full_translation_limit_${player.name}');
        expect(player.isOpened, isFalse);
        await press(tester, LogicalKeyboardKey.select);
        await player.settle(tester);
        expect(player.isOpened, isTrue);
      });

      for (final (what, prefs) in <(String, Map<String, Object>)>[
        (
          'the option off',
          {
            V2EnginePreferences.engineEnabledKey: true,
            'orvix_ai_sinhala_enabled_v5': true,
          }
        ),
        (
          'V2 off',
          // AI Sinhala stays off as well: the earlier engine would look for
          // a transcript on the internet.
          {V2EnginePreferences.pretranslateFullKey: true}
        ),
        (
          'AI Sinhala off',
          {
            V2EnginePreferences.engineEnabledKey: true,
            V2EnginePreferences.pretranslateFullKey: true,
          }
        ),
      ]) {
        testWidgets('with $what the film opens at once', (tester) async {
          SharedPreferences.setMockInitialValues(prefs);
          final player = create();
          await player.open(tester);
          expect(player.isOpened, isTrue);
          expect(_screen, findsNothing);
          for (final engine in player.engines) {
            expect(engine.isPreparing, isFalse);
          }
        });
      }

      testWidgets('works by touch on a phone', (tester) async {
        PlatformProfile.debugAndroidTvOverride = false;
        final player = create();
        await player.open(tester, size: const Size(844, 390));
        player.readAll();
        await player.settle(tester);
        expect(tester.takeException(), isNull);
        // A tap next to the buttons is not for the player underneath.
        await tester.tapAt(const Offset(20, 200));
        await player.settle(tester);
        expect(_screen, findsOneWidget);
        await tester.tap(find.byKey(_play));
        await player.settle(tester);
        expect(player.isOpened, isTrue);
      });
    });
  }

  for (final (size, textScale) in const [
    (Size(320, 568), 1.0),
    (Size(568, 320), 1.0),
    (Size(360, 640), 1.5),
    (Size(1280, 800), 1.0),
  ]) {
    testWidgets('the screen fits $size with text at $textScale',
        (tester) async {
      await loadTvFonts();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final player = _Mpv();
      final engine = player.engine(V2EnginePreferences());
      addTearDown(engine.dispose);
      final hold = FullTranslationHold(engine);
      addTearDown(hold.dispose);
      FullTranslationRelease? release;
      unawaited(hold.released.then((how) => release = how));
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
              size: size, textScaler: TextScaler.linear(textScale)),
          child: FullTranslationScreen(
            hold: hold,
            title: 'A film with quite a long title that goes on and on (2025)',
          ),
        ),
      ));
      // Long enough for the hint that it takes longer than usual.
      await tester.pump(const Duration(seconds: 50));
      expect(
          find.byKey(const ValueKey('full-translation-slow')), findsOneWidget);
      expect(tester.takeException(), isNull);
      for (final key in [_play, _cancel]) {
        await tester.ensureVisible(find.byKey(key));
        await tester.pump();
        final button = tester.getRect(find.byKey(key));
        expect((Offset.zero & size).contains(button.topLeft), isTrue);
        expect((Offset.zero & size).contains(button.bottomRight), isTrue);
      }
      await tester.tap(find.byKey(_play));
      // The player underneath knows double taps, so one tap takes a moment.
      await tester.pump(const Duration(milliseconds: 400));
      expect(release, FullTranslationRelease.early);
    });
  }

  testWidgets('the screen stays on while the film waits', (tester) async {
    const channel = MethodChannel('orvix/exo_player');
    final asked = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'holdScreenOn') {
        asked.add((call.arguments as Map<Object?, Object?>)['on']);
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final player = _Mpv();
    await player.open(tester);
    final whileWaiting = List<Object?>.of(asked);
    await press(tester, LogicalKeyboardKey.select);
    await player.settle(tester);
    debugDefaultTargetPlatformOverride = null;
    expect(whileWaiting, [true]);
    expect(asked, [true, false]);
  });
}
