import 'dart:async';

import 'package:flutter/material.dart';
import 'package:simple_icons/simple_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import 'desktop/desktop_brand.dart';
import 'desktop/desktop_sidebar.dart';
import 'desktop/desktop_style.dart';
import 'models/media_item.dart';
import 'screens/account_screen.dart';
import 'screens/details_screen.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/media_library_screen.dart';
import 'screens/search_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/sources_screen.dart';
import 'screens/supporters_screen.dart';
import 'screens/watch_party_screen.dart';
import 'services/app_update_service.dart';
import 'services/catalog_service.dart';
import 'services/cloud_preferences_service.dart';
import 'services/local_torrent_service.dart';
import 'services/media_state_service.dart';
import 'services/orvix_account_service.dart';
import 'services/pikpak_service.dart';
import 'services/pikpak_transfer_service.dart';
import 'services/playback_service.dart';
import 'services/platform_profile.dart';
import 'services/source_provider_service.dart';
import 'services/torbox_service.dart';
import 'services/watch_party/watch_party_feature.dart';
import 'tv/tv_focus.dart';
import 'tv/tv_shell.dart';
import 'tv/tv_theme.dart';
import 'tv/tv_widgets.dart';
import 'widgets/orvix_update_gate.dart';
import 'widgets/watch_party_entry.dart';

class OrvixApp extends StatefulWidget {
  const OrvixApp({super.key});

  @override
  State<OrvixApp> createState() => _OrvixAppState();
}

class _OrvixAppState extends State<OrvixApp>
    with WidgetsBindingObserver {
  late final CatalogService _catalog;
  late final PikPakService _pikpak;
  late final PikPakTransferService _transfer;
  late final SourceProviderService _sources;
  late final TorBoxService _torbox;
  late final CloudPreferencesService _cloudPreferences;
  late final PlaybackService _playback;
  late final MediaStateService _mediaState;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _catalog = CatalogService();
    _pikpak = PikPakService();
    _transfer = PikPakTransferService();
    _sources = SourceProviderService();
    _torbox = TorBoxService();
    _cloudPreferences = CloudPreferencesService();
    _playback = PlaybackService();
    _mediaState = MediaStateService();
    unawaited(_mediaState.warm());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      unawaited(LocalTorrentService.instance.dispose());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _catalog.dispose();
    _pikpak.dispose();
    _transfer.dispose();
    _sources.dispose();
    _torbox.dispose();
    LocalTorrentService.instance.dispose();
    _playback.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFFB9FF45),
      brightness: Brightness.dark,
      surface: const Color(0xFF0B0F0C),
    ).copyWith(
      primary: const Color(0xFFB9FF45),
      onPrimary: Colors.black,
      primaryContainer: const Color(0xFF263B18),
      onPrimaryContainer: const Color(0xFFE9FFD0),
      secondary: const Color(0xFF9FEA3A),
      onSecondary: Colors.black,
    );

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Orvix',
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: colorScheme,
        scaffoldBackgroundColor: const Color(0xFF050806),
        canvasColor: const Color(0xFF070A08),
        dividerColor: const Color(0xFF1B2A1C),
        cardTheme: CardThemeData(
          color: const Color(0xFF0D120E),
          elevation: 0,
          margin: EdgeInsets.zero,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        ),
        focusColor: const Color(0x66CBFF75),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
            textStyle: const TextStyle(
                fontWeight: FontWeight.w900, letterSpacing: .15),
            backgroundColor: const Color(0xFFB9FF45),
            foregroundColor: const Color(0xFF081006),
            elevation: 0,
          ).copyWith(
            side: WidgetStateProperty.resolveWith<BorderSide?>((states) {
              if (states.contains(WidgetState.focused)) {
                return const BorderSide(color: Colors.white, width: 3);
              }
              return BorderSide.none;
            }),
            elevation: const WidgetStatePropertyAll(0),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFFCBFF75),
            side: const BorderSide(color: Color(0xFF426B2E)),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            textStyle: const TextStyle(fontWeight: FontWeight.w800),
          ).copyWith(
            backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
              if (states.contains(WidgetState.focused)) {
                return const Color(0xFF213A1E);
              }
              return Colors.transparent;
            }),
            side: WidgetStateProperty.resolveWith<BorderSide?>((states) {
              if (states.contains(WidgetState.focused)) {
                return const BorderSide(color: Colors.white, width: 3);
              }
              return const BorderSide(color: Color(0xFF426B2E));
            }),
            elevation: WidgetStateProperty.resolveWith<double?>((states) {
              return states.contains(WidgetState.focused) ? 7 : 0;
            }),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF0F1510),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFF263627)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
          ),
        ),
        navigationRailTheme: const NavigationRailThemeData(
          backgroundColor: Color(0xFF070A08),
          indicatorColor: Color(0xFF263B18),
          selectedIconTheme: IconThemeData(
            color: Color(0xFFB9FF45),
            size: 25,
          ),
          unselectedIconTheme: IconThemeData(
            color: Color(0xFF8D9790),
            size: 23,
          ),
          selectedLabelTextStyle: TextStyle(
            color: Color(0xFFEAF5DF),
            fontWeight: FontWeight.w800,
          ),
          unselectedLabelTextStyle: TextStyle(
            color: Color(0xFF8D9790),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      builder: PlatformProfile.isDesktop
          ? (_, child) => Theme(data: orvixDesktopTheme(), child: child!)
          : null,
      home: OrvixUpdateGate(
        child: _OrvixShell(
          catalog: _catalog,
          pikpak: _pikpak,
          transfer: _transfer,
          sources: _sources,
          torbox: _torbox,
          cloudPreferences: _cloudPreferences,
          playback: _playback,
          mediaState: _mediaState,
        ),
      ),
    );
  }
}

