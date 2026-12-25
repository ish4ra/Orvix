// The Windows and macOS look, checked on what is really painted: a true black
// canvas, neutral surfaces, one full-strength lime, low corners and no
// outlined pills, at every window size and at larger text. Also what each of
// the two apps keeps doing its own way, and that the phones, tablets and TVs
// that share these pages do not get the desktop look.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/ui/desktop/ai_subtitle_v2_desktop_settings.dart';
import 'package:orvix/app.dart';
import 'package:orvix/desktop/desktop_brand.dart';
import 'package:orvix/desktop/desktop_sidebar.dart';
import 'package:orvix/desktop/desktop_style.dart';
import 'package:orvix/desktop/desktop_widgets.dart';
import 'package:orvix/models/media_item.dart';
import 'package:orvix/screens/details_screen.dart';
import 'package:orvix/screens/home_screen.dart';
import 'package:orvix/services/cloud_preferences_service.dart';
import 'package:orvix/services/media_state_service.dart';
import 'package:orvix/services/pikpak_service.dart';
import 'package:orvix/services/pikpak_transfer_service.dart';
import 'package:orvix/services/platform_profile.dart';
import 'package:orvix/services/playback_service.dart';
import 'package:orvix/services/source_provider_service.dart';
import 'package:orvix/services/supporters_service.dart';
import 'package:orvix/services/torbox_service.dart';
import 'package:orvix/widgets/media_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/desktop_visual.dart';
import 'support/orvix_shell_harness.dart';

const _lime = Color(0xFFB9FF45);
const _black = Color(0xFF000000);

/// Full windows down to a narrow one, on both sides of every change in
/// layout: labelled sidebar from 1180 px, wide Home and Details from 900, slim
/// sidebar from 720, and a bottom bar below that.
const _windows = [
  Size(1920, 1080),
  Size(1440, 900),
  Size(1180, 760),
  Size(900, 700),
  Size(899, 700),
  Size(720, 640),
  Size(719, 700),
  Size(480, 700),
];

const _pages = [
  'Home', 'Search', 'Library', 'Clouds', 'Sources', //
  'Settings', 'Account', 'Support', 'About',
];

const _cast = [
  CastMember(name: 'Mara Ellison', character: 'Captain Vey'),
  CastMember(
    name: 'Christopher Eccleston-Reyes',
    character: 'The Harbourmaster of the Outer Islands',
  ),
  CastMember(name: 'Zendaya'),
];

const _movie = MediaItem(
  id: 'tt0000001',
  kind: MediaKind.movie,
  title: 'The Long Night of the Paper Lanterns',
  year: '2024',
  rating: 8.1,
  runtime: '128 min',
  genres: ['Drama', 'Mystery', 'Science Fiction'],
  description: 'A lighthouse keeper finds a lantern that never goes out and '
      'follows its light across a sea nobody has charted, where the maps stop '
      'agreeing with each other and the harbours move at night.',
  directors: ['Ana Ruiz'],
  country: 'United Kingdom',
  certification: 'PG-13',
  castMembers: _cast,
);

final _series = MediaItem(
  id: 'tt0000100',
  kind: MediaKind.series,
  title: 'Harbour Lights',
  year: '2020–',
  rating: 8.7,
  genres: const ['Drama'],
  description: 'Five families share one harbour and one secret.',
  castMembers: _cast,
  episodes: [
    for (var season = 1; season <= 3; season++)
      for (var episode = 1; episode <= 9; episode++)
        EpisodeItem(
          id: 's${season}e$episode',
          season: season,
          episode: episode,
          title: 'Chapter $season-$episode',
          rating: 8 + episode / 10,
          overview: 'The tide takes the old pier, and with it the only proof '
              'that anybody was ever there.',
        ),
  ],
);

class _State extends MediaStateService {
  @override
  Future<List<ContinueWatchingEntry>> continueWatching({int limit = 24}) async =>
      [
        for (var i = 0; i < 9; i++)
          ContinueWatchingEntry(
            item: MediaItem(
              id: 'ttresume$i',
              kind: MediaKind.movie,
              title: 'Resume $i',
            ),
            position: const Duration(minutes: 10),
            duration: const Duration(minutes: 90),
            updatedAt: DateTime(2026, 10, 1),
          ),
      ];

  @override
  Future<List<MediaItem>> library() async => [
        for (var i = 0; i < 7; i++)
          MediaItem(id: 'ttown$i', kind: MediaKind.movie, title: 'Owned $i'),
      ];

  @override
  Future<List<MediaItem>> watchlist() async => const [];
}

class _Playback implements PlaybackService {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// A connected cloud with two files in it.
class _TorBox implements TorBoxService {
  @override
  Future<bool> get isConnected async => true;

  @override
  Future<TorBoxAccount> account() async =>
      const TorBoxAccount(email: 'reader@example.test', plan: 'Pro');

  @override
  Future<List<TorBoxItem>> listTorrents({bool fresh = false}) async => [
        for (final (i, name) in ['Paper.Lanterns.mkv', 'Harbour.S01'].indexed)
          TorBoxItem(
            id: i,
            name: name,
            progress: 100,
            size: 4000000000,
            state: 'cached',
            cached: true,
            downloadFinished: true,
            files: const [],
            kind: TorBoxTransferKind.torrent,
          ),
      ];

  @override
  Future<List<TorBoxItem>> listWebDownloads({bool fresh = false}) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _PrefersTorBox extends CloudPreferencesService {
  @override
  Future<CloudProvider> getPreferred() async => CloudProvider.torbox;
}

/// One supporter with a page to open and one without.
class _Supporters implements SupportersRepository {
  @override
  Future<List<OrvixContributor>> fetchContributors() async => const [
        OrvixContributor(login: 'harbour', contributions: 12),
      ];

