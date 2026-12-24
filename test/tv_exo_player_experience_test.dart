import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/screens/android_exo_player_screen.dart';
import 'package:orvix/services/exo_playback_diagnostics.dart';
import 'package:orvix/services/exo_player_preferences_service.dart';
import 'package:orvix/services/online_subtitle_service.dart';
import 'package:orvix/services/orvix_exo_player.dart';
import 'package:orvix/services/platform_profile.dart';
import 'package:orvix/services/skip_segment_service.dart';
import 'package:orvix/widgets/exo_direct_surface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_exo_backend.dart';
import 'support/tv_visual.dart';

// A film night on Android TV with ExoPlayer: a dropped connection comes back
// by itself, the controls get out of the way, one OK press skips the intro or
// opens the next episode, and HDR output and unsupported sound are explained.

const _url = 'https://cdn.example.org/breaking.bad.s01e01.mkv';
const _length = 2640000;

Map<String, Object?> _video({String? hdr}) => {
      'type': 'video',
      'group': 0,
      'track': 0,
      'mimeType': 'video/hevc',
      'width': 3840,
      'height': 1600,
      'hdr': hdr,
      'selected': true,
      'supported': true,
    };

Map<String, Object?> _audio({
  String mime = 'audio/eac3-joc',
  bool supported = true,
  int group = 1,
  String language = 'en',
}) =>
    {
      'type': 'audio',
      'group': group,
      'track': 0,
      'language': language,
      'mimeType': mime,
      'channels': 6,
      'selected': supported && group == 1,
      'supported': supported,
    };

Map<String, Object?> _text(int group, String language,
        {bool selected = false}) =>
    {
      'type': 'text',
      'group': group,
      'track': 0,
      'language': language,
      'mimeType': OrvixExoTrack.parsedCuesMime,
      'codecs': 'application/x-subrip',
      'selected': selected,
      'supported': true,
    };

