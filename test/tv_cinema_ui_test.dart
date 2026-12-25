// The Android TV look, checked on what is really painted: a true black
// canvas, neutral surfaces, one full-strength lime for focus, low corners and
// no outlined pills. Every screen is walked with the remote.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/app.dart';
import 'package:orvix/models/media_item.dart';
import 'package:orvix/screens/android_exo_player_screen.dart';
import 'package:orvix/screens/details_screen.dart';
import 'package:orvix/screens/tv_source_browser_screen.dart';
import 'package:orvix/services/cloud_preferences_service.dart';
import 'package:orvix/services/media_state_service.dart';
import 'package:orvix/services/online_subtitle_service.dart';
import 'package:orvix/services/orvix_exo_player.dart';
import 'package:orvix/services/pikpak_service.dart';
import 'package:orvix/services/pikpak_transfer_service.dart';
import 'package:orvix/services/platform_profile.dart';
import 'package:orvix/services/playback_service.dart';
import 'package:orvix/services/source_provider_service.dart';
import 'package:orvix/services/source_start_preferences_service.dart';
import 'package:orvix/services/torbox_service.dart';
import 'package:orvix/tv/tv_brand.dart';
import 'package:orvix/tv/tv_shell.dart';
import 'package:orvix/tv/tv_theme.dart';
import 'package:orvix/tv/tv_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_exo_backend.dart';
import 'support/orvix_shell_harness.dart';
import 'support/tv_surface_audit.dart';
import 'support/tv_visual.dart';

const _lime = Color(0xFFADFF00);
const _black = Color(0xFF000000);

const _movie = MediaItem(
  id: 'tt0000001',
  kind: MediaKind.movie,
  title: 'The Long Night of the Paper Lanterns',
  year: '2024',
  rating: 8.1,
  runtime: '128 min',
  genres: ['Drama', 'Mystery'],
  description: 'A lighthouse keeper finds a lantern that never goes out and '
      'follows its light across a sea nobody has charted.',
);

const _series = MediaItem(
  id: 'tt0000100',
  kind: MediaKind.series,
  title: 'Harbour Lights',
  year: '2020–',
  rating: 8.7,
  genres: ['Drama'],
  description: 'Five families share one harbour and one secret.',
  episodes: [
    EpisodeItem(id: 'e1', season: 1, episode: 1, title: 'Pilot'),
    EpisodeItem(id: 'e2', season: 1, episode: 2, title: 'Second'),
    EpisodeItem(id: 'e3', season: 1, episode: 3, title: 'Third'),
    EpisodeItem(id: 'e4', season: 2, episode: 1, title: 'Return'),
  ],
);

class _Playback implements PlaybackService {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Sources extends SourceProviderService {
  _Sources({this.answers = true});

  /// Whether the providers ever answer.
  final bool answers;

  @override
  Future<void> prefetch(MediaItem item, {EpisodeItem? episode}) async {}

  @override
  Stream<SourceResolutionUpdate> resolveProgressive(
    MediaItem item, {
    EpisodeItem? episode,
    bool includeLowQuality = false,
    bool forceRefresh = false,
  }) =>
      answers
          ? super.resolveProgressive(
              item,
              episode: episode,
              includeLowQuality: includeLowQuality,
              forceRefresh: forceRefresh,
            )
          : StreamController<SourceResolutionUpdate>().stream;
}

final _results = <SourceResult>[
  for (var i = 0; i < 8; i++)
    SourceResult(
      provider: 'Provider ${i % 3 + 1}',
      title: 'Movie.2024.${i == 0 ? '2160p' : '1080p'}.WEB-DL.H265-GROUP$i',
      resource: 'https://example.test/source-$i.mkv',
      isMagnet: false,
      sortMode: SourceSortMode.quality,
      quality: i == 0 ? '4K' : '1080p',
      seeders: 100 - i,
      sizeBytes: 4000000000 - i * 100000000,
    ),
];

DetailsScreen _details(MediaItem item, {bool sourcesAnswer = true}) =>
    DetailsScreen(
      item: item,
      catalog: ShellCatalog(),
      pikpak: PikPakService(),
      transfer: PikPakTransferService(),
      sources: _Sources(answers: sourcesAnswer),
      torbox: TorBoxService(),
      cloudPreferences: CloudPreferencesService(),
      playback: _Playback(),
      mediaState: MediaStateService(),
    );

Widget _shell() => debugBuildOrvixShell(
      catalog: ShellCatalog(),
      pikpak: PikPakService(),
      transfer: PikPakTransferService(),
      sources: _Sources(),
      torbox: TorBoxService(),
      cloudPreferences: CloudPreferencesService(),
      playback: _Playback(),
      mediaState: MediaStateService(),
    );

Future<void> _settle(WidgetTester tester, [int frames = 6]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await _settle(tester);
}

bool _focusInside(WidgetTester tester, Key key) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  var found = context.widget.key == key;
  context.visitAncestorElements((ancestor) {
    found = found || ancestor.widget.key == key;
    return !found;
  });
  return found;
}