/// The Material theme of the Windows and macOS apps.
///
/// Every surface role is set by hand. Roles derived from a lime seed colour
/// are green-tinted greys, and Material 3 mixes a surface tint into raised
/// surfaces; both lift black to a faded grey-green. Buttons, chips and tabs
/// are filled shapes with low corners and no outline. The pointer lightens
/// them, and keyboard focus draws one lime ring around them.
ThemeData orvixDesktopTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: DesktopColors.primary,
    onPrimary: DesktopColors.onPrimary,
    primaryContainer: DesktopColors.control,
    onPrimaryContainer: DesktopColors.primary,
    secondary: DesktopColors.primary,
    onSecondary: DesktopColors.onPrimary,
    secondaryContainer: DesktopColors.control,
    onSecondaryContainer: DesktopColors.text,
    tertiary: DesktopColors.text,
    onTertiary: DesktopColors.onPrimary,
    tertiaryContainer: DesktopColors.control,
    onTertiaryContainer: DesktopColors.text,
    error: DesktopColors.danger,
    onError: DesktopColors.onPrimary,
    errorContainer: DesktopColors.control,
    onErrorContainer: DesktopColors.danger,
    surface: DesktopColors.background,
    onSurface: DesktopColors.text,
    onSurfaceVariant: DesktopColors.textMuted,
    surfaceDim: DesktopColors.background,
    surfaceBright: DesktopColors.control,
    surfaceContainerLowest: DesktopColors.background,
    surfaceContainerLow: DesktopColors.surface,
    surfaceContainer: DesktopColors.card,
    surfaceContainerHigh: DesktopColors.card,
    surfaceContainerHighest: DesktopColors.control,
    surfaceTint: Colors.transparent,
    outline: Color(0xFF3A3A3A),
    outlineVariant: DesktopColors.border,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: DesktopColors.text,
    onInverseSurface: DesktopColors.onPrimary,
    inversePrimary: DesktopColors.onPrimary,
  );
  final controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(DesktopMetrics.controlRadius),
  );
  final panelShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(DesktopMetrics.panelRadius),
    side: const BorderSide(color: DesktopColors.controlHover),
  );
  // Material swaps in a component's text style whole instead of merging it, so
  // each one starts from the theme's own style to keep the system font.
  final face = ThemeData(colorScheme: scheme).textTheme.bodyMedium!;

  final focusBorder = WidgetStateProperty.resolveWith<BorderSide?>((states) =>
      states.contains(WidgetState.focused)
          ? DesktopStyle.focusSide
          : BorderSide.none);

  WidgetStateProperty<Color?> byState(
    Color? rest, {
    required Color? hover,
    required Color? disabled,
  }) =>
      WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return disabled;
        return states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.pressed)
            ? hover
            : rest;
      });

  ButtonStyle button({
    required Color rest,
    required Color hover,
    required Color content,
    required EdgeInsets padding,
    FontWeight weight = FontWeight.w600,
  }) {
    final foreground = WidgetStateProperty.resolveWith<Color?>((states) =>
        states.contains(WidgetState.disabled) ? DesktopColors.textDim : content);
    return ButtonStyle(
      backgroundColor: byState(
        rest,
        hover: hover,
        disabled: rest == Colors.transparent ? rest : DesktopColors.card,
      ),
      foregroundColor: foreground,
      iconColor: foreground,
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(0),
      side: focusBorder,
      shape: WidgetStatePropertyAll(controlShape),
      padding: WidgetStatePropertyAll(padding),
      textStyle: WidgetStatePropertyAll(
        face.copyWith(fontSize: 14, fontWeight: weight, letterSpacing: -.05),
      ),
    );
  }

  final chipLabel = face.merge(DesktopText.caption).copyWith(
        color: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? DesktopColors.onPrimary
                : DesktopColors.text),
      );

  OutlineInputBorder field(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(DesktopMetrics.controlRadius),
        borderSide: BorderSide(color: color, width: width),
      );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: DesktopColors.background,
    // The fill of dropdown menus and of a row being dragged.
    canvasColor: DesktopColors.control,
    dividerColor: DesktopColors.border,
    focusColor: const Color(0x1FFFFFFF),
    hoverColor: const Color(0x0FFFFFFF),
    highlightColor: const Color(0x14FFFFFF),
    splashColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    adaptations: const [_DesktopSwitchAdaptation()],
    textTheme: const TextTheme(
      headlineMedium: TextStyle(letterSpacing: -.6),
      headlineSmall: TextStyle(letterSpacing: -.4),
      titleLarge: TextStyle(letterSpacing: -.3),
    ),
    dividerTheme: const DividerThemeData(color: DesktopColors.border),
    cardTheme: CardThemeData(
      color: DesktopColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DesktopMetrics.panelRadius),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: DesktopColors.card,
      surfaceTintColor: Colors.transparent,
      barrierColor: const Color(0xB8000000),
      elevation: 0,
      shape: panelShape,
      titleTextStyle: face.merge(DesktopText.section),
      contentTextStyle: face.merge(DesktopText.body).copyWith(fontSize: 14),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: DesktopColors.card,
      modalBackgroundColor: DesktopColors.card,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: Color(0xB8000000),
      elevation: 0,
      modalElevation: 0,
      dragHandleColor: Color(0xFF3A3A3A),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(DesktopMetrics.panelRadius),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: DesktopColors.card,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.black,
      elevation: 0,
      shape: panelShape,
      textStyle: face.merge(DesktopText.label),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: DesktopColors.control,
      contentTextStyle: face.copyWith(fontSize: 14, color: DesktopColors.text),
      actionTextColor: DesktopColors.primary,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: controlShape,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: DesktopColors.controlHover,
        borderRadius: BorderRadius.circular(6),
      ),
      textStyle: face.merge(DesktopText.caption).copyWith(
            color: DesktopColors.text,
          ),
      waitDuration: const Duration(milliseconds: 350),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: button(
        rest: DesktopColors.primary,
        hover: DesktopColors.primaryHover,
        content: DesktopColors.onPrimary,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        weight: FontWeight.w700,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: button(
        rest: DesktopColors.control,
        hover: DesktopColors.controlHover,
        content: DesktopColors.text,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: button(
        rest: DesktopColors.control,
        hover: DesktopColors.controlHover,
        content: DesktopColors.text,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: button(
        rest: Colors.transparent,
        hover: DesktopColors.control,
        content: DesktopColors.text,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        overlayColor: const WidgetStatePropertyAll(Color(0x14FFFFFF)),
        side: focusBorder,
        shape: WidgetStatePropertyAll(controlShape),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? DesktopColors.primary
                : DesktopColors.control),
        foregroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? DesktopColors.onPrimary
                : DesktopColors.text),
        overlayColor: WidgetStateProperty.resolveWith((states) {
          final onLime = states.contains(WidgetState.selected);
          if (states.contains(WidgetState.focused)) {
            return onLime ? const Color(0x47FFFFFF) : const Color(0x33B9FF45);
          }
          return onLime ? Colors.transparent : const Color(0x14FFFFFF);
        }),
        side: const WidgetStatePropertyAll(BorderSide.none),
        shape: WidgetStatePropertyAll(controlShape),
        textStyle: WidgetStatePropertyAll(
          face.copyWith(fontSize: 13.5, fontWeight: FontWeight.w600),
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: DesktopColors.control,
      selectedColor: DesktopColors.primary,
      disabledColor: DesktopColors.card,
      surfaceTintColor: Colors.transparent,
      side: WidgetStateBorderSide.resolveWith(focusBorder.resolve),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      labelStyle: chipLabel,
      secondaryLabelStyle: chipLabel,
      checkmarkColor: DesktopColors.onPrimary,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: DesktopColors.textMuted,
      selectedColor: DesktopColors.primary,
      shape: controlShape,
    ),
    expansionTileTheme: const ExpansionTileThemeData(
      iconColor: DesktopColors.primary,
      collapsedIconColor: DesktopColors.textMuted,
      textColor: DesktopColors.text,
      collapsedTextColor: DesktopColors.text,
      shape: Border(),
      collapsedShape: Border(),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected)
              ? DesktopColors.onPrimary
              : DesktopColors.textMuted),
      trackColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected)
              ? DesktopColors.primary
              : const Color(0xFF2E2E2E)),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    sliderTheme: const SliderThemeData(
      inactiveTrackColor: Color(0x3DFFFFFF),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: DesktopColors.primary,
      linearTrackColor: Color(0xFF2E2E2E),
      circularTrackColor: Colors.transparent,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(8),
      radius: const Radius.circular(4),
      crossAxisMargin: 3,
      thumbColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.dragged)
              ? const Color(0xFF6A6A6A)
              : const Color(0xFF3A3A3A)),
    ),
    tabBarTheme: TabBarThemeData(
      indicatorColor: DesktopColors.primary,
      dividerColor: DesktopColors.border,
      labelColor: DesktopColors.text,
      unselectedLabelColor: DesktopColors.textMuted,
      labelStyle: face.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
      unselectedLabelStyle:
          face.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: DesktopColors.background,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      indicatorColor: DesktopColors.control,
      indicatorShape: controlShape,
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
            size: 23,
            color: states.contains(WidgetState.selected)
                ? DesktopColors.primary
                : DesktopColors.textMuted,
          )),
      labelTextStyle: WidgetStateProperty.resolveWith((states) =>
          face.merge(DesktopText.caption).copyWith(
                color: states.contains(WidgetState.selected)
                    ? DesktopColors.text
                    : DesktopColors.textMuted,
              )),
    ),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: DesktopColors.primary,
      selectionColor: Color(0xFF4A4A4A),
      selectionHandleColor: DesktopColors.primary,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: DesktopColors.card,
      hoverColor: const Color(0x0AFFFFFF),
      hintStyle: const TextStyle(color: DesktopColors.textDim),
      labelStyle: const TextStyle(color: DesktopColors.textMuted),
      floatingLabelStyle: const TextStyle(color: DesktopColors.textMuted),
      prefixIconColor: DesktopColors.textMuted,
      suffixIconColor: DesktopColors.textMuted,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: field(const Color(0xFF262626)),
      enabledBorder: field(const Color(0xFF262626)),
      disabledBorder: field(DesktopColors.border),
      focusedBorder: field(DesktopColors.primary, 1.5),
    ),
  );
}