void main() {
  late FakeExoBackend backend;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PlatformProfile.debugAndroidTvOverride = true;
    backend = FakeExoBackend();
    OrvixExoController.defaultBackend = backend;
    AndroidExoPlayerScreen.debugSearchSubtitles = ({
      required item,
      episode,
      releaseHint,
      videoSize,
      videoHash,
      preferredLanguage = 'eng',
    }) async =>
        const <OnlineSubtitleResult>[];
    ExoDirectSurface.debugBuilder =
        (_) => const ColoredBox(color: Color(0xFF203040));
  });
  tearDown(() {
    PlatformProfile.debugAndroidTvOverride = null;
    ExoDirectSurface.debugBuilder = null;
  });

  String? focusedLabel() {
    String? label;
    FocusManager.instance.primaryFocus?.context
        ?.visitAncestorElements((element) {
      final widget = element.widget;
      if (widget is Semantics && widget.properties.label != null) {
        label = widget.properties.label;
        return false;
      }
      return true;
    });
    return label;
  }

  Finder labelled(String label) => find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == label,
      );

  Future<void> settle(WidgetTester tester, [int rounds = 5]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester, 2);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester, 2);
  }

  /// Opens the player with the film running at [positionMs].
  Future<ExoUnderTest> film(
    WidgetTester tester, {
    int positionMs = 60000,
    List<Map<String, Object?>>? tracks,
    String? next,
  }) async {
    await loadTvFonts();
    final exo = await openExo(tester, _url,
        item: exoTestMovie,
        nextEpisodeLabel: next,
        size: tvCanvases['1080p']!);
    final id = backend.lastId;
    backend.video(id, 3840, 1600);
    backend.tracks(id, tracks ?? [_video(), _audio(), _text(2, 'en')]);
    backend.state(id, positionMs: positionMs, durationMs: _length);
    await settle(tester);
    return exo;
  }

  group('a stream that drops mid-film', () {
    testWidgets('reopens at the same position with the same settings',
        (tester) async {
      await film(tester, tracks: [
        _video(),
        _audio(),
        _audio(group: 4, language: 'es'),
        _text(2, 'en', selected: true),
      ]);
      // The user picked Spanish audio and 1.25x.
      while (focusedLabel() != 'Audio') {
        await press(tester, LogicalKeyboardKey.arrowRight);
      }
      await press(tester, LogicalKeyboardKey.select);
      await tester.tap(find.textContaining('Spanish'));
      await tester.pump(const Duration(milliseconds: 300));
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedLabel(), 'Playback speed');
      await press(tester, LogicalKeyboardKey.select);
      await tester.tap(find.text('1.25x').last);
      await tester.pump(const Duration(milliseconds: 300));

      final id = backend.lastId;
      backend.state(id, positionMs: 900000, durationMs: _length, speed: 1.25);
      await tester.pump();
      backend.error(id, 'ERROR_CODE_IO_NETWORK_CONNECTION_FAILED',
          causes: ['SocketTimeoutException']);
      await settle(tester);
      expect(find.text('Reconnecting…'), findsOneWidget);
      expect(find.text('Could not play this stream'), findsNothing);
      expect(backend.disposed, [id], reason: 'the dead player is released');
      await captureTv(tester, 'exp-reconnecting');

      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(backend.created, hasLength(2));
      expect(backend.created.last['startMs'], 900000);
      final second = backend.lastId;
      expect(backend.calls('setSpeed').last, {'speed': 1.25});
      backend.tracks(second, [
        _video(),
        _audio(),
        _audio(group: 4, language: 'es'),
        _text(2, 'en', selected: true),
      ]);
      backend.state(second, positionMs: 900000, durationMs: _length);
      await settle(tester);
      expect(backend.calls('selectTrack').last,
          {'type': 'audio', 'group': 4, 'track': 0});
      expect(find.text('Reconnecting…'), findsNothing);
    });

    testWidgets('a paused film comes back paused', (tester) async {
      await film(tester);
      await press(tester, LogicalKeyboardKey.mediaPause);
      backend.error(backend.lastId, 'ERROR_CODE_IO_NETWORK_CONNECTION_FAILED');
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      final before = backend.calls('pause').length;
      await settle(tester);
      expect(backend.created, hasLength(2));
      expect(backend.commands.last.method, 'pause');
      expect(backend.calls('pause').length, greaterThanOrEqualTo(before));
    });

    testWidgets('an expired link goes straight to the error screen',
        (tester) async {
      await film(tester);
      backend.error(backend.lastId, 'ERROR_CODE_IO_BAD_HTTP_STATUS',
          httpStatus: 403);
      await tester.pump(const Duration(milliseconds: 600));
      expect(backend.created, hasLength(1));
      expect(find.textContaining('HTTP 403'), findsOneWidget);
      expect(focusedLabel(), 'Retry in ExoPlayer');
    });

    testWidgets('a source that stays down ends in the error screen',
        (tester) async {
      await film(tester);
      for (var i = 0; i < 5; i++) {
        backend.error(
            backend.lastId, 'ERROR_CODE_IO_NETWORK_CONNECTION_FAILED');
        await settle(tester);
        await tester.pump(const Duration(seconds: 9));
        await settle(tester);
      }
      expect(backend.created, hasLength(5), reason: 'four reconnects');
      expect(find.text('Connection problem'), findsOneWidget);
    });
  });

  test('recovery: how often and how long', () {
    ExoErrorDiagnosis of(String code, {int? http}) =>
        ExoErrorClassifier.classify(OrvixExoError(code: code, httpStatus: http));
    final recovery = ExoStreamRecovery();
    final network = of('ERROR_CODE_IO_NETWORK_CONNECTION_FAILED');
    expect(
      [for (var i = 0; i < 5; i++) recovery.next(network)?.inSeconds],
      [1, 2, 4, 8, null],
    );
    recovery.reset();
    expect(recovery.next(of('ERROR_CODE_DECODING_FAILED')), isNotNull);
    expect(recovery.next(of('ERROR_CODE_DECODING_FAILED')), isNull,
        reason: 'a decoder that fails twice will not work a third time');
    recovery.reset();
    expect(recovery.next(of('ERROR_CODE_DRM_UNSPECIFIED')), isNull);
    expect(recovery.next(of('ERROR_CODE_IO_BAD_HTTP_STATUS', http: 403),
        httpStatus: 403), isNull);
    expect(recovery.next(of('ERROR_CODE_IO_BAD_HTTP_STATUS', http: 503),
        httpStatus: 503), isNotNull);
  });

  group('controls', () {
    testWidgets('hide by themselves while a button has focus', (tester) async {
      await film(tester);
      expect(focusedLabel(), 'Pause');
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      expect(labelled('Subtitles'), findsNothing);
      // The remote works on the film at once.
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedLabel(), 'Pause');
      // Moving around keeps them up.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 3));
        await press(
            tester,
            i.isEven
                ? LogicalKeyboardKey.arrowRight
                : LogicalKeyboardKey.arrowLeft);
        expect(labelled('Subtitles'), findsOneWidget);
      }
    });

    testWidgets('show the time, when it ends and what the stream is',
        (tester) async {
      await film(tester,
          tracks: [_video(hdr: 'HDR10'), _audio(), _text(2, 'en')],
          next: "S01E02 Cat's in the Bag...");
      expect(find.textContaining('Ends at'), findsOneWidget);
      for (final badge in ['4K', 'HDR10', 'HEVC', 'Atmos']) {
        expect(find.text(badge), findsOneWidget, reason: badge);
      }
      expect(tester.takeException(), isNull);
      await captureTv(tester, 'exp-controls');
      // Scrubbing shows the target above the knob.
      await press(tester, LogicalKeyboardKey.arrowUp);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      for (var i = 0; i < 30; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      }
      await tester.pump();
      expect(find.byKey(const ValueKey('exo-scrub-bubble')), findsOneWidget);
      await captureTv(tester, 'exp-scrub');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('exo-scrub-bubble')), findsNothing);
    });

    testWidgets('remotes with a CC key open subtitles directly',
        (tester) async {
      await film(tester);
      await back(tester);
      await press(tester, LogicalKeyboardKey.closedCaptionToggle);
      expect(find.text('IN THIS VIDEO'), findsOneWidget);
    });

    testWidgets('a file with many subtitles keeps the useful ones on top',
        (tester) async {
      const codes = ['ar', 'bg', 'cs', 'da', 'de', 'el', 'es', 'fi', 'fr'];
      await film(tester, tracks: [
        _video(),
        _audio(),
        for (var i = 0; i < codes.length; i++) _text(10 + i, codes[i]),
        _text(30, 'si'),
        _text(31, 'en', selected: true),
      ]);
      await press(tester, LogicalKeyboardKey.closedCaptionToggle);
      expect(find.text('English'), findsOneWidget);
      expect(find.text('Sinhala'), findsOneWidget);
      expect(tester.getTopLeft(find.text('English')).dy,
          lessThan(tester.getTopLeft(find.text('Sinhala')).dy));
      await captureTv(tester, 'exp-subtitles');
      final more = find.text('Show 5 more');
      await tester.scrollUntilVisible(more, 80,
          scrollable: find.byType(Scrollable).last);
      await tester.ensureVisible(more);
      await tester.pump();
      await tester.tap(more);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.scrollUntilVisible(find.text('Timing'), 120,
          scrollable: find.byType(Scrollable).last);
      expect(more, findsNothing);
    });

    testWidgets('subtitles move clear of the open menu', (tester) async {
      await film(tester);
      backend.cues(backend.lastId, ['Say my name.']);
      await tester.pump();
      final before = tester.getCenter(find.text('Say my name.').first).dx;
      await press(tester, LogicalKeyboardKey.closedCaptionToggle);
      final line = tester.getRect(find.text('Say my name.').first);
      expect(line.center.dx, lessThan(before));
      expect(line.right,
          lessThan(tester.getTopLeft(find.text('IN THIS VIDEO')).dx));
    });
  });

  group('skip intro', () {
    setUp(() {
      final original = AndroidExoPlayerScreen.debugSkipSegments;
      AndroidExoPlayerScreen.debugSkipSegments = ({
        required imdbId,
        season,
        episode,
      }) async =>
          const [
            SkipSegment(
              type: SkipSegmentType.intro,
              start: Duration(seconds: 120),
              end: Duration(seconds: 180),
            ),
          ];
      addTearDown(() => AndroidExoPlayerScreen.debugSkipSegments = original);
    });

    testWidgets('takes one OK and does not come back', (tester) async {
      await film(tester);
      await back(tester);
      expect(labelled('Skip Intro'), findsNothing);
      backend.state(backend.lastId, positionMs: 121000, durationMs: _length);
      await settle(tester);
      expect(focusedLabel(), 'Skip Intro');
      expect(labelled('Subtitles'), findsNothing);
      await captureTv(tester, 'exp-skip-intro');
      await press(tester, LogicalKeyboardKey.select);
      expect(backend.calls('seekTo').last, {'positionMs': 180000});
      // The seek landed on the keyframe before the end of the intro.
      backend.state(backend.lastId, positionMs: 178500, durationMs: _length);
      await settle(tester);
      expect(labelled('Skip Intro'), findsNothing);
      // The remote is back on the film.
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedLabel(), 'Pause');
    });

    testWidgets('Back dismisses it; other keys reach the film',
        (tester) async {
      await film(tester);
      await back(tester);
      backend.state(backend.lastId, positionMs: 121000, durationMs: _length);
      await settle(tester);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedLabel(), 'Pause');
      await back(tester);
      expect(focusedLabel(), 'Skip Intro');
      await back(tester);
      expect(labelled('Skip Intro'), findsNothing);
      expect(find.byType(AndroidExoPlayerScreen), findsOneWidget);
    });
  });

  group('next episode', () {
    testWidgets('is offered near the end and opens with one OK',
        (tester) async {
      final exo =
          await film(tester, next: "S01E02 Cat's in the Bag...");
      await back(tester);
      expect(labelled('Next episode'), findsNothing);
      backend.state(backend.lastId,
          positionMs: _length - 30000, durationMs: _length);
      await settle(tester);
      expect(focusedLabel(), 'Next episode');
      expect(labelled('Subtitles'), findsNothing,
          reason: 'the prompt does not bring the controls back');
      await captureTv(tester, 'exp-next-episode');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      final closed = await exo.close(tester, pop: false);
      expect(closed?.playNext, isTrue);
    });

    testWidgets('Back dismisses the offer without leaving the film',
        (tester) async {
      await film(tester, next: 'S01E02');
      await back(tester);
      backend.state(backend.lastId,
          positionMs: _length - 30000, durationMs: _length);
      await settle(tester);
      await back(tester);
      expect(labelled('Next episode'), findsNothing);
      expect(find.byType(AndroidExoPlayerScreen), findsOneWidget);
      // Left and right still seek.
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(backend.calls('seekTo').last,
          {'positionMs': _length - 30000 - 10000});
    });

    testWidgets('starts by itself after the end', (tester) async {
      final exo = await film(tester, next: 'S01E02');
      backend.state(backend.lastId,
          state: 4, playing: false, positionMs: _length, durationMs: _length);
      await settle(tester);
      expect(focusedLabel(), 'Next episode in 8');
      await captureTv(tester, 'exp-next-countdown');
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      final closed = await exo.close(tester, pop: false);
      expect(closed?.playNext, isTrue);
    });

    testWidgets('Back stops the countdown; Play starts the film again',
        (tester) async {
      await film(tester, next: 'S01E02');
      backend.state(backend.lastId,
          state: 4, playing: false, positionMs: _length, durationMs: _length);
      await settle(tester);
      await back(tester);
      await tester.pump(const Duration(seconds: 12));
      await settle(tester);
      expect(find.byType(AndroidExoPlayerScreen), findsOneWidget);
      expect(focusedLabel(), 'Play again');
      await press(tester, LogicalKeyboardKey.select);
      expect(backend.calls('seekTo').last, {'positionMs': 0});
      expect(backend.calls('play'), isNotEmpty);
    });
  });

  group('HDR and sound', () {
    testWidgets('Direct output draws the native surface at the same position',
        (tester) async {
      await film(tester, tracks: [_video(hdr: 'Dolby Vision'), _audio()]);
      expect(backend.created.single['directOutput'], isFalse);
      expect(find.byType(ExoDirectSurface), findsNothing);
      expect(find.textContaining('Dolby Vision film'), findsOneWidget,
          reason: 'the first HDR film says where HDR output is');
      await press(tester, LogicalKeyboardKey.contextMenu);
      await captureTv(tester, 'exp-settings');
      await tester.scrollUntilVisible(find.text('Standard'), 120,
          scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('Standard'));
      await tester.pump(const Duration(milliseconds: 300));
      await settle(tester);
      expect(backend.created, hasLength(2));
      expect(backend.created.last['directOutput'], isTrue);
      expect(backend.created.last['startMs'], 60000);
      final surface = find.byType(ExoDirectSurface);
      expect(surface, findsOneWidget);
      expect(tester.widget<ExoDirectSurface>(surface).playerId, backend.lastId);
      backend.video(backend.lastId, 3840, 1600);
      backend.state(backend.lastId, positionMs: 60000, durationMs: _length);
      await settle(tester);
      expect(tester.getSize(surface).aspectRatio, closeTo(2.4, .01),
          reason: 'the surface has the shape of the picture');
      expect(await ExoPlayerPreferencesService.directOutput(), isTrue);
    });

    testWidgets('phones never use Direct output', (tester) async {
      SharedPreferences.setMockInitialValues(
          {ExoPlayerPreferencesService.directOutputKey: true});
      PlatformProfile.debugAndroidTvOverride = false;
      await film(tester);
      expect(backend.created.single['directOutput'], isFalse);
    });

    testWidgets('sound the TV cannot play is explained', (tester) async {
      await film(tester, tracks: [
        _video(),
        _audio(mime: 'audio/true-hd', supported: false),
      ]);
      expect(find.textContaining('cannot play TrueHD'), findsOneWidget);
    });
  });
}
