// AI Sinhala V2 Phase 5: the V2 layer in the real ExoPlayer screen, driven
// by the fake native player (test/support/fake_exo_backend.dart). The V2
// controller is created through ExoAiSubtitleV2.debugControllerFactory with
// a scripted provider and manual time: no network, keychain or disk.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/ai_subtitle_controller.dart';
import 'package:orvix/ai_subtitles/core/coverage_set.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/core/subtitle_timeline.dart';
import 'package:orvix/ai_subtitles/render/clocks/exo_clock.dart';
import 'package:orvix/ai_subtitles/render/exo_ai_subtitle_v2.dart';
import 'package:orvix/ai_subtitles/render/sinhala_subtitle_layer.dart';
import 'package:orvix/ai_subtitles/translate/provider_registry.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:orvix/screens/android_exo_player_screen.dart';
import 'package:orvix/services/ai_sinhala_preferences_service.dart';
import 'package:orvix/services/media_state_service.dart';
import 'package:orvix/services/online_subtitle_service.dart';
import 'package:orvix/services/orvix_exo_player.dart';
import 'package:orvix/services/platform_profile.dart';
import 'package:orvix/widgets/exo_subtitle_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_exo_backend.dart';
import 'fakes/manual_time_source.dart';
import 'fakes/scripted_provider.dart';

const _url = 'https://cdn.example.org/breaking.bad.s01e01.mkv';

/// The kill switch and the legacy AI Sinhala opt-in, both on.
const _v2On = <String, Object>{
  V2EnginePreferences.engineEnabledKey: true,
  'orvix_ai_sinhala_enabled_v5': true,
};

const SourceIdentity _embedded = SourceIdentity(
  kind: 'embedded',
  locator: '2',
  timingTrust: TimingTrust.exact,
);

final _tracks = <Map<String, Object?>>[
  {
    'type': 'text',
    'group': 2,
    'track': 0,
    'language': 'en',
    'mimeType': 'application/x-subrip',
    'selected': true,
    'supported': true,
  },
  {
    'type': 'text',
    'group': 3,
    'track': 0,
    'language': 'si',
    'mimeType': 'application/x-subrip',
    'selected': false,
    'supported': true,
  },
];

NormalizedCue _cue(int startMs, int endMs, String text) => NormalizedCue(
      start: Duration(milliseconds: startMs),
      end: Duration(milliseconds: endMs),
      lines: <CueLine>[CueLine(text)],
    );

/// Records every V2 controller the screen creates.
class _V2Rig {
  final ManualTimeSource time = ManualTimeSource();
  final ScriptedProvider provider = ScriptedProvider();
  final List<AiSubtitleController> created = <AiSubtitleController>[];

  AiSubtitleController get current => created.last;

  void install() {
    ExoAiSubtitleV2.debugControllerFactory = (prefs) {
      final controller = AiSubtitleController(
        preferences: prefs,
        providerResolver: (_) async => ResolvedProvider(
          provider: provider,
          config: ProviderRegistry.gemini,
        ),
        storeRoot: () async => null,
        timerFactory: manualTimers(time),
        monotonicNow: () => time.now,
      );
      created.add(controller);
      return controller;
    };
  }
}