/// Keeps the theme's lime switches on macOS, where Material would otherwise
/// fall back to the system green.
class _DesktopSwitchAdaptation extends Adaptation<SwitchThemeData> {
  const _DesktopSwitchAdaptation();

  @override
  SwitchThemeData adapt(ThemeData theme, SwitchThemeData defaultValue) =>
      defaultValue;
}

/// Builds the app shell with injected services, for widget tests.
@visibleForTesting
Widget debugBuildOrvixShell({
  required CatalogService catalog,
  required PikPakService pikpak,
  required PikPakTransferService transfer,
  required SourceProviderService sources,
  required TorBoxService torbox,
  required CloudPreferencesService cloudPreferences,
  required PlaybackService playback,
  required MediaStateService mediaState,
}) =>
    _OrvixShell(
      catalog: catalog,
      pikpak: pikpak,
      transfer: transfer,
      sources: sources,
      torbox: torbox,
      cloudPreferences: cloudPreferences,
      playback: playback,
      mediaState: mediaState,
    );

class _OrvixShell extends StatefulWidget {
  const _OrvixShell({
    required this.catalog,
    required this.pikpak,
    required this.transfer,
    required this.sources,
    required this.torbox,
    required this.cloudPreferences,
    required this.playback,
    required this.mediaState,
  });

  final CatalogService catalog;
  final PikPakService pikpak;
  final PikPakTransferService transfer;
  final SourceProviderService sources;
  final TorBoxService torbox;
  final CloudPreferencesService cloudPreferences;
  final PlaybackService playback;
  final MediaStateService mediaState;

  @override
  State<_OrvixShell> createState() => _OrvixShellState();
}

class _OrvixShellState extends State<_OrvixShell> {
  int _index = 0;
  int _authRevision = 0;
  int _libraryRevision = 0;