/// The focused control must be completely on screen.
void _expectFocusOnScreen(WidgetTester tester, String where) {
  final box = FocusManager.instance.primaryFocus!.context!.findRenderObject()!
      as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  final screen =
      Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
  expect(rect.expandToInclude(screen), screen,
      reason: '$where: focused $rect leaves the screen');
}

/// Walks the page with [keys] and checks each stop.
Future<void> _walk(
  WidgetTester tester,
  String where,
  List<LogicalKeyboardKey> keys,
) async {
  expectTvLook(tester, where);
  expectTvFocusIsLime(tester, where);
  for (var step = 0; step < keys.length; step++) {
    await _press(tester, keys[step]);
    final at = '$where, step ${step + 1} (${keys[step].keyLabel})';
    expectTvLook(tester, at);
    expectTvFocusIsLime(tester, at);
    _expectFocusOnScreen(tester, at);
    expect(tester.takeException(), isNull, reason: at);
  }
}

const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;
const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _ok = LogicalKeyboardKey.select;

/// Down through a page, looking right and back once on each row.
const _pageWalk = [
  _right, _left, //
  _down, _right, _left,
  _down, _right, _left,
  _down, _right, _left,
  _down, _down, _down, _down,
  _up, _up,
];

void main() {
  late VoidCallback restoreAccount;

  setUp(() {
    PlatformProfile.debugAndroidTvOverride = true;
    restoreAccount = useOfflineShellServices();
  });
  tearDown(() {
    PlatformProfile.debugAndroidTvOverride = null;
    restoreAccount();
  });

  group('palette', () {
    test('the canvas is true black and the accent is the Orvix lime', () {
      expect(TvColors.background, _black);
      expect(TvColors.canvas, _black);
      expect(TvColors.primary, _lime);
      expect(TvColors.onPrimary, _black);
      expect(TvColors.surface, const Color(0xFF0A0A0A));
      expect(TvColors.card, const Color(0xFF121212));
    });

    test('no surface has a hue of its own', () {
      for (final color in [
        TvColors.background,
        TvColors.canvas,
        TvColors.surface,
        TvColors.card,
        TvColors.cardRaised,
        TvColors.cardFocused,
        TvColors.placeholder,
        TvColors.border,
        TvColors.borderStrong,
      ]) {
        expect(color.r == color.g && color.g == color.b, isTrue,
            reason: '$color');
        expect(color.a, 1, reason: '$color');
      }
    });

    test('artwork fades end in the black of the canvas', () {
      expect(TvScrims.side.colors.first, _black);
      expect(TvScrims.bottom.colors.last, _black);
      for (final scrim in [TvScrims.side, TvScrims.bottom]) {
        expect(
          scrim.colors.map((color) => color.withValues(alpha: 1)).toSet(),
          {_black},
        );
      }
    });
  });

  group('theme', () {
    final theme = orvixTvTheme();
    final scheme = theme.colorScheme;

    test('starts from black, without a tint on raised surfaces', () {
      expect(theme.scaffoldBackgroundColor, _black);
      expect(theme.canvasColor, _black);
      expect(scheme.surface, _black);
      expect(scheme.primary, _lime);
      expect(scheme.onPrimary, _black);
      expect(scheme.surfaceTint, Colors.transparent);
      for (final role in [
        scheme.surfaceDim,
        scheme.surfaceBright,
        scheme.surfaceContainerLowest,
        scheme.surfaceContainerLow,
        scheme.surfaceContainer,
        scheme.surfaceContainerHigh,
        scheme.surfaceContainerHighest,
        scheme.primaryContainer,
        scheme.secondaryContainer,
        scheme.tertiaryContainer,
        scheme.errorContainer,
        scheme.outline,
        scheme.outlineVariant,
      ]) {
        expect(role.r == role.g && role.g == role.b, isTrue, reason: '$role');
        expect(role.r, lessThanOrEqualTo(TvColors.borderStrong.r),
            reason: '$role');
      }
      expect(theme.dialogTheme.surfaceTintColor, Colors.transparent);
      expect(theme.dialogTheme.elevation, 0);
      expect(theme.bottomSheetTheme.surfaceTintColor, Colors.transparent);
      expect(theme.bottomSheetTheme.modalElevation, 0);
      expect(theme.popupMenuTheme.surfaceTintColor, Colors.transparent);
      expect(theme.cardTheme.surfaceTintColor, Colors.transparent);
    });

    test('component text keeps the app font', () {
      final family = theme.textTheme.bodyMedium!.fontFamily;
      expect(family, isNotNull);
      for (final style in [
        theme.dialogTheme.titleTextStyle,
        theme.dialogTheme.contentTextStyle,
        theme.snackBarTheme.contentTextStyle,
        theme.tooltipTheme.textStyle,
        theme.chipTheme.labelStyle,
        theme.filledButtonTheme.style!.textStyle!.resolve({}),
        theme.outlinedButtonTheme.style!.textStyle!.resolve({}),
        theme.textButtonTheme.style!.textStyle!.resolve({}),
      ]) {
        expect(style!.fontFamily, family);
      }
    });

    test('stock buttons: dark at rest, lime with black content on focus', () {
      final styles = {
        'filled': theme.filledButtonTheme.style!,
        'outlined': theme.outlinedButtonTheme.style!,
        'elevated': theme.elevatedButtonTheme.style!,
        'text': theme.textButtonTheme.style!,
      };
      for (final MapEntry(key: name, value: style) in styles.entries) {
        for (final states in [
          <WidgetState>{},
          {WidgetState.focused},
          {WidgetState.pressed},
          {WidgetState.disabled},
        ]) {
          expect(style.side!.resolve(states), BorderSide.none, reason: name);
          expect(style.elevation!.resolve(states), 0, reason: name);
          final shape =
              style.shape!.resolve(states)! as RoundedRectangleBorder;
          expect(shape.borderRadius,
              BorderRadius.circular(TvMetrics.controlRadius),
              reason: name);
        }
        final rest = style.backgroundColor!.resolve({})!;
        expect(rest == Colors.transparent || rest == TvColors.cardRaised,
            isTrue,
            reason: name);
        expect(style.backgroundColor!.resolve({WidgetState.focused}), _lime,
            reason: name);
        expect(style.foregroundColor!.resolve({WidgetState.focused}), _black,
            reason: name);
      }
      expect(TvMetrics.controlRadius, inInclusiveRange(8, 12));
      expect(TvMetrics.radius, inInclusiveRange(10, 14));
    });

    test('only the Android TV app receives it', () {
      final app = File('lib/app.dart').readAsStringSync();
      expect(
        app,
        contains('darkTheme: PlatformProfile.isAndroidTv ? orvixTvTheme() '
            ': ThemeData('),
      );
      final users = [
        for (final file in Directory('lib').listSync(recursive: true))
          if (file is File &&
              file.path.endsWith('.dart') &&
              file.readAsStringSync().contains('orvixTvTheme()'))
            file.path.replaceAll(r'\', '/'),
      ]..sort();
      expect(users, ['lib/app.dart', 'lib/tv/tv_theme.dart']);
    });
  });

  group('controls', () {
    Future<void> pump(WidgetTester tester, Widget child) async {
      setTvCanvas(tester, tvCanvases['1080p']!);
      await tester.pumpWidget(MaterialApp(
        theme: orvixTvTheme(),
        home: Scaffold(body: Center(child: child)),
      ));
      await _settle(tester);
    }

    BoxDecoration boxOf(WidgetTester tester, Key key) => tester
        .widget<AnimatedContainer>(find
            .descendant(
                of: find.byKey(key), matching: find.byType(AnimatedContainer))
            .first)
        .decoration! as BoxDecoration;

    testWidgets('buttons: dark fill at rest, lime fill and growth on focus',
        (tester) async {
      const first = ValueKey('first'), second = ValueKey('second');
      await pump(
        tester,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TvButton(
              key: first,
              label: 'Play',
              icon: Icons.play_arrow_rounded,
              kind: TvButtonKind.primary,
              autofocus: true,
              onPressed: () {},
            ),
            const SizedBox(width: 12),
            TvButton(key: second, label: 'Trailer', onPressed: () {}),
          ],
        ),
      );
      expect(boxOf(tester, first).color, _lime);
      expect(boxOf(tester, second).color, TvColors.cardRaised);
      for (final key in [first, second]) {
        expect(boxOf(tester, key).border, isNull);
        expect(boxOf(tester, key).borderRadius,
            BorderRadius.circular(TvMetrics.controlRadius));
      }
      // The focused button is lifted by a soft black shadow, never a glow.
      expect(boxOf(tester, first).boxShadow, tvLift);
      expect(boxOf(tester, second).boxShadow, isNull);
      expect(tvLift.single.color.withValues(alpha: 1), _black);
      expect(tester.widget<Text>(find.text('Play')).style!.color, _black);
      expect(
          tester.widget<Icon>(find.byIcon(Icons.play_arrow_rounded)).color,
          _black);
      double scaleOf(Key key) => tester
          .widget<AnimatedScale>(find.descendant(
              of: find.byKey(key), matching: find.byType(AnimatedScale)))
          .scale;
      expect(scaleOf(first), TvMetrics.focusScale);
      expect(scaleOf(second), 1);

      final resting = tester.getRect(find.byKey(second));
      await _press(tester, _right);
      expect(boxOf(tester, first).color, TvColors.cardRaised);
      expect(boxOf(tester, first).boxShadow, isNull);
      expect(boxOf(tester, second).color, _lime);
      expect(tester.widget<Text>(find.text('Play')).style!.color, _lime,
          reason: 'the main action keeps its lime label at rest');
      expect(tester.getRect(find.byKey(second)), resting,
          reason: 'focus never moves the layout');
      expectTvLook(tester, 'buttons');
    });

    testWidgets('tabs show selected and focused as two different things',
        (tester) async {
      const chosen = ValueKey('chosen'), other = ValueKey('other');
      await pump(
        tester,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TvTab(key: chosen, label: 'All', selected: true, onPressed: () {}),
            const SizedBox(width: 12),
            TvTab(
              key: other,
              label: 'Movies',
              selected: false,
              autofocus: true,
              onPressed: () {},
            ),
          ],
        ),
      );
      expect(boxOf(tester, chosen).color, TvColors.cardRaised);
      expect(tester.widget<Text>(find.text('All')).style!.color, _lime);
      expect(boxOf(tester, other).color, _lime);
      expect(tester.widget<Text>(find.text('Movies')).style!.color, _black);
      expectTvLook(tester, 'tabs');
    });

    testWidgets('posters get the ring without changing size', (tester) async {
      await pump(
        tester,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TvPosterCard(
                item: _movie, width: 130, autofocus: true, onPressed: () {}),
            const SizedBox(width: 24),
            TvPosterCard(item: _series, width: 130, onPressed: () {}),
          ],
        ),
      );
      final posters = find.byType(TvPosterCard);
      expect(tester.getSize(posters.first), tester.getSize(posters.last));
      final outlines =
          tvSurfaces(tester).where((surface) => surface.outlined).toList();
      expect(outlines, hasLength(1));
      expect(outlines.single.side.color, _lime);
      expect(outlines.single.side.width, TvMetrics.focusBorder);
      expect(outlines.single.radius, TvMetrics.radius);
    });

    testWidgets('stock dialogs follow the same rule', (tester) async {
      await pump(
        tester,
        Builder(
          builder: (context) => TvButton(
            label: 'Open',
            autofocus: true,
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                title: const Text('Remove from Library?'),
                content: const Text('Your watch history stays.'),
                actions: [
                  TextButton(onPressed: () {}, child: const Text('Cancel')),
                  FilledButton(
                    autofocus: true,
                    onPressed: () {},
                    child: const Text('Remove'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await _press(tester, _ok);
      expect(find.text('Remove from Library?'), findsOneWidget);
      await _walk(tester, 'stock dialog', [_left, _right]);
      final dialog = tester.widget<Material>(find
          .descendant(
              of: find.byType(AlertDialog), matching: find.byType(Material))
          .first);
      expect(dialog.color, TvColors.card);
      expect(dialog.surfaceTintColor, Colors.transparent);
    });

    testWidgets('the options dialog marks the choice and lights the focus',
        (tester) async {
      await pump(
        tester,
        Builder(
          builder: (context) => TvButton(
            label: 'Open',
            autofocus: true,
            onPressed: () => showTvOptionsDialog<int>(
              context,
              title: 'Preferred quality',
              options: const [(0, 'Auto'), (1, '4K'), (2, '1080p')],
              selected: 1,
            ),
          ),
        ),
      );
      await _press(tester, _ok);
      expect(find.text('Preferred quality'), findsOneWidget);
      await _walk(tester, 'options dialog', [_down, _up, _up]);
    });

    testWidgets('the lockup is the whole official logo and the wordmark',
        (tester) async {
      await pump(tester, const TvOrvixBrand(logoSize: 60));
      final logo = find.descendant(
          of: find.byType(TvOrvixBrand), matching: find.byType(Image));
      expect(
        (tester.widget<Image>(logo).image as AssetImage).assetName,
        'assets/branding/orvix_logo.webp',
      );
      expect(tester.getSize(logo), const Size.square(60));
      // Nothing cuts the plate or its edge off.
      expect(
        find.descendant(
          of: find.byType(TvOrvixBrand),
          matching: find.byWidgetPredicate((widget) =>
              widget is ClipOval || widget is ClipRect || widget is ClipRRect),
        ),
        findsNothing,
      );
      final word = find.text('orvix');
      expect(tester.widget<Text>(word).style!.color, const Color(0xFFEEFFD3));
      expect(tester.getCenter(word).dy,
          moreOrLessEquals(tester.getCenter(logo).dy, epsilon: .5));
      expect(find.bySemanticsLabel('Orvix'), findsOneWidget);
    });

    testWidgets('controls are compact: 40 for buttons, 36 for the rest',
        (tester) async {
      await pump(
        tester,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TvButton(icon: Icons.play_arrow, label: 'Play', onPressed: () {}),
            TvTab(label: 'Season 1', selected: true, onPressed: () {}),
            FilledButton(onPressed: () {}, child: const Text('Save order')),
            TextButton(onPressed: () {}, child: const Text('Cancel')),
            IconButton(onPressed: () {}, icon: const Icon(Icons.arrow_back)),
          ],
        ),
      );
      expect(tester.getSize(find.byType(TvButton)).height, 40);
      for (final type in [TvTab, FilledButton, TextButton, IconButton]) {
        expect(tester.getSize(find.byType(type)).height, 36, reason: '$type');
      }
      expect(tester.widget<Text>(find.text('Play')).style!.fontSize, 15);
      expect(tester.widget<Text>(find.text('Season 1')).style!.fontSize, 14);
    });

    testWidgets('a button across a form grows no more than a short one',
        (tester) async {
      const wide = ValueKey('wide'), short = ValueKey('short');
      await pump(
        tester,
        SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TvButton(
                key: wide,
                label: 'Sign in',
                expanded: true,
                autofocus: true,
                onPressed: () {},
              ),
              TvButton(key: short, label: 'Cancel', onPressed: () {}),
            ],
          ),
        ),
      );
      double growth(Key key) {
        final scale = tester.widget<AnimatedScale>(find.descendant(
            of: find.byKey(key), matching: find.byType(AnimatedScale)));
        return (scale.scale - 1) * tester.getSize(find.byKey(key)).width;
      }

      expect(growth(wide), inInclusiveRange(2, 6));
      await _press(tester, _down);
      expect(growth(short), inInclusiveRange(2, 6));
    });
  });

  group('screens', () {
    Future<void> pumpScreen(WidgetTester tester, Widget home, Size size,
        {double ratio = 1}) async {
      setTvCanvas(tester, size, ratio: ratio);
      await tester.pumpWidget(MaterialApp(theme: orvixTvTheme(), home: home));
      await _settle(tester, 10);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 4));
      });
    }

    /// Opens a navigation entry with the remote.
    Future<void> open(WidgetTester tester, String label) async {
      final order = [
        for (final entry
            in tester.widget<TvShell>(find.byType(TvShell)).destinations)
          entry.label,
      ];
      final target = order.indexOf(label);
      int current() => order.indexWhere(
          (entry) => _focusInside(tester, ValueKey('tv-nav-$entry')));
      for (var i = 0; i < 8 && current() < 0; i++) {
        await _press(tester, _left);
      }
      for (var i = 0; i < order.length && current() != target; i++) {
        await _press(tester, current() < target ? _down : _up);
      }
      expect(current(), target, reason: 'the remote reaches $label');
      expectTvFocusIsLime(tester, 'navigation: $label');
      expectTvLook(tester, 'navigation: $label');
      await _press(tester, _ok);
      await _settle(tester);
    }

    for (final MapEntry(key: name, value: size) in tvCanvases.entries) {
      for (final page in [
        'Home',
        'Search',
        'Library',
        'Clouds',
        'Sources',
        'Settings',
        'Account',
        'Support',
        'About',
      ]) {
        testWidgets('$page on $name', (tester) async {
          if (!await loadTvFonts()) {
            markTestSkipped('Flutter SDK fonts not found');
            return;
          }
          await pumpScreen(tester, _shell(), size);
          await open(tester, page);
          if (_focusInside(tester, ValueKey('tv-nav-$page'))) {
            await _press(tester, _right);
          }
          await _walk(tester, '$page on $name', _pageWalk);
        });
      }

      for (final item in [_movie, _series]) {
        testWidgets('${item.kind.name} details on $name', (tester) async {
          if (!await loadTvFonts()) {
            markTestSkipped('Flutter SDK fonts not found');
            return;
          }
          await pumpScreen(tester, _details(item), size);
          expect(find.text(item.title), findsWidgets);
          await _walk(tester, '${item.kind.name} details on $name', _pageWalk);
        });
      }

      testWidgets('source browser on $name', (tester) async {
        if (!await loadTvFonts()) {
          markTestSkipped('Flutter SDK fonts not found');
          return;
        }
        await pumpScreen(
          tester,
          TvSourceBrowserScreen(
            sources: _Sources(),
            item: _movie,
            resultsFuture: Future.value(_results),
            preferFreeP2p: false,
          ),
          size,
        );
        await _walk(tester, 'source browser on $name', [
          _down, _down, _up, _up, _up, //
          _right, _right, _left, _up, _right, _down, _down,
        ]);
      });
    }

    testWidgets('the shell paints black behind every page', (tester) async {
      await pumpScreen(tester, _shell(), tvCanvases['1080p']!);
      for (final scaffold in tester.widgetList<Scaffold>(
          find.byType(Scaffold, skipOffstage: false))) {
        final color = scaffold.backgroundColor;
        expect(color == null || color == _black || color.a == 0, isTrue,
            reason: 'scaffold $color');
      }
      final brand = tester.getRect(find.byType(TvOrvixBrand).first);
      final icon = tester.getRect(find
          .descendant(
              of: find.byKey(const ValueKey('tv-nav-Home')),
              matching: find.byType(Icon))
          .first);
      expect(brand.left + 20, moreOrLessEquals(icon.center.dx, epsilon: 1.5),
          reason: 'the logo sits over the icon column');
    });

    testWidgets('preparing a source keeps the black canvas', (tester) async {
      await SourceStartPreferencesService.set(
        SourceStartSurface.androidTv,
        SourceStartMode.autoPlayBest,
      );
      await pumpScreen(tester, _details(_movie, sourcesAnswer: false),
          tvCanvases['1080p']!);
      expectTvFocusIsLime(tester, 'Play');
      await _press(tester, _ok);
      await _settle(tester);
      expect(find.textContaining('Finding sources for'), findsOneWidget);
      expectTvLook(tester, 'preparing');
      expect(
        tvSurfaces(tester).where((surface) =>
            surface.size == tvCanvases['1080p'] &&
            surface.fills.contains(_black)),
        isNotEmpty,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('player', () {
    late FakeExoBackend backend;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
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
    });

    Future<void> film(WidgetTester tester, Size size) async {
      await loadTvFonts();
      await openExo(tester, 'https://cdn.example.org/film.mkv',
          item: exoTestMovie, size: size);
      final id = backend.lastId;
      backend.video(id, 1920, 1080);
      backend.tracks(id, [
        for (final (group, language) in [(1, 'en'), (2, 'si')])
          {
            'type': 'text',
            'group': group,
            'track': 0,
            'language': language,
            'mimeType': OrvixExoTrack.parsedCuesMime,
            'codecs': 'application/x-subrip',
            'selected': group == 1,
            'supported': true,
          },
      ]);
      backend.state(id, positionMs: 60000, durationMs: 2640000);
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)));
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    Finder labelled(String label) => find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == label,
        );

    for (final MapEntry(key: name, value: size) in tvCanvases.entries) {
      testWidgets('controls and menus on $name', (tester) async {
        await film(tester, size);
        await _press(tester, _up);
        expect(labelled('Pause'), findsOneWidget);
        await _walk(tester, 'player on $name', [
          _right, _right, _right, _left, _left, _up, _down, //
        ]);

        // The subtitle menu, reached and opened with the remote.
        bool onSubtitles() {
          var found = false;
          FocusManager.instance.primaryFocus?.context
              ?.visitAncestorElements((element) {
            final widget = element.widget;
            if (widget is Semantics && widget.properties.label != null) {
              found = widget.properties.label == 'Subtitles';
              return false;
            }
            return true;
          });
          return found;
        }

        for (var i = 0; i < 8 && !onSubtitles(); i++) {
          await _press(tester, _right);
        }
        for (var i = 0; i < 16 && !onSubtitles(); i++) {
          await _press(tester, _left);
        }
        expect(onSubtitles(), isTrue);
        await _press(tester, _ok);
        // Below the fold on a TV: Down brings it into view.
        final style = find.text('Subtitle style');
        for (var i = 0; i < 8 && style.evaluate().isEmpty; i++) {
          await _press(tester, _down);
        }
        expect(style, findsOneWidget);
        await _walk(tester, 'subtitle menu on $name', [_down, _down, _up]);
      });
    }

    /// The fills of the seek bar's played part and knob.
    Set<Color> limesOnScreen(WidgetTester tester) => {
          for (final box in tester
              .widgetList<Container>(find.byType(Container))
              .map((container) => container.decoration)
              .whereType<BoxDecoration>())
            if (box.color == TvColors.primary ||
                box.color == ExoPlayerColors.lime)
              box.color!,
        };

    testWidgets('the seek bar uses the TV lime', (tester) async {
      await film(tester, tvCanvases['1080p']!);
      await _press(tester, _up);
      expect(limesOnScreen(tester), {TvColors.primary});
    });

    testWidgets('phones keep their own player colours', (tester) async {
      PlatformProfile.debugAndroidTvOverride = false;
      await film(tester, const Size(844, 390));
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).last);
      expect(scaffold.backgroundColor, ExoPlayerColors.background);
      expect(ExoPlayerColors.surface, isNot(TvColors.surface));
      expect(ExoPlayerColors.card, isNot(TvColors.card));
      expect(limesOnScreen(tester), {ExoPlayerColors.lime});
    });
  });
}
