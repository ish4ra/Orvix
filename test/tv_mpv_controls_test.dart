// MPV's controls on Android TV: the look of the ExoPlayer controls, and every
// one of them within reach of the remote.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orvix/models/media_item.dart';
import 'package:orvix/screens/player_screen.dart';
import 'package:orvix/services/platform_profile.dart';
import 'package:orvix/services/skip_segment_service.dart';
import 'package:orvix/tv/tv_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_mpv_playback.dart';
import 'support/tv_surface_audit.dart';
import 'support/tv_visual.dart';

const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;
const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _ok = LogicalKeyboardKey.select;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PlatformProfile.debugAndroidTvOverride = true;
  });
  tearDown(() {
    PlatformProfile.debugAndroidTvOverride = null;
    IntroDbService.clearCache();
  });

  Future<FakeMpvPlayback> open(
    WidgetTester tester, {
    Object? error,
    MediaItem? item,
    Future<void> Function()? onNext,
  }) async {
    await loadTvFonts();
    setTvCanvas(tester, tvCanvases['1080p']!);
    final playback = FakeMpvPlayback(openError: error);
    await tester.pumpWidget(MaterialApp(
      theme: orvixTvTheme(),
      home: PlayerScreen(
        playback: playback,
        url: 'https://films.test/film.mkv',
        title: 'The Last Lantern',
        item: item,
        nextEpisodeLabel: 'S01E02 • Low Water',
        onNext: onNext,
      ),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 30));
    });
    return playback;
  }

  const film = MediaItem(
    id: 'tt9000001',
    kind: MediaKind.movie,
    title: 'The Last Lantern',
  );

  /// The answer of the segment service for [film], in seconds; the player
  /// finds it already kept.
  Future<void> offerSkip({required int from, required int to}) =>
      IntroDbService(
        client: MockClient((_) async => http.Response(
            '{"intro": {"start_sec": $from, "end_sec": $to}}', 200)),
      ).segments(imdbId: film.id);

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  /// Something appeared by itself: lets it take the focus and light up.
  Future<void> appear(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder button(String label) => find.byWidgetPredicate((widget) =>
      widget is Semantics &&
      widget.properties.button == true &&
      widget.properties.label == label);

  bool focused(WidgetTester tester, String label) {
    final node = FocusManager.instance.primaryFocus?.context;
    if (node == null || button(label).evaluate().isEmpty) return false;
    final target = tester.element(button(label));
    var inside = false;
    node.visitAncestorElements((element) {
      inside = element == target;
      return !inside;
    });
    return inside;
  }

  double controlsOpacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find
          .ancestor(
              of: button('Audio & Subtitles'),
              matching: find.byType(AnimatedOpacity))
          .first)
      .opacity;

  testWidgets('Down enters the controls, and the remote reaches them all',
      (tester) async {
    await open(tester);
    await press(tester, _down);
    expect(focused(tester, 'Pause'), isTrue);
    expectTvFocusIsLime(tester, 'MPV: Pause');
    expectTvLook(tester, 'MPV controls');

    await press(tester, _left);
    expect(focused(tester, 'Back 10 seconds'), isTrue);
    for (final label in [
      'Pause',
      'Forward 10 seconds',
      'Audio & Subtitles',
      'Playback speed',
      'Video size Fit',
    ]) {
      await press(tester, _right);
      expect(focused(tester, label), isTrue, reason: label);
      expectTvFocusIsLime(tester, 'MPV: $label');
    }
    for (var i = 0; i < 6 && !focused(tester, 'Back'); i++) {
      await press(tester, i.isEven ? _up : _left);
    }
    expect(focused(tester, 'Back'), isTrue);
    await press(tester, _down);
    expect(focused(tester, 'Back'), isFalse, reason: 'and back down again');
  });

  testWidgets('sizes, margins and the played part', (tester) async {
    await open(tester);
    await press(tester, _down);
    // Play grows under focus; the layout keeps its own size.
    expect(tester.getSize(button('Pause')), const Size.square(48));
    expect(tester.getSize(button('Back 10 seconds')), const Size.square(40));
    expect(tester.getSize(button('Back')), const Size.square(36));
    expect(tester.getSize(button('Audio & Subtitles')).height, 36);
    // Inside the overscan-safe area.
    expect(tester.getTopLeft(button('Back')), const Offset(48, 28));
    expect(tester.getBottomLeft(button('Pause')).dy, 540 - 28);

    expect(find.text('47:19'), findsOneWidget);
    expect(find.text('-1:20:55'), findsOneWidget);
    final played = find.byWidgetPredicate(
        (widget) => widget is ColoredBox && widget.color == TvColors.primary);
    final track = tester.getSize(
        find.ancestor(of: played, matching: find.byType(ClipRRect)).first);
    expect(tester.getSize(played).height, 4);
    expect(tester.getSize(played).width / track.width,
        moreOrLessEquals(2839 / 7694, epsilon: .01));
  });

  testWidgets('OK works on the button in focus', (tester) async {
    final playback = await open(tester);
    await press(tester, _down);
    await press(tester, _ok);
    expect(playback.player.state.playing, isFalse);
    expect(focused(tester, 'Play'), isTrue);

    await press(tester, _right);
    await press(tester, _ok);
    expect(playback.player.seeks, [
      const Duration(minutes: 47, seconds: 29),
    ]);

    await press(tester, _right);
    await press(tester, _right);
    await press(tester, _ok);
    expect(find.text('Playback speed'), findsOneWidget);
    await press(tester, _down);
    await press(tester, _ok);
    expect(playback.player.state.rate, 1.25);
    expect(find.text('1.25x'), findsOneWidget);
    expect(focused(tester, 'Playback speed'), isTrue);

    await press(tester, _right);
    await press(tester, _ok);
    expect(find.text('Fill'), findsOneWidget);
  });

  testWidgets('the track list is a TV panel with a clear focus',
      (tester) async {
    await open(tester);
    await press(tester, _down);
    await press(tester, _right);
    await press(tester, _right);
    await press(tester, _ok);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Surround 5.1 • ENG'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await press(tester, _down);
      expectTvFocusIsLime(tester, 'track list, row $i');
      expectTvLook(tester, 'track list, row $i');
    }
  });

  testWidgets('left alone, they hide and the remote is on the film again',
      (tester) async {
    final playback = await open(tester);
    await press(tester, _down);
    await tester.pump(const Duration(seconds: 3));
    await press(tester, _right);
    await tester.pump(const Duration(seconds: 3));
    expect(controlsOpacity(tester), 1, reason: 'the remote was in use');
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(controlsOpacity(tester), 0);

    // Right seeks in the film; it does not move between hidden buttons.
    await press(tester, _right);
    expect(playback.player.seeks, [
      const Duration(minutes: 47, seconds: 29),
    ]);
    await press(tester, _up);
    expect(controlsOpacity(tester), 1);
    expect(focused(tester, 'Pause'), isTrue);
  });

  testWidgets('Skip intro takes OK while the controls are hidden',
      (tester) async {
    await offerSkip(from: 2880, to: 2940);
    final playback = await open(tester, item: film);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(controlsOpacity(tester), 0);
    expect(button('Skip Intro'), findsNothing);

    playback.player.emit(position: const Duration(seconds: 2885));
    await appear(tester);
    expect(focused(tester, 'Skip Intro'), isTrue);
    expect(controlsOpacity(tester), 0, reason: 'the film stays in view');
    expectTvFocusIsLime(tester, 'MPV: Skip intro');

    await press(tester, _ok);
    expect(playback.player.seeks, [const Duration(seconds: 2940)]);
    expect(button('Skip Intro'), findsNothing);
    expect(controlsOpacity(tester), 0, reason: 'the film simply carries on');
    await press(tester, _right);
    expect(playback.player.seeks.last, const Duration(seconds: 2950),
        reason: 'the remote is on the film again');
  });

  testWidgets('Skip intro stays clear of the controls', (tester) async {
    await offerSkip(from: 2800, to: 2940);
    final playback = await open(tester, item: film);
    await press(tester, _down);
    expect(focused(tester, 'Pause'), isTrue,
        reason: 'it never takes the remote from the controls');
    expect(tester.getRect(button('Skip Intro')).bottom,
        lessThan(tester.getRect(find.text('47:19')).top));
    expect(tester.getRect(button('Skip Intro')).right, 960 - 48);
    for (var i = 0; i < 6 && !focused(tester, 'Skip Intro'); i++) {
      await press(tester, i.isEven ? _up : _right);
    }
    expect(focused(tester, 'Skip Intro'), isTrue);

    // Once the controls are gone, OK skips.
    await press(tester, _down);
    expect(focused(tester, 'Skip Intro'), isFalse);
    await tester.pump(const Duration(seconds: 5));
    await appear(tester);
    expect(controlsOpacity(tester), 0);
    expect(focused(tester, 'Skip Intro'), isTrue);

    // The intro passes by itself: the film has the remote, and nothing
    // comes up over it.
    playback.player.emit(position: const Duration(seconds: 2941));
    await appear(tester);
    expect(button('Skip Intro'), findsNothing);
    expect(controlsOpacity(tester), 0);
    await press(tester, _right);
    expect(playback.player.seeks, [const Duration(seconds: 2951)]);
  });

  testWidgets('the next episode can be started or called off', (tester) async {
    var started = 0;
    final playback = await open(tester, onNext: () async => started++);
    playback.player.emit(completed: true);
    await appear(tester);
    expect(find.text('S01E02 • Low Water'), findsOneWidget);
    expect(focused(tester, 'Play now'), isTrue);
    expectTvFocusIsLime(tester, 'MPV: Up next');
    expectTvLook(tester, 'MPV: Up next');

    await press(tester, _right);
    expect(focused(tester, 'Cancel'), isTrue);
    await press(tester, _ok);
    expect(find.text('S01E02 • Low Water'), findsNothing);
    await tester.pump(const Duration(seconds: 12));
    expect(started, 0);
  });

  testWidgets('a failed start leaves one button, already in focus',
      (tester) async {
    await open(tester, error: 'The source closed the connection.');
    expect(find.text('Could not start playback'), findsOneWidget);
    expect(button('Audio & Subtitles'), findsNothing);
    expect(focused(tester, 'Back to sources'), isTrue);
    await tester.pump(const Duration(seconds: 6));
    expect(focused(tester, 'Back to sources'), isTrue);
    expectTvFocusIsLime(tester, 'MPV: Back to sources');
    expectTvLook(tester, 'MPV failure');
  });
}