  /// Watch Party's destination. It exists only in builds made with
  /// ORVIX_WATCH_PARTY=true; without it the navigation is unchanged.
  static const _watchPartyIndex = 9;
  bool get _watchParty => WatchPartyFeature.enabled;

  /// Desktop and phone build the Watch Party hub on first use, like the TV
  /// shell builds every destination, so nothing of it runs before then.
  bool _watchPartyVisited = false;

  /// For leading into Watch Party from elsewhere on Android TV. Only set in
  /// builds with Watch Party.
  final _tvShellKey = GlobalKey<TvShellState>();

  /// The destinations' indexes in navigation order. Watch Party, built in,
  /// follows Sources: it is one of the places to watch from, not a setting.
  List<int> get _navOrder => _watchParty
      ? const [0, 1, 2, 3, 4, _watchPartyIndex, 5, 6, 7, 8]
      : const [0, 1, 2, 3, 4, 5, 6, 7, 8];

  void _refreshAfterAccountChange() {
    if (!mounted) return;
    setState(() {
      _authRevision++;
      _libraryRevision++;
    });
  }

  Future<void> _openMedia(MediaItem item) async {
    final warmItem = widget.catalog.peekDetails(item) ?? item;
    unawaited(widget.catalog.prefetchDetails(item));

    EpisodeItem? warmEpisode;
    if (warmItem.kind == MediaKind.series && warmItem.episodes.isNotEmpty) {
      final ordered = [...warmItem.episodes]
        ..sort((a, b) {
          final bySeason = a.season.compareTo(b.season);
          return bySeason != 0 ? bySeason : a.episode.compareTo(b.episode);
        });
      warmEpisode = ordered.first;
    }
    if (warmItem.kind == MediaKind.movie || warmEpisode != null) {
      unawaited(widget.sources.prefetch(warmItem, episode: warmEpisode));
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DetailsScreen(
          item: warmItem,
          catalog: widget.catalog,
          pikpak: widget.pikpak,
          transfer: widget.transfer,
          sources: widget.sources,
          torbox: widget.torbox,
          cloudPreferences: widget.cloudPreferences,
          playback: widget.playback,
          mediaState: widget.mediaState,
        ),
      ),
    );
    try {
      await OrvixAccountService.pushLocalStateIfSignedIn();
    } catch (_) {}
    if (mounted) setState(() => _libraryRevision++);
  }

  Future<void> _resumeContinueWatching(ContinueWatchingEntry entry) async {
    final rich = await widget.catalog.details(entry.item) ?? entry.item;
    if (!mounted) return;

    final key = GlobalKey<_ContinueResumeHostState>();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _ContinueResumeHost(
          key: key,
          item: rich,
          episode: entry.episode,
          catalog: widget.catalog,
          pikpak: widget.pikpak,
          transfer: widget.transfer,
          sources: widget.sources,
          torbox: widget.torbox,
          cloudPreferences: widget.cloudPreferences,
          playback: widget.playback,
          mediaState: widget.mediaState,
        ),
      ),
    );
    if (mounted) setState(() => _libraryRevision++);
  }

  void _selectDestination(int value) {
    setState(() {
      _index = value;
      if (value == _watchPartyIndex) _watchPartyVisited = true;
    });
    OrvixAccountService.pushLocalStateIfSignedIn().catchError((_) {});
  }

  /// Shows destination [index], from a control rather than the navigation.
  /// On Android TV focus moves into it, as OK on its menu entry does.
  void _showDestination(int index) {
    final tvShell = _tvShellKey.currentState;
    if (PlatformProfile.isAndroidTv && tvShell != null) {
      tvShell.select(_navOrder.indexOf(index));
    } else {
      _selectDestination(index);
    }
  }

  /// From the room indicators and the Settings entry.
  void _openWatchParty() => _showDestination(_watchPartyIndex);

  Widget _watchPartyHub() => WatchPartyScreen(
        embedded: true,
        onOpenMedia: _openMedia,
        onOpenAccount: () => _showDestination(6),
      );

  Future<void> _showCompactMoreMenu() async {
    final watchParty = _watchParty;
    final value = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: desktopOr(DesktopColors.card, const Color(0xFF0D120E)),
      showDragHandle: true,
      // With Watch Party the menu is taller than a bottom sheet's default
      // share of a small phone: let it size to its rows and scroll.
      isScrollControlled: watchParty,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
          child: _scrollIf(
            watchParty,
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (watchParty)
                  WatchPartyMoreTile(
                    onTap: () => Navigator.pop(sheetContext, _watchPartyIndex),
                  ),
                ListTile(
                  leading: const Icon(Icons.cloud_rounded),
                  title: const Text('Clouds'),
                  onTap: () => Navigator.pop(sheetContext, 3),
                ),
                ListTile(
                  leading: const Icon(Icons.settings_rounded),
                  title: const Text('Settings'),
                  onTap: () => Navigator.pop(sheetContext, 5),
                ),
                ListTile(
                  leading: const Icon(Icons.person_rounded),
                  title: const Text('Account'),
                  onTap: () => Navigator.pop(sheetContext, 6),
                ),
                ListTile(
                  leading: const Icon(Icons.favorite_rounded),
                  title: const Text('Support'),
                  onTap: () => Navigator.pop(sheetContext, 7),
                ),
                ListTile(
                  leading: const Icon(Icons.info_rounded),
                  title: const Text('About'),
                  onTap: () => Navigator.pop(sheetContext, 8),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (value != null) _selectDestination(value);
  }

  static Widget _scrollIf(bool scroll, Widget child) =>
      scroll ? SingleChildScrollView(primary: false, child: child) : child;

  int get _compactNavigationIndex {
    switch (_index) {
      case 0:
        return 0;
      case 1:
        return 1;
      case 2:
        return 2;
      case 4:
        return 3;
      default:
        return 4;
    }
  }

  /// The Windows and macOS sidebar, in the order of the destination screens.
  static const _desktopDestinations = <DesktopDestination>[
    DesktopDestination(
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      label: 'Home',
    ),
    DesktopDestination(
      icon: Icons.search_rounded,
      selectedIcon: Icons.search_rounded,
      label: 'Search',
    ),
    DesktopDestination(
      icon: Icons.video_library_outlined,
      selectedIcon: Icons.video_library_rounded,
      label: 'Library',
    ),
    DesktopDestination(
      icon: Icons.cloud_outlined,
      selectedIcon: Icons.cloud_rounded,
      label: 'Clouds',
    ),
    DesktopDestination(
      icon: Icons.extension_outlined,
      selectedIcon: Icons.extension_rounded,
      label: 'Sources',
    ),
    DesktopDestination(
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings_rounded,
      label: 'Settings',
    ),
    DesktopDestination(
      icon: Icons.account_circle_outlined,
      selectedIcon: Icons.account_circle_rounded,
      label: 'Account',
    ),
    DesktopDestination(
      icon: Icons.favorite_border_rounded,
      selectedIcon: Icons.favorite_rounded,
      label: 'Support',
    ),
    DesktopDestination(
      icon: Icons.info_outline_rounded,
      selectedIcon: Icons.info_rounded,
      label: 'About',
    ),
  ];

  static const _desktopWatchParty = DesktopDestination(
    icon: Icons.groups_outlined,
    selectedIcon: Icons.groups_rounded,
    label: 'Watch Party',
  );

  /// Tablet navigation rail, in the order of the destination screens.
  static const _railDestinations = <NavigationRailDestination>[
    NavigationRailDestination(
      icon: Icon(Icons.home_outlined),
      selectedIcon: Icon(Icons.home_rounded),
      label: Text('Home'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.search_rounded),
      selectedIcon: Icon(Icons.manage_search_rounded),
      label: Text('Search'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.video_library_outlined),
      selectedIcon: Icon(Icons.video_library_rounded),
      label: Text('Library'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.cloud_outlined),
      selectedIcon: Icon(Icons.cloud_rounded),
      label: Text('Clouds'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.hub_outlined),
      selectedIcon: Icon(Icons.hub_rounded),
      label: Text('Sources'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.settings_outlined),
      selectedIcon: Icon(Icons.settings_rounded),
      label: Text('Settings'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.person_outline_rounded),
      selectedIcon: Icon(Icons.person_rounded),
      label: Text('Account'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.favorite_border_rounded),
      selectedIcon: Icon(Icons.favorite_rounded),
      label: Text('Support'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.info_outline_rounded),
      selectedIcon: Icon(Icons.info_rounded),
      label: Text('About'),
    ),
  ];

  static const _railWatchParty = NavigationRailDestination(
    icon: Icon(Icons.groups_outlined),
    selectedIcon: Icon(Icons.groups_rounded),
    label: Text('Watch Party'),
  );

  /// Android TV navigation. One outlined icon family at one weight; the
  /// selected destination changes colour, not glyph, so the icons do not
  /// jump between filled and outlined shapes.
  static const _tvDestinations = <TvDestination>[
    TvDestination(
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_outlined,
      label: 'Home',
    ),
    TvDestination(
      icon: Icons.search_rounded,
      selectedIcon: Icons.search_rounded,
      label: 'Search',
    ),
    TvDestination(
      icon: Icons.bookmarks_outlined,
      selectedIcon: Icons.bookmarks_outlined,
      label: 'Library',
    ),
    TvDestination(
      icon: Icons.cloud_outlined,
      selectedIcon: Icons.cloud_outlined,
      label: 'Clouds',
    ),
    TvDestination(
      icon: Icons.extension_outlined,
      selectedIcon: Icons.extension_outlined,
      label: 'Sources',
    ),
    TvDestination(
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings_outlined,
      label: 'Settings',
    ),
    TvDestination(
      icon: Icons.account_circle_outlined,
      selectedIcon: Icons.account_circle_outlined,
      label: 'Account',
    ),
    TvDestination(
      icon: Icons.favorite_border_rounded,
      selectedIcon: Icons.favorite_border_rounded,
      label: 'Support',
    ),
    TvDestination(
      icon: Icons.info_outline_rounded,
      selectedIcon: Icons.info_outline_rounded,
      label: 'About',
    ),
  ];

  /// Settings, Account, Support and About sit below a divider.
  static const _tvSecondaryStart = 5;

  /// The TV menu with Watch Party after Sources, for builds that have it.
  static final _tvDestinationsWithWatchParty = <TvDestination>[
    ..._tvDestinations.take(_tvSecondaryStart),
    const TvDestination(
      icon: Icons.groups_outlined,
      selectedIcon: Icons.groups_outlined,
      label: 'Watch Party',
      badge: _tvWatchPartyBadge,
      caption: _tvWatchPartyCaption,
    ),
    ..._tvDestinations.skip(_tvSecondaryStart),
  ];

  static Widget _tvWatchPartyBadge(bool focused) =>
      WatchPartyNavBadge(focused: focused);

  static Widget _tvWatchPartyCaption(bool focused) =>
      WatchPartyNavCaption(focused: focused);

  /// Android TV destinations. Built only once visited (see TvShell), so the
  /// Account QR login only runs while Account is open.
  Widget _tvScreen(int index) {
    switch (index) {
      case 0:
        return HomeScreen(
          catalog: widget.catalog,
          sources: widget.sources,
          mediaState: widget.mediaState,
          onOpen: _openMedia,
          onResume: _resumeContinueWatching,
        );
      case 1:
        return SearchScreen(
          catalog: widget.catalog,
          sources: widget.sources,
          onOpen: _openMedia,
          active: _index == 1,
        );
      case 2:
        return MediaLibraryScreen(
          key: ValueKey('media-library-$_libraryRevision'),
          mediaState: widget.mediaState,
          onOpen: _openMedia,
        );
      case 3:
        // Rebuilt after an Orvix account change, which can bring synced
        // provider credentials; a provider connecting from inside Clouds
        // must not rebuild the screen under the remote.
        return LibraryScreen(
          key: ValueKey(_authRevision),
          pikpak: widget.pikpak,
          transfer: widget.transfer,
          torbox: widget.torbox,
          cloudPreferences: widget.cloudPreferences,
          playback: widget.playback,
          onAuthChanged: () {},
        );
      case 4:
        return SourcesScreen(sources: widget.sources);
      case 5:
        return SettingsScreen(
          onOpenMedia: _openMedia,
          onOpenWatchParty: _watchParty ? _openWatchParty : null,
        );
      case 6:
        return AccountScreen(
          active: _index == 6,
          onAuthChanged: _refreshAfterAccountChange,
        );
      case 7:
        return const SupportersScreen();
      case _watchPartyIndex when _watchParty:
        return _watchPartyHub();
      default:
        return const _AboutScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (PlatformProfile.isAndroidTv) {
      final order = _navOrder;
      final watchParty = _watchParty;
      return TvShell(
        key: watchParty ? _tvShellKey : null,
        destinations:
            watchParty ? _tvDestinationsWithWatchParty : _tvDestinations,
        selectedIndex: order.indexOf(_index),
        onSelected: (position) => _selectDestination(order[position]),
        secondaryStart:
            watchParty ? _tvSecondaryStart + 1 : _tvSecondaryStart,
        // Ten entries need a little less than 40 points each on 960x540.
        fitCompactMenu: watchParty,
        brand: (expanded) => Padding(
          padding: const EdgeInsets.only(left: 20),
          child: _OrvixBrand(
            iconSize: 40,
            fontSize: 21,
            showWordmark: expanded,
          ),
        ),
        screenBuilder: (context, position) => _tvScreen(order[position]),
      );
    }

    final screens = <Widget>[
      HomeScreen(
        // Keep the Home element/state alive when returning from Details.
        // Library revisions still rebuild this shell, but must not remount Home:
        // remounting recreates its Future/ListView and jumps the user to the top.
        catalog: widget.catalog,
        sources: widget.sources,
        mediaState: widget.mediaState,
        onOpen: _openMedia,
        onResume: _resumeContinueWatching,
      ),
      SearchScreen(
        catalog: widget.catalog,
        sources: widget.sources,
        onOpen: _openMedia,
        active: _index == 1,
      ),
      MediaLibraryScreen(
        key: ValueKey('media-library-$_libraryRevision'),
        mediaState: widget.mediaState,
        onOpen: _openMedia,
      ),
      LibraryScreen(
        key: ValueKey(_authRevision),
        pikpak: widget.pikpak,
        transfer: widget.transfer,
        torbox: widget.torbox,
        cloudPreferences: widget.cloudPreferences,
        playback: widget.playback,
        onAuthChanged: () => setState(() => _authRevision++),
      ),
      SourcesScreen(sources: widget.sources),
      SettingsScreen(
        onOpenMedia: _openMedia,
        onOpenWatchParty: _watchParty ? _openWatchParty : null,
      ),
      AccountScreen(
        key: ValueKey('account-$_authRevision'),
        onAuthChanged: _refreshAfterAccountChange,
      ),
      const SupportersScreen(),
      const _AboutScreen(),
      if (_watchParty)
        _watchPartyVisited ? _watchPartyHub() : const SizedBox.shrink(),
    ];

    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 720;
    final extended = width >= 1180;

    // One IndexedStack that is never re-keyed: every destination keeps its
    // State (Home's loaded catalog and scroll position, Search's query and
    // results) across navigation. Keying it by the selected index used to
    // remount all destinations on every switch, so Home reloaded its catalog.
    Widget body = _DestinationFade(
      index: _index,
      child: IndexedStack(index: _index, children: screens),
    );

    if (compact) {
      final navigationBar = NavigationBar(
        selectedIndex: _compactNavigationIndex,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: (value) {
          switch (value) {
            case 0:
              _selectDestination(0);
              break;
            case 1:
              _selectDestination(1);
              break;
            case 2:
              _selectDestination(2);
              break;
            case 3:
              _selectDestination(4);
              break;
            default:
              _showCompactMoreMenu();
          }
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.search_rounded),
            selectedIcon: Icon(Icons.manage_search_rounded),
            label: 'Search',
          ),
          NavigationDestination(
            icon: Icon(Icons.video_library_outlined),
            selectedIcon: Icon(Icons.video_library_rounded),
            label: 'Library',
          ),
          NavigationDestination(
            icon: Icon(Icons.hub_outlined),
            selectedIcon: Icon(Icons.hub_rounded),
            label: 'Sources',
          ),
          NavigationDestination(
            icon: Icon(Icons.more_horiz_rounded),
            selectedIcon: Icon(Icons.more_rounded),
            label: 'More',
          ),
        ],
      );
      return Scaffold(
        body: SafeArea(child: body),
        bottomNavigationBar: _watchParty
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  WatchPartyRoomBar(
                    onOpen: _openWatchParty,
                    hidden: _index == _watchPartyIndex,
                  ),
                  navigationBar,
                ],
              )
            : navigationBar,
      );
    }

    final watchParty = _watchParty;
    final order = _navOrder;
    if (PlatformProfile.isDesktop) {
      return Scaffold(
        body: Row(
          children: [
            DesktopSidebar(
              destinations: [
                ..._desktopDestinations.take(5),
                if (watchParty) _desktopWatchParty,
                ..._desktopDestinations.skip(5),
              ],
              secondaryStart: watchParty ? 6 : 5,
              selectedIndex: order.indexOf(_index),
              onSelected: (position) => _selectDestination(order[position]),
              extended: extended,
              footer: watchParty
                  ? WatchPartyRailIndicator(
                      extended: extended,
                      onOpen: _openWatchParty,
                      hidden: _index == _watchPartyIndex,
                    )
                  : null,
            ),
            Expanded(child: body),
          ],
        ),
      );
    }

    final railDestinations = <NavigationRailDestination>[
      ..._railDestinations.take(5),
      if (watchParty) _railWatchParty,
      ..._railDestinations.skip(5),
    ];
    Widget rail = NavigationRail(
      selectedIndex: watchParty ? order.indexOf(_index) : _index,
      onDestinationSelected: watchParty
          ? (position) => _selectDestination(order[position])
          : _selectDestination,
      extended: extended,
      minWidth: 86,
      minExtendedWidth: 226,
      groupAlignment: -0.72,
      leading: Padding(
        padding: const EdgeInsets.fromLTRB(7, 18, 7, 28),
        child: _OrvixBrand(
          iconSize: 72,
          fontSize: 20,
          showWordmark: extended,
        ),
      ),
      destinations: railDestinations,
    );
    // With Watch Party: ten destinations scroll on short windows, and the
    // room indicator stays at the foot of the rail.
    if (watchParty) {
      rail = _RailWithFooter(
        rail: rail,
        footer: WatchPartyRailIndicator(
          extended: extended,
          onOpen: _openWatchParty,
          hidden: _index == _watchPartyIndex,
        ),
      );
    }

    return Scaffold(
      body: Row(
        children: [
          Container(
            decoration: const BoxDecoration(
              border: Border(right: BorderSide(color: Color(0xFF18251A))),
            ),
            child: rail,
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// Short fade-in when the selected destination changes. It animates opacity
/// only and never changes the child's identity, so no destination remounts.
class _DestinationFade extends StatefulWidget {
  const _DestinationFade({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<_DestinationFade> createState() => _DestinationFadeState();
}

class _DestinationFadeState extends State<_DestinationFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );
  late final Animation<double> _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
  );

  @override
  void didUpdateWidget(covariant _DestinationFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(opacity: _opacity, child: widget.child);
  }
}

class _ContinueResumeHost extends StatefulWidget {
  const _ContinueResumeHost({
    super.key,
    required this.item,
    required this.episode,
    required this.catalog,
    required this.pikpak,
    required this.transfer,
    required this.sources,
    required this.torbox,
    required this.cloudPreferences,
    required this.playback,
    required this.mediaState,
  });
  final MediaItem item;
  final EpisodeItem? episode;
  final CatalogService catalog;
  final PikPakService pikpak;
  final PikPakTransferService transfer;
  final SourceProviderService sources;
  final TorBoxService torbox;
  final CloudPreferencesService cloudPreferences;
  final PlaybackService playback;
  final MediaStateService mediaState;
  @override State<_ContinueResumeHost> createState() => _ContinueResumeHostState();
}

class _ContinueResumeHostState extends State<_ContinueResumeHost> {
  final _detailsKey = GlobalKey<DetailsScreenState>();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _detailsKey.currentState?.resumeContinueWatching(widget.item, widget.episode);
      if (mounted) Navigator.of(context).pop();
    });
  }
  @override
  Widget build(BuildContext context) => DetailsScreen(
    key: _detailsKey,
    item: widget.item,
    catalog: widget.catalog,
    pikpak: widget.pikpak,
    transfer: widget.transfer,
    sources: widget.sources,
    torbox: widget.torbox,
    cloudPreferences: widget.cloudPreferences,
    playback: widget.playback,
    mediaState: widget.mediaState,
  );
}