Future<ExoUnderTest> _openExo(
  WidgetTester tester, {
  bool allowAiSinhalaV2 = true,
  MediaStateService? mediaState,
}) async {
  tester.view.physicalSize = const Size(1280, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(MaterialApp(
    navigatorKey: navigator,
    home: const SizedBox.shrink(),
  ));
  final result = navigator.currentState!.push<AndroidExoPlayerResult>(
    MaterialPageRoute(
      builder: (_) => AndroidExoPlayerScreen(
        url: _url,
        title: 'Breaking Bad • S01E01',
        item: exoTestMovie,
        mediaState: mediaState,
        allowAiSinhalaV2: allowAiSinhalaV2,
        aiSourceUrl: 'https://debrid.example.org/file.mkv',
      ),
    ),
  );
  await _settle(tester);
  return ExoUnderTest(result);
}

/// Lets real futures (preferences, the V2 attach) finish between frames.
Future<void> _settle(WidgetTester tester, [int rounds = 6]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Finder _labelled(String label) => find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == label,
    );

Future<void> _tapLabel(WidgetTester tester, String label) async {
  await tester.tap(_labelled(label).first);
  await tester.pump(const Duration(milliseconds: 300));
}

/// Scrolls the open player menu to [finder] and taps it.
Future<void> _tapInPanel(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    120,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(finder.first);
  // A single tap resolves after the screen's double-tap timeout.
  await tester.pump(const Duration(milliseconds: 300));
  await _settle(tester, 2);
}

final Finder _layer = find.byType(SinhalaSubtitleLayer);

void main() {
  late FakeExoBackend backend;
  late _V2Rig rig;

  setUp(() {
    backend = FakeExoBackend();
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
    rig = _V2Rig()..install();
  });

  tearDown(() {
    ExoAiSubtitleV2.debugControllerFactory = null;
    PlatformProfile.debugAndroidTvOverride = null;
  });

  Future<int> playing(WidgetTester tester,
      {int positionMs = 0, bool play = true}) async {
    final id = backend.lastId;
    backend.state(id, positionMs: positionMs, playing: play);
    await tester.pump(const Duration(milliseconds: 300));
    return id;
  }

  Future<void> feed(WidgetTester tester, List<NormalizedCue> cues) async {
    await tester.runAsync(() => rig.current.setTranscript(
          SubtitleTimeline(cues),
          source: _embedded,
        ));
    await tester.pump();
    await tester.pump();
  }

  testWidgets(
      'with the V2 switch on, AI Sinhala can be started from the player even '
      'if it was off, and stays on', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      V2EnginePreferences.engineEnabledKey: true,
    });
    await AiSinhalaPreferencesService.setEnabled(false);
    await _openExo(tester, allowAiSinhalaV2: false);
    final id = await playing(tester, positionMs: 1500, play: false);
    backend.tracks(id, _tracks);
    backend.cues(id, ['Say my name.']);
    await tester.pump(const Duration(milliseconds: 300));
    expect(rig.created, isEmpty, reason: 'nothing runs until it is chosen');

    await _tapLabel(tester, 'Subtitles');
    await _tapInPanel(tester, find.text('AI Sinhala'));
    await _settle(tester);
    expect(rig.created, hasLength(1));
    expect(await AiSinhalaPreferencesService.isEnabled(), isTrue);
    expect(find.text('Say my name.'), findsOneWidget);
    await feed(tester, [_cue(1000, 4000, 'V2 English line')]);
    expect(find.text('Say my name.'), findsNothing);
  });

  group('kill switch off (the default)', () {
    testWidgets('nothing from V2 is created and native subtitles are unchanged',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'orvix_ai_sinhala_enabled_v5': true,
      });
      await _openExo(tester);
      final id = await playing(tester);
      backend.tracks(id, _tracks);
      backend.cues(id, ['Say my name.']);
      await tester.pump(const Duration(milliseconds: 300));
      expect(rig.created, isEmpty);
      expect(_layer, findsNothing);
      expect(find.text('Say my name.'), findsOneWidget);

      await _tapLabel(tester, 'Subtitles');
      expect(find.text('AI Sinhala'), findsNothing);
      final stored = await SharedPreferences.getInstance();
      expect(stored.containsKey(V2EnginePreferences.engineEnabledKey), isFalse,
          reason: 'reading the switch never writes it');
    });

    testWidgets('a screen opened without allowAiSinhalaV2 never asks',
        (tester) async {
      SharedPreferences.setMockInitialValues(_v2On);
      await _openExo(tester, allowAiSinhalaV2: false);
      final id = await playing(tester);
      backend.cues(id, ['Say my name.']);
      await tester.pump(const Duration(milliseconds: 300));
      expect(rig.created, isEmpty);
      expect(_layer, findsNothing);
      expect(find.text('Say my name.'), findsOneWidget);
    });

    testWidgets('AI Sinhala off: nothing is created even with the switch on',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        V2EnginePreferences.engineEnabledKey: true,
        'orvix_ai_sinhala_enabled_v5': false,
      });
      await _openExo(tester);
      await playing(tester);
      expect(rig.created, isEmpty);
      expect(_layer, findsNothing);
    });
  });

  group('kill switch and AI Sinhala on', () {
    setUp(() => SharedPreferences.setMockInitialValues(_v2On));

    testWidgets(
        'the V2 layer replaces the native English cues and follows the '
        'native clock through a seek', (tester) async {
      await _openExo(tester);
      expect(rig.created, hasLength(1));
      final controller = rig.current;
      expect(controller.clock, isA<ExoClock>());
      expect((controller.clock! as ExoClock).isBound, isTrue);
      expect(controller.media?.originalDebridUrl,
          'https://debrid.example.org/file.mkv');
      expect(controller.media?.imdbId, 'tt0903747');

      final id = await playing(tester, positionMs: 1500, play: false);
      backend.tracks(id, _tracks);
      backend.cues(id, ['Say my name.']);
      await feed(tester, <NormalizedCue>[
        _cue(1000, 3000, 'This is the first English line'),
        _cue(600000, 603000, 'This is the line after the seek'),
      ]);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_layer, findsOneWidget);
      expect(find.text('Say my name.'), findsNothing,
          reason: 'native English never draws over the V2 layer');
      expect(find.text('This is the first English line'), findsOneWidget);

      rig.provider.calls.first.item('1');
      await tester.pump();
      await tester.pump();
      expect(find.text(fakeSinhalaFor('1')), findsOneWidget);
      expect(find.text('This is the first English line'), findsNothing);

      // The native player jumps (a seek from the remote or Watch Party).
      backend.state(id, positionMs: 601000, playing: false);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(fakeSinhalaFor('1')), findsNothing);
      expect(find.text('This is the line after the seek'), findsOneWidget);
    });

    testWidgets('DPAD: the layer never takes focus or touches on Android TV',
        (tester) async {
      PlatformProfile.debugAndroidTvOverride = true;
      await _openExo(tester);
      final id = await playing(tester, positionMs: 1500, play: false);
      await feed(tester, <NormalizedCue>[
        _cue(1000, 3000, 'This is the first English line'),
      ]);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_layer, findsOneWidget);
      expect(
        find.descendant(of: _layer, matching: find.byType(ExcludeFocus)),
        findsWidgets,
      );
      expect(
        find.descendant(of: _layer, matching: find.byType(IgnorePointer)),
        findsWidgets,
      );
      expect(
        tester
            .widgetList<ExcludeFocus>(
                find.descendant(of: _layer, matching: find.byType(ExcludeFocus)))
            .every((widget) => widget.excluding),
        isTrue,
      );
      for (final key in <LogicalKeyboardKey>[
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowUp,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump(const Duration(milliseconds: 100));
        final focused = FocusManager.instance.primaryFocus?.context;
        expect(focused, isNotNull);
        expect(
          find.descendant(
            of: _layer,
            matching: find.byElementPredicate((e) => identical(e, focused)),
          ),
          findsNothing,
        );
      }
      backend.state(id, positionMs: 1500, playing: false);
    });

    testWidgets('the subtitle delay reaches V2 and the native player',
        (tester) async {
      await _openExo(tester);
      await playing(tester);
      await _tapLabel(tester, 'Subtitles');
      await _tapLabel(tester, 'Timing up');
      await _tapLabel(tester, 'Timing up');
      expect(rig.current.userOffset, const Duration(milliseconds: 500));
      expect(backend.calls('setSubtitleOffset').last, {'offsetMs': 500});
      await _tapLabel(tester, 'Timing down');
      expect(rig.current.userOffset, const Duration(milliseconds: 250));
    });

    testWidgets(
        'picking another track removes V2 and restores native subtitles; '
        'AI Sinhala can be picked again', (tester) async {
      await _openExo(tester);
      final id = await playing(tester, positionMs: 1500, play: false);
      backend.tracks(id, _tracks);
      backend.cues(id, ['Say my name.']);
      await tester.pump(const Duration(milliseconds: 300));
      final first = rig.current;
      expect(find.text('Say my name.'), findsOneWidget,
          reason: 'the film keeps its own subtitles until V2 has a transcript');
      await feed(tester, [_cue(1000, 4000, 'V2 English line')]);
      expect(find.text('Say my name.'), findsNothing,
          reason: 'then only AI Sinhala draws');

      await _tapLabel(tester, 'Subtitles');
      expect(find.text('AI Sinhala'), findsOneWidget);
      await _tapInPanel(tester, find.text('Sinhala'));
      expect(first.isDisposed, isTrue);
      expect(_layer, findsNothing);
      expect(backend.calls('selectTrack').last,
          {'type': 'text', 'group': 3, 'track': 0});
      expect(find.text('Say my name.'), findsOneWidget);

      await _tapLabel(tester, 'Subtitles');
      await _tapInPanel(tester, find.text('AI Sinhala'));
      await _settle(tester);
      expect(rig.created, hasLength(2));
      expect(rig.current.isDisposed, isFalse);
      expect(_layer, findsOneWidget);
      expect(find.text('Say my name.'), findsOneWidget);
      await feed(tester, [_cue(1000, 4000, 'V2 English line')]);
      expect(find.text('Say my name.'), findsNothing);

      await _tapLabel(tester, 'Subtitles');
      await _tapInPanel(tester, find.text('Off'));
      expect(rig.current.isDisposed, isTrue);
      expect(_layer, findsNothing);
      expect(backend.calls('selectTrack').last,
          {'type': 'text', 'group': -1, 'track': -1});
    });

    group('while V2 has nothing to draw, the film\'s English shows:', () {
      /// The film as it comes: English and French, neither selected.
      final unselected = <Map<String, Object?>>[
        {..._tracks.first, 'language': 'fr', 'selected': false},
        {..._tracks.first, 'group': 4, 'selected': false},
      ];
      const english = {'type': 'text', 'group': 4, 'track': 0};

      Future<void> readTo(WidgetTester tester, int second) async {
        final read = CoverageSet()
          ..add(Duration.zero, Duration(seconds: second));
        await tester.runAsync(() => rig.current.setTranscript(
              SubtitleTimeline(<NormalizedCue>[
                for (var s = 0; s < second; s += 5)
                  _cue(s * 1000, s * 1000 + 4500, 'V2 line at $s'),
              ], read: read),
              source: _embedded,
            ));
        await tester.pump();
        await tester.pump();
      }

      Future<void> playTo(WidgetTester tester, int id, int second) async {
        rig.time.advance(const Duration(milliseconds: 500));
        backend.state(id, positionMs: second * 1000, playing: false);
        // V2 looks at the position twice a second.
        rig.time.advance(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
      }

      testWidgets('at the start, on a slow connection and after a jump',
          (tester) async {
        // Sinhala is what this user looks for; the film does not have it.
        SharedPreferences.setMockInitialValues(<String, Object>{
          ..._v2On,
          'orvix_subtitle_preferred_language_v1': 'sin',
        });
        await _openExo(tester);
        final id = await playing(tester, positionMs: 1500, play: false);
        backend.tracks(id, unselected);
        await tester.pump();
        expect(backend.calls('selectTrack'), [english]);
        backend.cues(id, ['Native line']);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Native line'), findsOneWidget);

        await readTo(tester, 60);
        expect(find.text('V2 line at 0'), findsOneWidget);
        expect(find.text('Native line'), findsNothing);
        await playTo(tester, id, 57);
        expect(find.text('V2 line at 55'), findsOneWidget);

        // The connection cannot keep up with the film.
        await playTo(tester, id, 59);
        expect(find.textContaining('V2 line'), findsNothing);
        expect(find.text('Native line'), findsOneWidget);
        await readTo(tester, 90);
        expect(find.text('Native line'), findsNothing);

        await playTo(tester, id, 600);
        expect(find.text('Native line'), findsOneWidget);
        expect(backend.calls('selectTrack'), hasLength(1));
      });

      testWidgets('also after subtitles were turned off in an earlier film',
          (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          ..._v2On,
          'orvix_exo_subtitles_enabled_v1': false,
        });
        await _openExo(tester);
        expect(backend.created.single['textDisabled'], isTrue);
        final id = await playing(tester, positionMs: 1500, play: false);
        backend.tracks(id, unselected);
        await tester.pump();
        expect(backend.calls('selectTrack').last, english);
        backend.cues(id, ['Native line']);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Native line'), findsOneWidget);
      });

      testWidgets('a track that shows already is left alone', (tester) async {
        await _openExo(tester);
        final id = await playing(tester, positionMs: 1500, play: false);
        backend.tracks(id, <Map<String, Object?>>[
          {...unselected.first, 'selected': true},
          unselected.last,
        ]);
        await tester.pump();
        expect(backend.calls('selectTrack'), isEmpty);
      });
    });

    testWidgets('a resumed film: V2 starts where it goes on', (tester) async {
      final mediaState = MediaStateService();
      await tester.runAsync(() => mediaState.saveProgress(
            exoTestMovie,
            position: const Duration(minutes: 20),
            duration: const Duration(minutes: 44),
          ));
      await _openExo(tester, mediaState: mediaState);
      expect(backend.created.single['startMs'], 20 * 60000);
      expect(rig.current.clock!.position, const Duration(minutes: 20));
      await feed(tester, <NormalizedCue>[
        for (var s = 0; s < 2400; s += 5)
          _cue(s * 1000, s * 1000 + 4500, 'Line at $s'),
      ]);
      final first = rig.provider.calls.first.request.items.first;
      expect(first.english, contains('Line at 1200'));
      await playing(tester, positionMs: 20 * 60000, play: false);
      expect(find.text('Line at 1200'), findsOneWidget);
    });

    testWidgets('AI Sinhala keeps the subtitle style the user set',
        (tester) async {
      await _openExo(tester);
      await playing(tester, positionMs: 1500, play: false);
      await feed(tester, [_cue(1000, 4000, 'V2 English line')]);
      final styled = find.descendant(
        of: _layer,
        matching: find.byType(ExoSubtitleText),
      );
      expect(styled, findsOneWidget);
      final before = tester.widget<ExoSubtitleText>(styled).style.fontSize;
      await _tapLabel(tester, 'Subtitles');
      await tester.scrollUntilVisible(_labelled('Size up'), 120,
          scrollable: find.byType(Scrollable).last);
      await _tapLabel(tester, 'Size up');
      expect(tester.widget<ExoSubtitleText>(styled).style.fontSize,
          greaterThan(before));
    });

    testWidgets('an online English subtitle can be translated instead',
        (tester) async {
      AndroidExoPlayerScreen.debugSearchSubtitles = ({
        required item,
        episode,
        releaseHint,
        videoSize,
        videoHash,
        preferredLanguage = 'eng',
      }) async =>
          const <OnlineSubtitleResult>[
            OnlineSubtitleResult(
              id: 'en-1',
              url: 'https://subs.example.org/en-1.srt',
              language: 'eng',
              languageLabel: 'English',
              provider: 'OpenSubtitles',
              score: 10,
              label: 'Breaking.Bad.S01E01.WEB',
            ),
            OnlineSubtitleResult(
              id: 'fr-1',
              url: 'https://subs.example.org/fr-1.srt',
              language: 'fre',
              languageLabel: 'French',
              provider: 'OpenSubtitles',
              score: 10,
              label: 'Breaking.Bad.S01E01.FRENCH',
            ),
          ];
      final download = AndroidExoPlayerScreen.debugDownloadSubtitle;
      AndroidExoPlayerScreen.debugDownloadSubtitle = (_) async =>
          '1\n00:00:01,000 --> 00:00:04,000\nSay my name.\n';
      addTearDown(
          () => AndroidExoPlayerScreen.debugDownloadSubtitle = download);
      await _openExo(tester);
      final id = await playing(tester, positionMs: 1500, play: false);
      backend.cues(id, ['Native line']);
      await tester.pump(const Duration(milliseconds: 100));
      expect(rig.current.ownsSubtitles, isFalse);

      await _tapLabel(tester, 'Subtitles');
      await _tapInPanel(tester, find.text('AI Sinhala from another subtitle'));
      expect(find.text('Breaking.Bad.S01E01.WEB'), findsOneWidget);
      expect(find.text('Breaking.Bad.S01E01.FRENCH'), findsNothing,
          reason: 'only English subtitles can be translated');
      await _tapInPanel(tester, find.text('Breaking.Bad.S01E01.WEB'));
      await _settle(tester);
      expect(rig.created, hasLength(1), reason: 'the running engine is used');
      expect(rig.current.ownsSubtitles, isTrue);
      expect(find.text('Native line'), findsNothing);
    });

    testWidgets('closing the player disposes V2 deterministically',
        (tester) async {
      final exo = await _openExo(tester);
      await playing(tester);
      final controller = rig.current;
      final clock = controller.clock! as ExoClock;
      await exo.close(tester);
      expect(controller.isDisposed, isTrue);
      expect(clock.isDisposed, isTrue);
      expect(clock.isBound, isFalse);
      expect(backend.disposed, isNotEmpty);
    });
  });
}