  @override
  Future<List<OrvixSupporter>> fetchPublicSupporters() async => [
        for (final (name, page) in [
          ('Mara', 'https://example.test/mara'),
          ('Idris', null),
        ])
          OrvixSupporter(
            name: name,
            provider: 'github',
            supportType: 'Sponsor',
            since: DateTime(2026),
            profileUrl: page,
          ),
      ];
}

/// Holds Play at its first step, the look into the connected clouds.
class _WaitingCloudPreferences extends CloudPreferencesService {
  @override
  Future<CloudProvider> getPreferred() => Completer<CloudProvider>().future;
}

class _Sources extends SourceProviderService {
  _Sources([this.results, this.pinned = false]);

  /// What the providers answer; they never answer when it is null.
  final List<SourceResult>? results;

  /// Whether the title has a pinned release.
  final bool pinned;

  @override
  Future<PinnedSourcePreference?> getPinnedSourcePreference(
    String targetKey,
  ) async =>
      pinned
          ? const PinnedSourcePreference(
              identity: 'pinned',
              provider: 'Provider 1',
              label: 'Paper.Lanterns.2024.2160p.WEB-DL.DDP5.1.H.265-GROUP',
            )
          : null;

  @override
  Future<void> prefetch(MediaItem item, {EpisodeItem? episode}) async {}

  @override
  Stream<SourceResolutionUpdate> resolveProgressive(
    MediaItem item, {
    EpisodeItem? episode,
    bool includeLowQuality = false,
    bool forceRefresh = false,
  }) {
    final results = this.results;
    if (results == null) return StreamController<SourceResolutionUpdate>().stream;
    return Stream.value(SourceResolutionUpdate(
      results: results,
      completedProviders: 1,
      totalProviders: 1,
    ));
  }
}

final _results = [
  for (final (i, quality) in ['4K', '1080P', '1080P', '720P', '480P'].indexed)
    SourceResult(
      provider: 'Provider ${i % 3 + 1}',
      title: 'Paper.Lanterns.2024.$quality.WEB-DL.DDP5.1.H.265-GROUP$i',
      resource: 'https://example.test/source-$i.mkv',
      isMagnet: false,
      sortMode: SourceSortMode.quality,
      quality: quality,
      seeders: 100 - i,
      sizeBytes: 4000000000 - i * 100000000,
    ),
];

/// The whole app, signed out of every cloud or [connected] to one.
Widget _shell({bool connected = false}) => debugBuildOrvixShell(
      catalog: ShellCatalog(),
      pikpak: PikPakService(),
      transfer: PikPakTransferService(),
      sources: _Sources(),
      torbox: connected ? _TorBox() : TorBoxService(),
      cloudPreferences:
          connected ? _PrefersTorBox() : CloudPreferencesService(),
      playback: _Playback(),
      mediaState: _State(),
    );

DetailsScreen _details(
  MediaItem item, {
  List<SourceResult>? results,
  bool pinned = false,
  CloudPreferencesService? cloudPreferences,
}) =>
    DetailsScreen(
      item: item,
      catalog: ShellCatalog(),
      pikpak: PikPakService(),
      transfer: PikPakTransferService(),
      sources: _Sources(results, pinned),
      torbox: _TorBox(),
      cloudPreferences: cloudPreferences ?? CloudPreferencesService(),
      playback: _Playback(),
      mediaState: _State(),
    );

Future<void> _pump(WidgetTester tester, Widget app, Size window) async {
  setWindow(tester, window);
  tolerateInkNotice();
  await tester.pumpWidget(app);
  await settle(tester);
}

Future<TestGesture> _mouse(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(1, 1));
  addTearDown(mouse.removePointer);
  return mouse;
}

Finder _nav(String label) => find.byKey(ValueKey('desktop-nav-$label'));

/// The fill and outline a sidebar entry shows right now.
Surface _entry(WidgetTester tester, String label, {bool outline = false}) {
  final boxes = tester
      .elementList(find.descendant(
        of: _nav(label),
        matching: find.byType(DecoratedBox),
      ))
      .map((element) => surfaceOf(element)!)
      .toList();
  return boxes.singleWhere((s) => outline ? s.side.width > 0 : s.fills.isNotEmpty);
}

bool _focusIn(Finder finder) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  final targets = finder.evaluate().toSet();
  var found = targets.contains(focused);
  focused.visitAncestorElements((ancestor) {
    found = found || targets.contains(ancestor);
    return !found;
  });
  return found;
}

/// The button showing [label]. Older Flutter versions give buttons with an
/// icon a class of their own, so this looks for any kind of button.
Finder _button(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    );

/// Where focus rings are drawn. A chip draws its own twice, in one place.
Set<Rect> _rings(WidgetTester tester) => {
      for (final element in tester.allElements)
        if (surfaceOf(element)?.focusRing ?? false)
          tester.getRect(find.byElementPredicate((e) => e == element)),
    };

/// What the row around [content] draws over itself.
BoxDecoration _rowMark(WidgetTester tester, Finder content) =>
    tester
        .widget<DecoratedBox>(find
            .descendant(
              of: find.ancestor(of: content, matching: find.byType(DesktopRow)),
              matching: find.byWidgetPredicate((widget) =>
                  widget is DecoratedBox &&
                  widget.position == DecorationPosition.foreground),
            )
            .first)
        .decoration as BoxDecoration;

/// Presses Tab through everything on screen. Every stop must show where the
/// keyboard is: one ring, or a field with its lime outline. Tabs, segments and
/// headers have a fill of their own. Returns the number of stops.
Future<int> _tabThrough(WidgetTester tester, String where) async {
  final ownFill = find.byWidgetPredicate((widget) =>
      widget is SegmentedButton ||
      widget is TabBar ||
      widget is ExpansionTile ||
      widget is AiSubtitleV2DesktopEntry);
  final stops = <FocusNode>{};
  while (stops.length < 80) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await settle(tester, 3);
    final stop = FocusManager.instance.primaryFocus!;
    if (!stops.add(stop)) break;
    if (_focusIn(ownFill)) continue;
    final fields = tester
        .widgetList<InputDecorator>(find.byType(InputDecorator))
        .where((field) => field.isFocused);
    expect(_rings(tester).length + fields.length, 1,
        reason: '$where, stop ${stops.length}: ${stop.context?.widget}');
  }
  return stops.length;
}