/// The tablet rail in builds with Watch Party: the destinations scroll when
/// the window is too short for them, and [footer] stays at the rail's foot.
/// It wraps a plain [NavigationRail] because the rail's own options for this
/// are newer than the Flutter the Legacy iOS build uses.
class _RailWithFooter extends StatelessWidget {
  const _RailWithFooter({required this.rail, required this.footer});

  final Widget rail;
  final Widget footer;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      // The rail's own colour, under the footer too.
      color: NavigationRailTheme.of(context).backgroundColor ??
          Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, viewport) => SingleChildScrollView(
                // The page's primary scroll controller belongs to the
                // destination beside the rail.
                primary: false,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: viewport.maxHeight),
                  // As tall as the space when the destinations fit; taller,
                  // and scrolled, when they do not.
                  child: IntrinsicHeight(child: rail),
                ),
              ),
            ),
          ),
          footer,
        ],
      ),
    );
  }
}

class _OrvixBrand extends StatelessWidget {
  const _OrvixBrand({
    required this.iconSize,
    required this.fontSize,
    required this.showWordmark,
  });

  final double iconSize;
  final double fontSize;
  final bool showWordmark;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: iconSize,
          height: iconSize,
          child: Image.asset(
            'assets/branding/orvix_logo.webp',
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, __, ___) => Icon(
              Icons.play_circle_fill_rounded,
              color: Theme.of(context).colorScheme.primary,
              size: iconSize,
            ),
          ),
        ),
        if (showWordmark) ...[
          SizedBox(width: iconSize * .20),
          Text(
            'orvix',
            style: TextStyle(
              color: const Color(0xFFEEFFD3),
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              letterSpacing: -fontSize * .025,
              height: 1,
            ),
          ),
        ],
      ],
    );
  }
}

class _AboutScreen extends StatelessWidget {
  const _AboutScreen();

  static const _features = <(IconData, String)>[
    (Icons.explore_outlined,
        'Rich movie & TV discovery with AIOMetadata/Cinemeta fallback'),
    (Icons.cloud_outlined,
        'Debrid and cloud-service connections, libraries and transfer bridge'),
    (Icons.person_outline_rounded,
        'Optional Orvix account for Library, progress and preference sync'),
    (Icons.hub_outlined, 'User-configured Stremio-compatible source providers'),
    (Icons.hub_rounded,
        'Built-in local BitTorrent/P2P streaming on Windows, Android mobile, Android TV and macOS when no debrid account is connected'),
    (Icons.play_circle_outline_rounded,
        'Dual-engine Android playback: Auto / ExoPlayer / MPV, with libmpv on desktop and shared custom controls'),
    (Icons.subtitles_rounded,
        'OpenSubtitles v3 online subtitle addon with language filtering, sync and appearance controls'),
    (Icons.video_library_outlined,
        'Personal Library, persistent watchlist, and multi-title Continue Watching'),
    (Icons.dashboard_customize_outlined,
        'Customizable Home rows including optional IMDb Top 250 shelves'),
    (Icons.phone_android_outlined,
        'Shared Orvix feature set and branding across Windows, Android mobile, Android TV and macOS'),
  ];