void main() {
  late VoidCallback restoreServices;

  setUpAll(loadDesktopFonts);
  setUp(() {
    restoreServices = useOfflineShellServices();
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
  });
  tearDown(() {
    restoreServices();
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
  });

  group('theme', () {
    test('the canvas is true black and no surface has a hue', () {
      final theme = orvixDesktopTheme();
      final scheme = theme.colorScheme;
      expect(theme.scaffoldBackgroundColor, _black);
      expect(scheme.surface, _black);
      for (final surface in [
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
        theme.canvasColor,
        theme.cardTheme.color!,
        theme.dialogTheme.backgroundColor!,
        theme.bottomSheetTheme.backgroundColor!,
        theme.popupMenuTheme.color!,
        theme.snackBarTheme.backgroundColor!,
        theme.navigationBarTheme.backgroundColor!,
        DesktopColors.surface,
        DesktopColors.card,
        DesktopColors.control,
        DesktopColors.controlHover,
        DesktopColors.border,
      ]) {
        expect(surface.a, 1);
        expect([surface.g, surface.b], everyElement(surface.r));
        expect(surface.r, lessThan(.2));
      }
    });

    test('raising a surface never tints it', () {
      final theme = orvixDesktopTheme();
      for (final elevation in [1.0, 3.0, 6.0, 12.0]) {
        expect(
          ElevationOverlay.applySurfaceTint(
            _black,
            theme.colorScheme.surfaceTint,
            elevation,
          ),
          _black,
        );
      }
      for (final tint in [
        theme.cardTheme.surfaceTintColor,
        theme.dialogTheme.surfaceTintColor,
        theme.bottomSheetTheme.surfaceTintColor,
        theme.popupMenuTheme.surfaceTintColor,
        theme.navigationBarTheme.surfaceTintColor,
      ]) {
        expect(tint, Colors.transparent);
      }
    });

    test('the accent is the full Orvix lime with black on it', () {
      final scheme = orvixDesktopTheme().colorScheme;
      expect(scheme.primary, _lime);
      expect(scheme.secondary, _lime);
      expect(scheme.onPrimary, _black);
      expect(contrast(scheme.onPrimary, scheme.primary), greaterThan(15));
      expect(contrast(DesktopColors.textMuted, DesktopColors.card),
          greaterThan(7));
    });

    test('a field turns its low-cornered outline lime while it has focus', () {
      final field = orvixDesktopTheme().inputDecorationTheme;
      expect(field.focusedBorder!.borderSide.color, _lime);
      for (final border in [field.enabledBorder!, field.focusedBorder!]) {
        expect((border as OutlineInputBorder).borderRadius,
            BorderRadius.circular(DesktopMetrics.controlRadius));
      }
      expect(isTintedDark(field.enabledBorder!.borderSide.color), isFalse);
    });
  });

  group('controls', () {
    final controls = <String, (Widget, {Color hover})>{
      'filled button': (
        FilledButton(onPressed: () {}, child: const Text('Save')),
        hover: DesktopColors.primaryHover,
      ),
      'outlined button': (
        OutlinedButton(onPressed: () {}, child: const Text('Sort')),
        hover: DesktopColors.controlHover,
      ),
      'elevated button': (
        ElevatedButton(onPressed: () {}, child: const Text('Open')),
        hover: DesktopColors.controlHover,
      ),
      'text button': (
        TextButton(onPressed: () {}, child: const Text('Cancel')),
        hover: DesktopColors.control,
      ),
    };

    for (final MapEntry(key: name, value: (control, :hover))
        in controls.entries) {
      testWidgets('a $name answers the pointer and the keyboard',
          (tester) async {
        await _pump(
          tester,
          desktopApp(Scaffold(body: Center(child: control))),
          const Size(600, 400),
        );
        final button = find.byWidget(control);
        Surface shown() => controlSurface(tester.element(button));
        final rest = shown();
        final size = tester.getSize(button);
        expectDesktopLook(tester, name);
        expect(rest.outlined, isFalse);
        expect(rest.radius, DesktopMetrics.controlRadius);

        final mouse = await _mouse(tester);
        await mouse.moveTo(tester.getCenter(button));
        await settle(tester);
        expect(shown().fills, [hover]);
        expect(shown().outlined, isFalse);
        await mouse.moveTo(const Offset(1, 1));
        await settle(tester);
        expect(shown().fills, rest.fills);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await settle(tester);
        final focused = shown();
        expect(focused.side.color, _lime);
        expect(focused.side.width, 2);
        expect(focused.side.strokeAlign, greaterThan(1),
            reason: 'the ring stands off the button');
        expect(focused.fills, rest.fills);
        expect(tester.getSize(button), size, reason: 'nothing moves');
        expectDesktopLook(tester, '$name with focus');
      }, variant: const DesktopVariant());
    }

    testWidgets('a chip is ringed like a button', (tester) async {
      final chip = FilterChip(
        label: const Text('Smooth'),
        onSelected: (_) {},
      );
      await _pump(
        tester,
        desktopApp(Scaffold(body: Center(child: chip))),
        const Size(600, 400),
      );
      final size = tester.getSize(find.byWidget(chip));
      expect(controlSurface(tester.element(find.byWidget(chip))).outlined,
          isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await settle(tester);
      expect(controlSurface(tester.element(find.byWidget(chip))).focusRing,
          isTrue);
      expect(tester.getSize(find.byWidget(chip)), size);
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('chosen chips and segments are lime with black on them',
        (tester) async {
      await _pump(
        tester,
        desktopApp(Scaffold(
          body: Column(children: [
            FilterChip(
              label: const Text('Free P2P'),
              selected: true,
              onSelected: (_) {},
            ),
            ChoiceChip(
              label: const Text('MPV'),
              selected: false,
              onSelected: (_) {},
            ),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('All')),
                ButtonSegment(value: 1, label: Text('Movies')),
              ],
              selected: const {0},
              onSelectionChanged: (_) {},
            ),
            IconButton.filledTonal(
              onPressed: () {},
              icon: const Icon(Icons.refresh_rounded),
            ),
            const FilledButton(onPressed: null, child: Text('Not yet')),
          ]),
        )),
        const Size(600, 400),
      );
      expectDesktopLook(tester, 'chips');
      Color colorOf(String label) => tester
          .widget<RichText>(find.descendant(
            of: find.text(label),
            matching: find.byType(RichText),
          ))
          .text
          .style!
          .color!;
      expect(controlSurface(tester.element(find.byType(FilterChip))).lime,
          isTrue);
      expect(controlSurface(tester.element(find.byType(ChoiceChip))).lime,
          isFalse);
      expect(colorOf('Free P2P'), _black);
      expect(colorOf('MPV'), DesktopColors.text);
      expect(colorOf('All'), _black);
      expect(colorOf('Movies'), DesktopColors.text);
      expect(
        controlSurface(tester.element(find.byType(FilledButton))).lime,
        isFalse,
        reason: 'a button that does nothing must not look like the main one',
      );
    }, variant: const DesktopVariant());

    testWidgets('dialogs, sheets and menus are flat neutral panels',
        (tester) async {
      await _pump(
        tester,
        desktopApp(Scaffold(
          body: Builder(
            builder: (context) => Column(children: [
              TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('Dialog'),
                    actions: [
                      FilledButton(onPressed: () {}, child: const Text('Yes')),
                    ],
                  ),
                ),
                child: const Text('dialog'),
              ),
              TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  showDragHandle: true,
                  builder: (_) => const SizedBox(height: 90),
                ),
                child: const Text('sheet'),
              ),
              PopupMenuButton<int>(
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 1, child: Text('First')),
                ],
                child: const Text('menu'),
              ),
            ]),
          ),
        )),
        const Size(700, 500),
      );
      for (final kind in ['dialog', 'sheet', 'menu']) {
        await tester.tap(find.text(kind));
        await settle(tester);
        final panels = [
          for (final element in tester.allElements)
            if (surfaceOf(element) case final s?
                when s.fills.contains(DesktopColors.card))
              element,
        ];
        expect(panels, isNotEmpty, reason: kind);
        for (final panel in panels) {
          final widget = panel.widget;
          if (widget is Material) expect(widget.elevation, 0, reason: kind);
        }
        expectDesktopLook(tester, kind);
        await tester.tapAt(const Offset(690, 4));
        await settle(tester);
      }
    }, variant: const DesktopVariant());
  });

  group('sidebar', () {
    testWidgets('the lockup is small, even, and right above Home',
        (tester) async {
      await _pump(tester, desktopApp(_shell()), const Size(1440, 900));
      final sidebar = find.byType(DesktopSidebar);
      final brand = find.descendant(
        of: sidebar,
        matching: find.byType(DesktopOrvixBrand),
      );
      final ring = tester.getRect(find.descendant(
        of: brand,
        matching: find.byType(ClipOval),
      ));
      final wordmark = tester.getRect(find.descendant(
        of: brand,
        matching: find.byType(CustomPaint),
      ));
      final home = tester.getRect(_nav('Home'));
      final homeIcon = tester.getRect(
        find.descendant(of: _nav('Home'), matching: find.byType(Icon)),
      );
      final homeLabel = tester.getRect(
        find.descendant(of: _nav('Home'), matching: find.byType(Text)),
      );

      expect(tester.getSize(sidebar), const Size(216, 900));
      expect(ring.size, const Size(28, 28));
      expect(wordmark.center.dy, moreOrLessEquals(ring.center.dy, epsilon: .5));
      // The box is 450 units high for letters of 266, so this is the height of
      // the letters: a little under half of the ring.
      expect(wordmark.height * 266 / 450, inInclusiveRange(11, 14));
      expect(ring.center.dx, moreOrLessEquals(homeIcon.center.dx, epsilon: .5));
      expect(wordmark.left, moreOrLessEquals(homeLabel.left, epsilon: .5));
      expect(ring.top, inInclusiveRange(12, 24));
      expect(home.top - ring.bottom, inInclusiveRange(12, 24),
          reason: 'no empty band between the brand and Home');
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('entries sit close together, in order, in two groups',
        (tester) async {
      await _pump(tester, desktopApp(_shell()), const Size(1440, 900));
      final entries = [for (final page in _pages) tester.getRect(_nav(page))];
      for (var i = 1; i < entries.length; i++) {
        final gap = entries[i].top - entries[i - 1].bottom;
        expect(gap, _pages[i] == 'Settings' ? 19 : 0, reason: _pages[i]);
        expect(entries[i].left, entries.first.left);
        expect(entries[i].height, 44);
      }
      // With a short window the entries scroll and the brand stays.
      setWindow(tester, const Size(1440, 360));
      await settle(tester);
      final ring = find.descendant(
        of: find.byType(DesktopSidebar),
        matching: find.byType(DesktopOrvixBrand),
      );
      final before = tester.getTopLeft(ring);
      await tester.scrollUntilVisible(
        _nav('About'),
        120,
        scrollable: find
            .descendant(
              of: find.byType(DesktopSidebar),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(_nav('About').hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(ring), before);
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('shows what is chosen, pointed at and focused',
        (tester) async {
      await _pump(tester, desktopApp(_shell()), const Size(1440, 900));
      Icon icon(String label) => tester.widget<Icon>(
          find.descendant(of: _nav(label), matching: find.byType(Icon)));

      expect(_entry(tester, 'Home').fills, [DesktopColors.control]);
      expect(icon('Home').color, _lime);
      expect(icon('Home').icon, Icons.home_rounded);
      expect(_entry(tester, 'Library').fills, [_black]);
      expect(icon('Library').color, DesktopColors.textMuted);
      expect(icon('Library').icon, Icons.video_library_outlined);

      final mouse = await _mouse(tester);
      await mouse.moveTo(tester.getCenter(_nav('Library')));
      await settle(tester);
      expect(_entry(tester, 'Library').fills, [DesktopColors.card]);
      expect(icon('Library').color, DesktopColors.text);
      await mouse.moveTo(const Offset(1, 1));
      await settle(tester);

      // Home, Search, Library.
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await settle(tester, 3);
      }
      expect(_focusIn(_nav('Library')), isTrue);
      expect(_entry(tester, 'Library', outline: true).focusRing, isTrue);
      expect(_rings(tester), hasLength(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(_entry(tester, 'Library').fills, [DesktopColors.control]);
      expect(icon('Library').color, _lime);
      expect(icon('Home').color, DesktopColors.textMuted);
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('names every entry and the chosen one for screen readers',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, desktopApp(_shell()), const Size(1000, 800));
      for (final page in _pages) {
        final node = tester.getSemantics(_nav(page));
        expect(node.label, page);
        expect(
          node,
          matchesSemantics(
            label: page,
            isButton: true,
            hasSelectedState: true,
            isSelected: page == 'Home',
            hasTapAction: true,
            isFocusable: true,
            hasFocusAction: true,
          ),
        );
      }
      await unmount(tester);
      semantics.dispose();
    }, variant: windowsOnly);

    testWidgets('a slim sidebar never cuts its labels, at any text size',
        (tester) async {
      for (final scale in [1.0, 1.6, 2.25]) {
        await _pump(
          tester,
          desktopApp(
            Scaffold(
              body: DesktopSidebar(
                destinations: [
                  for (final page in [..._pages, 'Watch Party'])
                    DesktopDestination(
                      icon: Icons.home_outlined,
                      selectedIcon: Icons.home_rounded,
                      label: page,
                    ),
                ],
                secondaryStart: 5,
                selectedIndex: 0,
                onSelected: (_) {},
                extended: false,
              ),
            ),
            textScale: scale,
          ),
          const Size(900, 900),
        );
        for (final page in [..._pages, 'Watch Party']) {
          final paragraph = tester.renderObject<RenderBox>(find.text(page));
          final label = tester.widget<RichText>(find.descendant(
            of: find.text(page),
            matching: find.byType(RichText),
          ));
          final full = TextPainter(
            text: label.text,
            textDirection: TextDirection.ltr,
            textScaler: label.textScaler,
          )..layout();
          expect(paragraph.size.width, greaterThanOrEqualTo(full.width - .5),
              reason: '$page at text size $scale');
          full.dispose();
        }
      }
    }, variant: const DesktopVariant());
  });

  group('pages', () {
    for (final window in _windows) {
      final width = window.width.toInt();
      testWidgets('every page in a $width px window', (tester) async {
        await _pump(tester, desktopApp(_shell()), window);
        // The shell keeps every page built, so this checks all of them.
        expectDesktopLook(tester, 'shell');
        expect(find.byType(NavigationRail), findsNothing);
        expect(
          find.byType(DesktopSidebar),
          width >= 720 ? findsOneWidget : findsNothing,
        );
        if (width >= 720) {
          expect(
            tester.getSize(find.byType(DesktopSidebar)).width,
            width >= 1180 ? 216 : 84,
          );
          for (final page in _pages) {
            await tester.ensureVisible(_nav(page));
            await tester.tap(_nav(page));
            await settle(tester, 4);
            expectDesktopLook(tester, page);
          }
        } else {
          await tester.tap(find.text('More'));
          await settle(tester);
          expectDesktopLook(tester, 'More');
        }
        await unmount(tester);
      }, variant: const DesktopVariant());
    }

    for (final page in ['Settings', 'Sources', 'Home']) {
      testWidgets('$page down to its end', (tester) async {
        await _pump(tester, desktopApp(_shell()), const Size(1100, 760));
        await tester.tap(_nav(page));
        await settle(tester);
        for (var i = 0; i < 7; i++) {
          await tester.dragFrom(const Offset(760, 640), const Offset(0, -560));
          await settle(tester, 4);
          expectDesktopLook(tester, '$page, part ${i + 1}');
        }
        await unmount(tester);
      }, variant: const DesktopVariant());
    }

    for (final (window, scale) in const [
      (Size(1440, 900), 1.3),
      (Size(1024, 720), 1.6),
      (Size(600, 760), 1.6),
    ]) {
      testWidgets(
          'text at $scale times its size in a ${window.width.toInt()} px '
          'window', (tester) async {
        await _pump(tester, desktopApp(_shell(), textScale: scale), window);
        if (window.width >= 720) {
          for (final page in _pages) {
            await tester.ensureVisible(_nav(page));
            await tester.tap(_nav(page));
            await settle(tester, 4);
          }
        }
        await unmount(tester);
        for (final item in [_movie, _series]) {
          await _pump(
            tester,
            desktopApp(_details(item, results: _results), textScale: scale),
            window,
          );
          expectDesktopLook(tester, item.title);
          await unmount(tester);
        }
      }, variant: const DesktopVariant());
    }

    testWidgets('files light up under the pointer and ring with the keyboard',
        (tester) async {
      await _pump(
        tester,
        desktopApp(_shell(connected: true)),
        const Size(1440, 900),
      );
      await tester.tap(_nav('Clouds'));
      await settle(tester, 6);
      final file = find.text('Paper.Lanterns.mkv');
      final row = find.ancestor(of: file, matching: find.byType(DesktopRow));
      final size = tester.getSize(row);
      expect(_rowMark(tester, file).color!.a, 0);

      final mouse = await _mouse(tester);
      await mouse.moveTo(tester.getCenter(file));
      await settle(tester);
      expect(_rowMark(tester, file).color!.a, greaterThan(.03));
      expect(_rowMark(tester, find.text('Harbour.S01')).color!.a, 0);
      expect(_rings(tester), isEmpty);
      await mouse.moveTo(const Offset(1, 1));
      await settle(tester);
      expect(_rowMark(tester, file).color!.a, 0);

      for (var i = 0; i < 40 && !_focusIn(row); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await settle(tester, 3);
      }
      expect(_rowMark(tester, file).border!.top.color, _lime);
      expect(_rings(tester), hasLength(1));
      expect(tester.getSize(row), size);
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('only supporters with a page light up', (tester) async {
      SupportersService.repository = _Supporters();
      await _pump(tester, desktopApp(_shell()), const Size(1440, 1100));
      await tester.tap(_nav('Support'));
      await settle(tester, 6);
      final mouse = await _mouse(tester);
      for (final (name, lit) in [('Mara', true), ('Idris', false)]) {
        await mouse.moveTo(tester.getCenter(find.text(name)));
        await settle(tester);
        expect(_rowMark(tester, find.text(name)).color!.a > .03, lit,
            reason: name);
      }
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('every stop of the keyboard shows where it is', (tester) async {
      SupportersService.repository = _Supporters();
      for (final connected in [false, true]) {
        await _pump(
          tester,
          desktopApp(_shell(connected: connected)),
          const Size(1440, 900),
        );
        for (final page in connected ? ['Clouds'] : _pages.skip(1)) {
          await tester.tap(_nav(page));
          await settle(tester, 6);
          expect(
            await _tabThrough(tester, page),
            greaterThan(_pages.length),
            reason: '$page has stops after the sidebar',
          );
        }
        await unmount(tester);
      }
    }, skip: legacyFlutter, variant: const DesktopVariant());
  });

  group('Home', () {
    late List<MediaItem> opened;
    late List<ContinueWatchingEntry> resumed;

    setUp(() {
      opened = [];
      resumed = [];
    });

    Future<void> pumpHome(
      WidgetTester tester, {
      Size window = const Size(1440, 900),
      List<String>? rows,
    }) async {
      SharedPreferences.setMockInitialValues({
        if (rows != null) 'pikora_home_sections_v1': rows,
      });
      await _pump(
        tester,
        desktopApp(Scaffold(
          body: HomeScreen(
            catalog: ShellCatalog(),
            sources: _Sources(),
            mediaState: _State(),
            onOpen: opened.add,
            onResume: resumed.add,
          ),
        )),
        window,
      );
    }

    /// Scrolls to the shelf called [title].
    Future<void> reveal(WidgetTester tester, String title) async {
      await tester.scrollUntilVisible(
        find.text(title),
        200,
        scrollable: find
            .byWidgetPredicate((w) =>
                w is Scrollable && w.axisDirection == AxisDirection.down)
            .first,
      );
      await settle(tester);
    }

    testWidgets('leads with one lime button over the artwork', (tester) async {
      await pumpHome(tester);
      final button = _button('View & Play');
      expect(tester.getSize(button).height, DesktopMetrics.heroButtonHeight);
      expect(controlSurface(tester.element(button)).lime, isTrue);
      expect(tester.getRect(button).left, DesktopMetrics.pageHorizontal);
      await tester.tap(button);
      expect(opened, hasLength(1));
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('each app keeps its row order and its Continue Watching',
        (tester) async {
      final windows = PlatformProfile.isWindowsDesktop;
      await pumpHome(
        tester,
        window: const Size(1440, 1600),
        rows: ['popularMovies', 'continueWatching', 'topRatedMovies'],
      );
      double top(String title) => tester.getTopLeft(find.text(title)).dy;
      expect(top('Trending Movies'), lessThan(top('Top Rated Movies')));
      expect(
        top('Continue Watching') < top('Trending Movies'),
        windows,
        reason: 'Windows always leads with it; macOS follows the chosen order',
      );
      await tester.tap(find.text('Resume 1'));
      await settle(tester);
      expect(opened.map((item) => item.title), windows ? ['Resume 1'] : isEmpty);
      expect(
        resumed.map((entry) => entry.item.title),
        windows ? isEmpty : ['Resume 1'],
      );
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('macOS keeps pull to refresh and the two-finger swipe',
        (tester) async {
      final mac = PlatformProfile.isMacDesktop;
      await pumpHome(tester);
      expect(
        find.byType(RefreshIndicator),
        mac ? findsOneWidget : findsNothing,
      );
      await reveal(tester, 'Continue Watching');
      final card = find.text('Resume 1');
      final before = tester.getCenter(card).dx;
      final swipe = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await swipe.panZoomStart(tester.getCenter(card));
      for (var x = -40.0; x >= -240; x -= 40) {
        await swipe.panZoomUpdate(tester.getCenter(card), pan: Offset(x, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await swipe.panZoomEnd();
      await settle(tester);
      final moved = before - tester.getCenter(card).dx;
      expect(moved, mac ? greaterThan(100) : 0);
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('shelf arrows are square, centred on the pictures and work',
        (tester) async {
      await pumpHome(tester);
      await reveal(tester, 'Continue Watching');
      final card = find.text('Resume 0');
      final picture = find.ancestor(of: card, matching: find.byType(InkWell));
      final shelf = tester.state<ScrollableState>(find
          .ancestor(of: card, matching: find.byType(Scrollable))
          .first);
      expect(shelf.position.pixels, 0);
      final arrow = find.ancestor(
        of: find.byIcon(Icons.chevron_right_rounded).hitTestable().first,
        matching: find.byType(Material),
      );
      final shape = tester.widget<Material>(arrow.first).shape;
      expect(shape, isA<RoundedRectangleBorder>());
      expect(tester.getSize(arrow.first), const Size(38, 38));
      expect(
        tester.getCenter(arrow.first).dy,
        moreOrLessEquals(tester.getRect(picture.first).center.dy, epsilon: 1),
      );
      await tester.tap(arrow.first);
      await settle(tester, 10);
      expect(shelf.position.pixels, greaterThan(300));
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('the keyboard goes from card to card with one lime ring',
        (tester) async {
      await pumpHome(tester);
      final stops = <String>[];
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await settle(tester, 4);
        final focused = FocusManager.instance.primaryFocus!.context!;
        expect(
          find.descendant(
            of: find.byElementPredicate((e) => e == focused),
            matching: find.byWidgetPredicate((w) =>
                w is Icon &&
                (w.icon == Icons.chevron_left_rounded ||
                    w.icon == Icons.chevron_right_rounded)),
          ),
          findsNothing,
          reason: 'shelf arrows are for the mouse',
        );
        expect(_rings(tester), hasLength(1), reason: 'stop ${i + 1}');
        final box = focused.findRenderObject()! as RenderBox;
        final rect = box.localToGlobal(Offset.zero) & box.size;
        expect(rect.left, greaterThanOrEqualTo(0), reason: 'stop ${i + 1}');
        expect(rect.right, lessThanOrEqualTo(1440), reason: 'stop ${i + 1}');
        final label = find.descendant(
          of: find.byElementPredicate((e) => e == focused),
          matching: find.textContaining('Resume'),
        );
        if (label.evaluate().isNotEmpty) {
          stops.add(tester.widget<Text>(label.first).data!);
        }
      }
      expect(stops, containsAllInOrder(['Resume 0', 'Resume 1', 'Resume 2']));
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('posters keep their size and shape and rise under the pointer',
        (tester) async {
      await pumpHome(tester);
      await reveal(tester, 'My Library');
      final card = find.ancestor(
        of: find.text('Owned 1'),
        matching: find.byType(MediaCard),
      );
      final size = tester.getSize(card);
      expect(size.width, 164);
      double scale() => tester
          .widget<AnimatedScale>(find.descendant(
            of: card,
            matching: find.byType(AnimatedScale),
          ))
          .scale;
      expect(scale(), 1);
      final mouse = await _mouse(tester);
      await mouse.moveTo(tester.getCenter(card));
      await settle(tester);
      expect(scale(), greaterThan(1));
      expect(tester.getSize(card), size);
      expectDesktopLook(tester, 'poster under the pointer');
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('Customize Home drags a row by its one handle',
        (tester) async {
      await pumpHome(
        tester,
        rows: ['popularMovies', 'popularTv', 'topRatedMovies'],
      );
      await tester.tap(find.byTooltip('Customize Home'));
      await settle(tester);
      expectDesktopLook(tester, 'Customize Home');
      expect(find.byIcon(Icons.drag_indicator_rounded), findsNWidgets(3));
      expect(find.byIcon(Icons.drag_handle), findsNothing);
      expect(find.byTooltip('Hide row').hitTestable(), findsNWidgets(3));

      final handle = find.byIcon(Icons.drag_indicator_rounded).first;
      final drag = await tester.startGesture(
        tester.getCenter(handle),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 8; i++) {
        await drag.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await drag.up();
      await tester.pumpAndSettle(const Duration(milliseconds: 50),
          EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));
      await tester.tap(find.text('Save'));
      await settle(tester);
      final saved = (await SharedPreferences.getInstance())
          .getStringList('pikora_home_sections_v1')!;
      expect(saved.first, 'popularTv');
      expect(saved, containsAll(['popularMovies', 'topRatedMovies']));
      await unmount(tester);
    }, skip: legacyFlutter, variant: const DesktopVariant());
  });

  group('Details', () {
    for (final window in _windows) {
      final width = window.width.toInt();
      testWidgets('a movie and a series in a $width px window',
          (tester) async {
        for (final item in [_movie, _series]) {
          await _pump(
            tester,
            desktopApp(_details(item, results: _results)),
            window,
          );
          expectDesktopLook(tester, item.title);
          for (var i = 0; i < 4; i++) {
            await tester.dragFrom(
              window.center(Offset.zero) + const Offset(0, 120),
              const Offset(0, -400),
            );
            await settle(tester, 4);
            expectDesktopLook(tester, '${item.title}, part ${i + 1}');
          }
          await unmount(tester);
        }
      }, variant: const DesktopVariant());
    }

    testWidgets('the buttons under the title share one height and one lime',
        (tester) async {
      await _pump(tester, desktopApp(_details(_movie)), const Size(1440, 900));
      final row = tester.getRect(_button('Play'));
      final limes = <String>[];
      for (final label in ['Play', 'Sources', 'Add to Library', 'Watchlist']) {
        final button = _button(label);
        expect(tester.getRect(button).top, row.top, reason: label);
        expect(tester.getRect(button).height, DesktopMetrics.heroButtonHeight,
            reason: label);
        if (controlSurface(tester.element(button)).lime) limes.add(label);
      }
      expect(limes, ['Play']);
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('nothing runs under the Back button while scrolling',
        (tester) async {
      await _pump(tester, desktopApp(_details(_series)), const Size(1100, 700));
      final back = tester.getRect(find.byTooltip('Back'));
      final title = find.text(_series.title);
      expect(tester.getRect(title).left, greaterThan(back.right));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -260));
      await settle(tester);
      expect(tester.getRect(find.byTooltip('Back')), back);
      for (final text in tester.elementList(find.byType(Text))) {
        final box = text.renderObject! as RenderBox;
        final rect = box.localToGlobal(Offset.zero) & box.size;
        expect(rect.overlaps(back), isFalse, reason: '${text.widget}');
      }
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('an episode opens its sources on Windows and plays on macOS',
        (tester) async {
      final mac = PlatformProfile.isMacDesktop;
      await _pump(
        tester,
        desktopApp(_details(
          _series,
          cloudPreferences: _WaitingCloudPreferences(),
        )),
        const Size(1440, 1000),
      );
      expect(find.byTooltip('Sources'), mac ? findsWidgets : findsNothing);
      await tester.tap(find.text('Chapter 1-1'));
      await settle(tester);
      expect(
        find.text('Checking connected libraries and playable sources…'),
        mac ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Finding sources for Harbour Lights S01E01…'),
        mac ? findsNothing : findsOneWidget,
      );
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('on macOS the button on an episode lists its sources',
        (tester) async {
      await _pump(
        tester,
        desktopApp(_details(
          _series,
          cloudPreferences: _WaitingCloudPreferences(),
        )),
        const Size(1440, 1000),
      );
      await tester.tap(find.byTooltip('Sources').at(1));
      await settle(tester);
      expect(
        find.text('Finding sources for Harbour Lights S01E02…'),
        findsOneWidget,
      );
      await unmount(tester);
    }, variant: macOnly);

    testWidgets('no sources leads to a dialog and the providers page',
        (tester) async {
      await _pump(
        tester,
        desktopApp(_details(_movie, results: const [])),
        const Size(1100, 760),
      );
      await tester.tap(find.text('Sources'));
      await settle(tester, 8);
      expect(find.byType(AlertDialog), findsOneWidget);
      expectDesktopLook(tester, 'no sources');
      await tester.tap(find.text('Configure Sources'));
      await settle(tester, 8);
      expect(find.text('Source Providers'), findsOneWidget);
      expectDesktopLook(tester, 'providers');
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('season tabs switch the episodes', (tester) async {
      await _pump(
        tester,
        desktopApp(_details(_series)),
        const Size(1440, 1000),
      );
      expect(find.text('Chapter 1-1'), findsOneWidget);
      await tester.tap(find.text('Season 2'));
      await settle(tester);
      expect(find.text('Chapter 1-1'), findsNothing);
      expect(find.text('Chapter 2-1'), findsOneWidget);
      expectDesktopLook(tester, 'season 2');
      await unmount(tester);
    }, variant: const DesktopVariant());

    testWidgets('the keyboard reaches everything with one ring at a time',
        (tester) async {
      await _pump(
        tester,
        desktopApp(_details(_series)),
        const Size(1440, 1000),
      );
      // Back, two buttons, three seasons, then the episodes; on macOS each
      // episode is followed by its Sources button.
      final reached = <String>{};
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await settle(tester, 3);
        expect(_rings(tester), hasLength(1), reason: 'stop ${i + 1}');
        for (final (name, finder) in [
          ('Back', find.byTooltip('Back')),
          ('Library', _button('Add to Library')),
          ('Season 3', find.text('Season 3')),
          ('Episode', find.text('Chapter 1-1')),
        ]) {
          final focused = FocusManager.instance.primaryFocus!.context!;
          if (_focusIn(finder) ||
              find
                  .descendant(
                    of: find.byElementPredicate((e) => e == focused),
                    matching: finder,
                  )
                  .evaluate()
                  .isNotEmpty) {
            reached.add(name);
          }
        }
      }
      expect(reached, {'Back', 'Library', 'Season 3', 'Episode'});
      await unmount(tester);
    }, variant: const DesktopVariant());

    for (final window in const [Size(1440, 900), Size(860, 900), Size(600, 760)]) {
      testWidgets(
          'every stop of the keyboard shows in a ${window.width.toInt()} px '
          'window', (tester) async {
        for (final item in [_movie, _series]) {
          await _pump(
            tester,
            desktopApp(_details(item, results: _results, pinned: true)),
            window,
          );
          expect(find.textContaining('Pinned release'), findsWidgets);
          expect(await _tabThrough(tester, item.title), greaterThan(5));
          expectDesktopLook(tester, item.title);
          await unmount(tester);
        }
        await _pump(
          tester,
          desktopApp(_details(_movie, results: _results)),
          window,
        );
        await tester.tap(
          find.text(window.width >= 900 ? 'Sources' : 'Find Sources'),
        );
        await settle(tester, 8);
        // Sorting, filters, and a row and a pin for each source.
        expect(await _tabThrough(tester, 'source list'), greaterThan(12));
        await unmount(tester);
      }, skip: legacyFlutter, variant: const DesktopVariant());
    }

    for (final window in const [Size(1440, 900), Size(760, 700), Size(600, 760)]) {
      testWidgets('the source list in a ${window.width.toInt()} px window',
          (tester) async {
        await _pump(
          tester,
          desktopApp(_details(_movie, results: _results)),
          window,
        );
        await tester.tap(
          find.text(window.width >= 900 ? 'Sources' : 'Find Sources'),
        );
        await settle(tester, 8);
        expect(find.text('Choose source'), findsOneWidget);
        expectDesktopLook(tester, 'sources');
        final quickPlay = find.textContaining('Quick Play');
        expect(quickPlay, findsOneWidget);
        final title = tester.getRect(find.text('Choose source'));
        expect(
          tester.getRect(quickPlay).top < title.bottom + 24,
          window.width >= 680,
          reason: 'a wide list has Quick Play beside its title',
        );

        await tester.tap(find.text('Compatibility'));
        await settle(tester);
        expectDesktopLook(tester, 'sources with a chip on');

        await tester.tap(find.text('Sort'));
        await settle(tester);
        expectDesktopLook(tester, 'sort');
        expect(find.byIcon(Icons.drag_handle), findsNothing);
        await tester.tap(find.text('Cancel'));
        await settle(tester);
        await unmount(tester);
      }, skip: legacyFlutter, variant: const DesktopVariant());
    }
  });

  group('phones, tablets and TVs', () {
    test('are not desktops, whatever their size', () {
      expect(PlatformProfile.isDesktop, isFalse);
      expect(desktopOr('desktop', 'other'), 'other');
      expect(headingWeight, FontWeight.w900);
      expect(labelWeight, FontWeight.w800);
      expect(chipIconColor(selected: true), isNull);

      PlatformProfile.debugDesktopOverride = TargetPlatform.windows;
      addTearDown(() => PlatformProfile.debugDesktopOverride = null);
      expect(PlatformProfile.isDesktop, isTrue);
      expect(PlatformProfile.isWindowsDesktop, isTrue);
      expect(PlatformProfile.isMacDesktop, isFalse);
      PlatformProfile.debugAndroidTvOverride = true;
      addTearDown(() => PlatformProfile.debugAndroidTvOverride = null);
      expect(PlatformProfile.isDesktop, isFalse);
      expect(PlatformProfile.isWindowsDesktop, isFalse);
    });

    testWidgets('an iPad keeps its navigation rail, posters and arrows',
        (tester) async {
      await pumpOrvixShell(tester, size: const Size(1366, 1024));
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(DesktopSidebar), findsNothing);
      expect(find.byType(DesktopOrvixBrand), findsNothing);
      expect(find.byType(DesktopSectionTitle), findsNothing);
      expect(find.byType(DesktopFocusRing), findsNothing);
      await unmountOrvixShell(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('an iPad keeps its Details page', (tester) async {
      setWindow(tester, const Size(1366, 1024));
      await tester.pumpWidget(MaterialApp(
        theme: shellTheme(),
        home: _details(_series),
      ));
      await settle(tester);
      expect(find.byType(DesktopHero), findsNothing);
      expect(find.byType(DesktopMetaLine), findsNothing);
      expect(find.text('Choose an episode below'), findsOneWidget);
      await unmount(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}