  static Future<void> _open(String url) =>
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

  Widget _buildTv(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        TvMetrics.pageHorizontal,
        TvMetrics.pageTop,
        TvMetrics.pageHorizontal,
        TvMetrics.pageBottom,
      ),
      children: [
        const _OrvixBrand(iconSize: 60, fontSize: 34, showWordmark: true),
        const SizedBox(height: 20),
        FutureBuilder<String>(
          future: AppUpdateService.installedVersion(),
          builder: (context, snapshot) {
            final version = snapshot.data?.trim();
            return Text(
              version == null || version.isEmpty ? 'Orvix' : 'Orvix v$version',
              style: TvText.title,
            );
          },
        ),
        const SizedBox(height: 10),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: const Text(
            'A multi-cloud cinematic media hub built with Flutter. Orvix connects your cloud services, source providers, library and player across desktop, mobile and TV.',
            style: TvText.body,
          ),
        ),
        const SizedBox(height: 22),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            TvButton(
              kind: TvButtonKind.primary,
              icon: Icons.language_rounded,
              label: 'isharalakshan.xyz',
              preferred: true,
              onPressed: () => _open('https://isharalakshan.xyz/orvix/'),
            ),
            TvButton(
              icon: SimpleIcons.mastodon,
              label: 'Mastodon',
              onPressed: () => _open('https://fosstodon.org/@orvix'),
            ),
            TvButton(
              icon: SimpleIcons.lemmy,
              label: 'Lemmy',
              onPressed: () => _open('https://lemmy.ml/c/Orvix'),
            ),
            TvButton(
              icon: SimpleIcons.github,
              label: 'GitHub',
              onPressed: () => _open('https://github.com/ish4ra/Orvix'),
            ),
          ],
        ),
        const SizedBox(height: 30),
        const TvSectionHeader('What Orvix includes'),
        const SizedBox(height: 14),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: TvFocusable(
            semanticLabel: 'What Orvix includes',
            builder: (context, focused) => AnimatedContainer(
              duration: TvMetrics.focusDuration,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: focused ? TvColors.cardFocused : TvColors.surface,
                borderRadius: BorderRadius.circular(TvMetrics.radius),
                border: Border.all(
                  color: focused ? TvColors.primary : TvColors.border,
                  width: focused ? TvMetrics.focusBorder : 1,
                ),
              ),
              child: Column(
                children: [
                  for (final (icon, text) in _features)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Icon(icon, size: 21, color: TvColors.primary),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(
                              text,
                              style: TvText.body.copyWith(
                                  color: const Color(0xFFD5DDD4)),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (PlatformProfile.isAndroidTv) return _buildTv(context);
    return ListView(
      padding: const EdgeInsets.all(34),
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (PlatformProfile.isDesktop)
                const DesktopOrvixBrand(markSize: 52)
              else
                const _OrvixBrand(
                  iconSize: 68,
                  fontSize: 38,
                  showWordmark: true,
                ),
              const SizedBox(height: 26),
              FutureBuilder<String>(
                future: AppUpdateService.installedVersion(),
                builder: (context, snapshot) {
                  final version = snapshot.data?.trim();
                  return Text(
                    version == null || version.isEmpty
                        ? 'Orvix'
                        : 'Orvix v$version',
                    style: Theme.of(context)
                        .textTheme
                        .headlineMedium
                        ?.copyWith(fontWeight: headingWeight),
                  );
                },
              ),
              const SizedBox(height: 12),
              const Text(
                'A multi-cloud cinematic media hub built with Flutter. Orvix connects your cloud services, source providers, library and player across desktop, mobile and TV.',
                style: TextStyle(height: 1.55),
              ),
              const SizedBox(height: 18),
              const _SupportButton(
                icon: Icons.language_rounded,
                label: 'isharalakshan.xyz',
                url: 'https://isharalakshan.xyz/orvix/',
              ),
              const SizedBox(height: 28),
              Text(
                'Community',
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: headingWeight),
              ),
              const SizedBox(height: 8),
              Text(
                'Follow Orvix updates and join the community.',
                style: TextStyle(
                  color: desktopOr(
                    DesktopColors.textMuted,
                    const Color(0xFF9EAAA0),
                  ),
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 16),
              const Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _SupportButton(
                    icon: SimpleIcons.mastodon,
                    label: 'Mastodon',
                    url: 'https://fosstodon.org/@orvix',
                  ),
                  _SupportButton(
                    icon: SimpleIcons.lemmy,
                    label: 'Lemmy',
                    url: 'https://lemmy.ml/c/Orvix',
                  ),
                  _SupportButton(
                    icon: SimpleIcons.github,
                    label: 'GitHub',
                    url: 'https://github.com/ish4ra/Orvix',
                  ),
                ],
              ),
              const SizedBox(height: 32),
              Text(
                'What Orvix includes',
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: headingWeight),
              ),
              const SizedBox(height: 16),
              for (final (icon, text) in _features) _FeatureLine(icon, text),
            ],
          ),
        ),
      ],
    );
  }
}

class _SupportButton extends StatelessWidget {
  const _SupportButton({
    required this.label,
    required this.url,
    required this.icon,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final String url;
  final bool primary;

  Future<void> _open() async {
    final uri = Uri.parse(url);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _buttonIcon() => Icon(icon, size: 19);

  @override
  Widget build(BuildContext context) {
    if (primary) {
      return FilledButton.icon(
        onPressed: _open,
        icon: _buttonIcon(),
        label: Text(label),
      );
    }
    return OutlinedButton.icon(
      onPressed: _open,
      icon: _buttonIcon(),
      label: Text(label),
    );
  }
}

class _FeatureLine extends StatelessWidget {
  const _FeatureLine(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 13),
      child: Row(
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
