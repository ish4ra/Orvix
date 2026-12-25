import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../ai_subtitles/v2_engine_preferences.dart';
import '../desktop/desktop_style.dart';
import '../desktop/desktop_widgets.dart';
import '../models/media_item.dart';
import '../services/ai_sinhala_preferences_service.dart';
import '../services/ai_sinhala_subtitle_service.dart';
import '../services/ai_sinhala_trace_service.dart';
import '../services/catalog_service.dart';
import '../services/cloud_preferences_service.dart';
import '../services/free_p2p_live_probe_service.dart';
import '../services/free_p2p_playback_trace.dart';
import '../services/local_media_bridge_service.dart';
import '../services/local_torrent_service.dart';
import '../services/media_state_service.dart';
import '../services/orvix_media_engine_service.dart';
import '../services/online_subtitle_service.dart';
import '../services/pikpak_service.dart';
import '../services/pikpak_transfer_service.dart';
import '../services/playback_service.dart';
import '../services/platform_profile.dart';
import '../services/playback_preparation.dart';
import '../services/player_engine_preferences_service.dart';
import '../services/source_provider_service.dart';
import '../services/source_start_preferences_service.dart';
import '../services/source_ranking_diagnostics.dart';
import '../services/torbox_service.dart';
import '../services/real_debrid_service.dart';
import '../services/premiumize_service.dart';
import 'android_exo_player_screen.dart';
import 'player_screen.dart';
import 'sources_screen.dart';
import '../tv/tv_focus.dart';
import '../tv/tv_theme.dart';
import '../tv/tv_widgets.dart';
import '../widgets/horizontal_scroll_rail.dart';
import 'tv_source_browser_screen.dart';

class DetailsScreen extends StatefulWidget {
  const DetailsScreen({
    super.key,
    required this.item,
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
  final CatalogService catalog;
  final PikPakService pikpak;
  final PikPakTransferService transfer;
  final SourceProviderService sources;
  final TorBoxService torbox;
  final CloudPreferencesService cloudPreferences;
  final PlaybackService playback;
  final MediaStateService mediaState;

  @override
  State<DetailsScreen> createState() => DetailsScreenState();
}

/// The MPV player route the details screen opens, as tests see it: they
/// replace the route with [DetailsScreenState.debugPlayerLauncher] and call
/// these callbacks the way the player does.
@visibleForTesting
class DebugPlayerLaunch {
  const DebugPlayerLaunch({
    required this.url,
    required this.source,
    required this.onPlaybackStarted,
    required this.onStartupFailed,
    required this.onStartupFallback,
  });

  final String url;
  final SourceResult? source;
  final VoidCallback? onPlaybackStarted;
  final ValueChanged<String>? onStartupFailed;
  final Future<void> Function(String message)? onStartupFallback;
}

class DetailsScreenState extends State<DetailsScreen> {
  /// Replaces the MPV player route in tests. Always null in the app.
  @visibleForTesting
  static Future<void> Function(DebugPlayerLaunch launch)? debugPlayerLauncher;

  /// Replaces the ExoPlayer route in tests. Always null in the app.
  @visibleForTesting
  static Future<AndroidExoPlayerResult?> Function(String url)? debugExoLauncher;

  /// Lets widget tests run the Android playback flow on the test host.
  /// Always null in the app.
  @visibleForTesting
  static bool? debugAndroidPlaybackOverride;

  /// Android Mobile and Android TV playback. Equal to Platform.isAndroid in
  /// the app.
  bool get _androidPlayback =>
      debugAndroidPlaybackOverride ??
      (Platform.isAndroid || PlatformProfile.isAndroidTv);

  /// The user's "When you press Play" choice for this product (Settings).
  /// Play, Continue Watching and next episode follow it; the Sources
  /// buttons always open the source list.
  Future<bool> _autoPlayBestSource() async =>
      await SourceStartPreferencesService.get(
        SourceStartPreferencesService.surfaceFor(
          androidPlayback: _androidPlayback,
          androidTv: PlatformProfile.isAndroidTv,
        ),
      ) ==
      SourceStartMode.autoPlayBest;

  /// The Free P2P trace of the local torrent being prepared or played.
  FreeP2pPlaybackAttempt? _localAttempt;

  static const _videoExtensions = <String>{
    'mkv',
    'mp4',
    'avi',
    'mov',
    'wmv',
    'm4v',
    'webm',
    'ts',
    'm2ts',
    'mpg',
    'mpeg',
    'flv',
  };

  static const _weakTitleWords = <String>{
    'a',
    'an',
    'the',
    'of',
    'and',
    'or',
    'to',
    'in',
    'on',
    'for',
    'with',
  };

  late final Future<MediaItem> _detailsFuture;
  bool _resolving = false;
  bool _watchlisted = false;
  bool _inLibrary = false;
  String _status = '';
  double? _resolveProgress;
  int? _selectedSeason;

  // Source list -> chosen source -> player. The source sheet is closed while a
  // source is prepared, so the title screen is the top route during that time;
  // Back must cancel the preparation and return to the same source list
  // instead of leaving the title.
  final PlaybackPreparationController _preparation =
      PlaybackPreparationController();
  SourceResult? _preparingSource;

  // Legacy complete-file pre-player AI is intentionally disabled while the
  // progressive native-cue architecture is validated. Keep this as a runtime
  // getter so the old recovery code can remain compiled without becoming an
  // analyzer-level dead branch.
  bool get _legacyCompleteFileAiPreflightEnabled => true;

  @override
  void initState() {
    super.initState();

    // Use the warmed in-memory state before the first frame whenever possible.
    // This prevents the TV details page from briefly showing "Library" and then
    // changing to "In Library" only after remote metadata finishes loading.
    _watchlisted =
        widget.mediaState.peekWatchlisted(widget.item) ?? _watchlisted;
    _inLibrary = widget.mediaState.peekInLibrary(widget.item) ?? _inLibrary;
    unawaited(_loadMembership(widget.item));

    _detailsFuture = _loadDetails();
    if (widget.item.kind == MediaKind.movie) {
      unawaited(widget.sources.prefetch(widget.item));
    }
    if (PlatformProfile.isAndroidTv) unawaited(_loadTvAutoPlay());
  }

  /// Android TV has no other Sources button: when Play auto-starts a source,
  /// a separate Sources button keeps the source browser one press away.
  bool _tvAutoPlay = false;

  Future<void> _loadTvAutoPlay() async {
    final autoPlay = await _autoPlayBestSource();
    if (!mounted || autoPlay == _tvAutoPlay) return;
    setState(() => _tvAutoPlay = autoPlay);
  }

  Future<void> _loadMembership(MediaItem item) async {
    final values = await Future.wait<bool>([
      widget.mediaState.isWatchlisted(item),
      widget.mediaState.isInLibrary(item),
    ]);
    if (!mounted) return;
    final watchlisted = values[0];
    final inLibrary = values[1];
    if (watchlisted == _watchlisted && inLibrary == _inLibrary) return;
    setState(() {
      _watchlisted = watchlisted;
      _inLibrary = inLibrary;
    });
  }

  Future<MediaItem> _loadDetails() async {
    final item = await widget.catalog.details(widget.item) ?? widget.item;
    EpisodeItem? firstEpisode;
    if (item.episodes.isNotEmpty) {
      final seasons = item.episodes.map((e) => e.season).toList()..sort();
      _selectedSeason = seasons.first;
      final ordered = item.episodes
          .where((episode) => episode.season == seasons.first)
          .toList()
        ..sort((a, b) => a.episode.compareTo(b.episode));
      firstEpisode = ordered.isEmpty ? null : ordered.first;
    }

    // Warm the source cache while metadata is already on screen.
    unawaited(widget.sources.prefetch(item, episode: firstEpisode));

    // Membership lookup is intentionally independent from network metadata.
    // If the richer catalog item has a different object instance, refresh from
    // the same local cache without blocking the screen.
    unawaited(_loadMembership(item));
    return item;
  }

  void _selectSeason(MediaItem item, int season) {
    setState(() => _selectedSeason = season);
    final episodes = item.episodes.where((e) => e.season == season).toList()
      ..sort((a, b) => a.episode.compareTo(b.episode));
    if (episodes.isNotEmpty) {
      unawaited(widget.sources.prefetch(item, episode: episodes.first));
    }
  }

  Future<void> _toggleLibrary(MediaItem item) async {
    final added = await widget.mediaState.toggleLibrary(item);
    if (!mounted) return;
    setState(() => _inLibrary = added);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(added ? 'Added to Library.' : 'Removed from Library.'),
      ),
    );
  }

  Future<void> _toggleWatchlist(MediaItem item) async {
    final added = await widget.mediaState.toggleWatchlist(item);
    if (!mounted) return;
    setState(() => _watchlisted = added);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added ? 'Added to My Watchlist.' : 'Removed from My Watchlist.',
        ),
      ),
    );
  }

  void _onPreparationChanged() {
    if (mounted) setState(() {});
  }

  /// Back while a chosen source is still being prepared: abandon it. The
  /// source loop then shows the same source list again.
  void _cancelPreparation() {
    if (!_preparation.cancelActive()) return;
    setState(() {
      _resolving = false;
      _resolveProgress = null;
      _status = '';
    });
  }

  /// Detach a local torrent whose resolve finished after its preparation was
  /// cancelled, unless the user has since chosen the same torrent again.
  Future<void> _releaseAbandonedLocalStream(SourceResult source) async {
    final newer = _preparation.isPreparing ? _preparingSource : null;
    if (newer != null && LocalTorrentService.sameTorrent(newer, source)) {
      return;
    }
    await LocalTorrentService.instance.releaseAbandonedStream(source);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_preparation.isPreparing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancelPreparation();
      },
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      backgroundColor:
          desktopOr(DesktopColors.background, const Color(0xFF050806)),
      body: FutureBuilder<MediaItem>(
        future: _detailsFuture,
        builder: (context, snapshot) {
          final item = snapshot.data ?? widget.item;
          if (PlatformProfile.isAndroidTv) {
            return FocusTraversalGroup(
              policy: TvTraversalPolicy(),
              child: _tvDetailsLayout(item),
            );
          }
          if (PlatformProfile.isDesktop &&
              MediaQuery.sizeOf(context).width >= 900) {
            return _desktopDetailsLayout(item);
          }
          return Stack(
            children: [
              CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(child: _hero(item)),
                  SliverToBoxAdapter(child: _metadataSection(item)),
                  if (item.kind == MediaKind.series && item.episodes.isNotEmpty)
                    SliverToBoxAdapter(child: _episodeSection(item)),
                  if (item.kind == MediaKind.series && item.episodes.isEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(40, 10, 40, 50),
                        child: Text(
                          'Episode metadata is not available for this title yet.',
                        ),
                      ),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 70)),
                ],
              ),
              Positioned(
                top: 18,
                left: 18,
                child: SafeArea(
                  child: IconButton.filledTonal(
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                ),
              ),
              if (_resolving) _busyOverlay(item),
            ],
          );
        },
      ),
    );
  }

  /// Details on Windows and macOS: artwork that runs into the black page with
  /// the title and its actions over it, then episodes, cast and facts.
  Widget _desktopDetailsLayout(MediaItem item) {
    return Stack(
      fit: StackFit.expand,
      children: [
        CustomScrollView(
          key: PageStorageKey('orvix-windows-details-${item.kind.name}-${item.id}'),
          cacheExtent: 1500,
          slivers: [
            SliverToBoxAdapter(child: _desktopHero(item)),
            SliverToBoxAdapter(child: _desktopPinnedRelease(item)),
            if (item.kind == MediaKind.series && item.episodes.isNotEmpty)
              SliverToBoxAdapter(child: _desktopSeriesRail(item)),
            if (item.kind == MediaKind.series && item.episodes.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    DesktopMetrics.detailsHorizontal,
                    14,
                    DesktopMetrics.detailsHorizontal,
                    14,
                  ),
                  child: Text(
                    'Episode metadata is still warming up…',
                    style: DesktopText.caption,
                  ),
                ),
              ),
            SliverToBoxAdapter(child: _desktopCredits(item)),
            const SliverToBoxAdapter(child: SizedBox(height: 56)),
          ],
        ),
        Positioned(
          top: 24,
          left: 24,
          child: SafeArea(
            child: IconButton(
              tooltip: 'Back',
              onPressed: () => Navigator.of(context).maybePop(),
              style: IconButton.styleFrom(
                backgroundColor: const Color(0xCC121212),
                foregroundColor: DesktopColors.text,
                fixedSize: const Size(40, 40),
              ),
              icon: const Icon(Icons.arrow_back_rounded, size: 21),
            ),
          ),
        ),
        if (_resolving) _busyOverlay(item),
      ],
    );
  }

  Widget _desktopHero(MediaItem item) {
    final backdrop = (item.background ?? item.poster)?.trim() ?? '';
    final title = Text(
      item.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: DesktopText.display,
    );
    return DesktopHero(
      height: (MediaQuery.sizeOf(context).height * .64).clamp(470.0, 680.0),
      padding: const EdgeInsets.fromLTRB(
        DesktopMetrics.detailsHorizontal,
        76,
        DesktopMetrics.detailsHorizontal,
        24,
      ),
      artwork: backdrop.isEmpty
          ? const ColoredBox(color: DesktopColors.background)
          : CachedNetworkImage(
              imageUrl: backdrop,
              fit: BoxFit.cover,
              alignment: const Alignment(0, -.5),
              memCacheWidth: 1900,
              fadeInDuration: Duration.zero,
              placeholder: (_, __) =>
                  const ColoredBox(color: DesktopColors.background),
              errorWidget: (_, __, ___) =>
                  const ColoredBox(color: DesktopColors.background),
            ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (item.logo?.trim().isNotEmpty == true)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420, maxHeight: 130),
              child: CachedNetworkImage(
                imageUrl: item.logo!,
                fit: BoxFit.contain,
                alignment: Alignment.bottomLeft,
                fadeInDuration: Duration.zero,
                errorWidget: (_, __, ___) => title,
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: title,
            ),
          const SizedBox(height: 14),
          DesktopMetaLine([
            item.typeLabel,
            if (item.year != null) item.year!,
            if (item.runtime != null) item.runtime!,
            if (item.rating != null) '★ ${item.rating!.toStringAsFixed(1)}',
            if (item.genres.isNotEmpty) item.genres.take(3).join(', '),
          ]),
          if (item.description?.trim().isNotEmpty == true) ...[
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: Text(
                item.description!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: DesktopText.body,
              ),
            ),
          ],
          const SizedBox(height: 22),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (item.kind == MediaKind.movie) ...[
                FilledButton.icon(
                  onPressed: _resolving ? null : () => _play(item),
                  icon: const Icon(Icons.play_arrow_rounded, size: 22),
                  label: const Text('Play'),
                  style: _desktopSecondaryButtonStyle(selected: true),
                ),
                OutlinedButton.icon(
                  onPressed:
                      _resolving ? null : () => _findSourcesAndPlay(item),
                  icon: const Icon(Icons.travel_explore_rounded),
                  label: const Text('Sources'),
                  style: _desktopSecondaryButtonStyle(),
                ),
              ],
              FilledButton.tonalIcon(
                onPressed: () => _toggleLibrary(item),
                icon: Icon(
                  _inLibrary
                      ? Icons.video_library_rounded
                      : Icons.library_add_outlined,
                ),
                label: Text(_inLibrary ? 'In Library' : 'Add to Library'),
                // library_active_state_style_test reads this call as text.
                style: _desktopSecondaryButtonStyle(
                            selected: _inLibrary),
              ),
              OutlinedButton.icon(
                onPressed: () => _toggleWatchlist(item),
                icon: Icon(
                  _watchlisted
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_add_outlined,
                ),
                label: Text(_watchlisted ? 'Watchlisted' : 'Watchlist'),
                style: _desktopSecondaryButtonStyle(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Buttons under the title. [selected] fills one with lime.
  ButtonStyle _desktopSecondaryButtonStyle({bool selected = false}) {
    final content = WidgetStateProperty.resolveWith<Color?>((states) =>
        states.contains(WidgetState.disabled)
            ? DesktopColors.textDim
            : selected ? Colors.black : Colors.white);
    return ButtonStyle(
      foregroundColor: content,
      iconColor: content,
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        final hovered = states.contains(WidgetState.hovered);
        if (states.contains(WidgetState.disabled)) return DesktopColors.card;
        if (selected) {
          return hovered ? DesktopColors.primaryHover : DesktopColors.primary;
        }
        return hovered ? DesktopColors.controlHover : DesktopColors.control;
      }),
      visualDensity: VisualDensity.standard,
      minimumSize: const WidgetStatePropertyAll(
        Size(0, DesktopMetrics.heroButtonHeight),
      ),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 20),
      ),
    );
  }

  Widget _desktopSeriesRail(MediaItem item) {
    final seasons = item.episodes.map((e) => e.season).toSet().toList()..sort();
    if (seasons.isEmpty) return const SizedBox.shrink();
    final selected = _selectedSeason ?? seasons.first;
    final episodes = item.episodes.where((e) => e.season == selected).toList()
      ..sort((a, b) => a.episode.compareTo(b.episode));
    // An episode opens its source list on Windows. On macOS it plays, and the
    // card carries a separate button for the sources.
    final playsOnTap = PlatformProfile.isMacDesktop;

    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(
              horizontal: DesktopMetrics.detailsHorizontal,
            ),
            child: DesktopSectionTitle('Episodes'),
          ),
          HorizontalScrollRail(
            height: 62,
            padding: const EdgeInsets.symmetric(
              horizontal: DesktopMetrics.detailsHorizontal,
              vertical: 12,
            ),
            separatorWidth: 8,
            scrollStep: 440,
            showArrows: seasons.length > 7,
            itemCount: seasons.length,
            itemBuilder: (context, index) {
              final season = seasons[index];
              return _MobileSeasonTile(
                season: season,
                selected: season == selected,
                onTap: () => _selectSeason(item, season),
              );
            },
          ),
          HorizontalScrollRail(
            height: _DesktopEpisodeCard.height(context) + 22,
            padding: const EdgeInsets.fromLTRB(
              DesktopMetrics.detailsHorizontal,
              8,
              DesktopMetrics.detailsHorizontal,
              14,
            ),
            separatorWidth: 18,
            scrollStep: 636,
            artworkHeight: _DesktopEpisodeCard.imageHeight,
            itemCount: episodes.length,
            itemBuilder: (context, index) {
              final episode = episodes[index];
              void play() => _play(item, episode: episode);
              void sources() => _findSourcesAndPlay(item, episode: episode);
              return _DesktopEpisodeCard(
                episode: episode,
                fallbackImage: item.background ?? item.poster,
                onTap: _resolving ? null : (playsOnTap ? play : sources),
                onSources: playsOnTap && !_resolving ? sources : null,
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _desktopPinnedRelease(MediaItem item) {
    return FutureBuilder<PinnedSourcePreference?>(
      future: widget.sources
          .getPinnedSourcePreference(widget.sources.sourceTargetKey(item)),
      builder: (context, snapshot) {
        final pinned = snapshot.data;
        if (pinned == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            DesktopMetrics.detailsHorizontal,
            4,
            DesktopMetrics.detailsHorizontal,
            12,
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: _pinnedReleaseCard(item, pinned),
            ),
          ),
        );
      },
    );
  }

  Widget _desktopCredits(MediaItem item) {
    final country = item.country?.trim() ?? '';
    final certification = item.certification?.trim() ?? '';
    final facts = [
      if (item.directors.isNotEmpty)
        (
          item.directors.length > 1 ? 'Directors' : 'Director',
          item.directors.join(', '),
        ),
      if (item.castMembers.isEmpty && item.cast.isNotEmpty)
        ('Cast', item.cast.take(24).join(', ')),
      if (country.isNotEmpty) ('Country', country),
      if (certification.isNotEmpty) ('Rated', certification),
      if (item.genres.isNotEmpty) ('Genres', item.genres.join(', ')),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (item.castMembers.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(
              DesktopMetrics.detailsHorizontal,
              14,
              DesktopMetrics.detailsHorizontal,
              0,
            ),
            child: DesktopSectionTitle('Cast'),
          ),
          _DesktopCastRail(
            members: item.castMembers.take(16).toList(growable: false),
            horizontalPadding: DesktopMetrics.detailsHorizontal,
          ),
        ],
        if (facts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              DesktopMetrics.detailsHorizontal,
              14,
              DesktopMetrics.detailsHorizontal,
              14,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const DesktopSectionTitle('Details'),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 48,
                  runSpacing: 18,
                  children: [
                    for (final (label, value) in facts)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(label, style: DesktopText.caption),
                            const SizedBox(height: 4),
                            Text(
                              value,
                              style: DesktopText.body.copyWith(
                                color: DesktopColors.text,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Android TV details: a cinematic backdrop with the title, its actions,
  /// then seasons and episodes for series. Playback and source logic are the
  /// same as on other platforms; Back pops this route as usual.
  Widget _tvDetailsLayout(MediaItem item) {
    final series = item.kind == MediaKind.series;
    final seasons = item.episodes.map((e) => e.season).toSet().toList()..sort();
    final selectedSeason = _selectedSeason ??
        (seasons.isEmpty ? null : seasons.first);
    final episodes = selectedSeason == null
        ? const <EpisodeItem>[]
        : (item.episodes.where((e) => e.season == selectedSeason).toList()
          ..sort((a, b) => a.episode.compareTo(b.episode)));
    final firstEpisode = episodes.isEmpty ? null : episodes.first;

    final title = Text(
      item.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TvText.display.copyWith(fontSize: 38),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final heroHeight = (constraints.maxHeight * .64).clamp(300.0, 640.0);
        final episodeWidth =
            ((constraints.maxWidth - TvMetrics.pageHorizontal * 2) / 3.4)
                .clamp(240.0, 340.0);
        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: TvColors.background),
            Positioned(
              top: 0,
              right: 0,
              width: constraints.maxWidth * .78,
              height: heroHeight + 80,
              child: TvNetworkImage(
                url: item.background ?? item.poster,
                cacheWidth: 1280,
                alignment: Alignment.topCenter,
                placeholder: const SizedBox.shrink(),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              // A little wider than the picture, whose edge would otherwise
              // show as a thin line.
              width: constraints.maxWidth * .78 + 2,
              height: heroHeight + 82,
              child: const DecoratedBox(
                decoration: BoxDecoration(gradient: TvScrims.side),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: heroHeight + 82,
              child: const DecoratedBox(
                decoration: BoxDecoration(gradient: TvScrims.bottom),
              ),
            ),
            CustomScrollView(
              key: PageStorageKey('orvix-tv-details-${item.kind.name}-${item.id}'),
              slivers: [
                SliverToBoxAdapter(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: heroHeight),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        TvMetrics.pageHorizontal + 8,
                        40,
                        TvMetrics.pageHorizontal,
                        20,
                      ),
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 600),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              if (item.logo?.trim().isNotEmpty == true)
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                      maxWidth: 380, maxHeight: 110),
                                  child: TvNetworkImage(
                                    url: item.logo,
                                    cacheWidth: 760,
                                    fit: BoxFit.contain,
                                    alignment: Alignment.centerLeft,
                                    placeholder: title,
                                  ),
                                )
                              else
                                title,
                              const SizedBox(height: 12),
                              TvMetaLine(
                                rating: item.rating,
                                facts: [
                                  item.typeLabel,
                                  if (item.year != null) item.year!,
                                  if (item.runtime != null) item.runtime!,
                                  if (item.certification?.trim().isNotEmpty ==
                                      true)
                                    item.certification!.trim(),
                                ],
                              ),
                              if (item.genres.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                Text(
                                  item.genres.take(4).join(', '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TvText.caption.copyWith(fontSize: 14),
                                ),
                              ],
                              if (item.description?.trim().isNotEmpty == true) ...[
                                const SizedBox(height: 14),
                                Text(
                                  item.description!.trim(),
                                  maxLines: 4,
                                  overflow: TextOverflow.ellipsis,
                                  style: TvText.body.copyWith(
                                    color: const Color(0xFFE2E2E2),
                                  ),
                                ),
                              ],
                                ],
                              ),
                            ),
                              const SizedBox(height: 22),
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: [
                                  if (!series || firstEpisode != null)
                                    TvButton(
                                      key: const ValueKey('tv-details-play'),
                                      kind: TvButtonKind.primary,
                                      icon: Icons.play_arrow_rounded,
                                      label: series
                                          ? 'Play S${firstEpisode!.season} · E${firstEpisode.episode}'
                                          : 'Play',
                                      autofocus: true,
                                      busy: _resolving,
                                      onPressed: () => _play(
                                        item,
                                        episode: series ? firstEpisode : null,
                                      ),
                                    ),
                                  if (_tvAutoPlay &&
                                      (!series || firstEpisode != null))
                                    TvButton(
                                      key: const ValueKey(
                                          'tv-details-sources'),
                                      icon: Icons.travel_explore_rounded,
                                      label: 'Sources',
                                      // Stays focusable while a Play is
                                      // resolving; a press then does nothing.
                                      onPressed: () {
                                        if (_resolving) return;
                                        _findSourcesAndPlay(
                                          item,
                                          episode:
                                              series ? firstEpisode : null,
                                        );
                                      },
                                    ),
                                  TvButton(
                                    key: const ValueKey('tv-details-library'),
                                    icon: _inLibrary
                                        ? Icons.library_add_check_rounded
                                        : Icons.library_add_rounded,
                                    label: _inLibrary ? 'In Library' : 'Library',
                                    selected: _inLibrary,
                                    autofocus: series && firstEpisode == null,
                                    onPressed: () => _toggleLibrary(item),
                                  ),
                                  TvButton(
                                    key: const ValueKey('tv-details-watchlist'),
                                    icon: _watchlisted
                                        ? Icons.bookmark_added_rounded
                                        : Icons.bookmark_add_rounded,
                                    label: _watchlisted ? 'Watchlisted' : 'Watchlist',
                                    selected: _watchlisted,
                                    onPressed: () => _toggleWatchlist(item),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (series && seasons.isNotEmpty)
                  SliverToBoxAdapter(
                    child: _tvSeasonSection(
                      item,
                      seasons: seasons,
                      selected: selectedSeason!,
                      episodes: episodes,
                      episodeWidth: episodeWidth,
                    ),
                  ),
                if (series && seasons.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                          TvMetrics.pageHorizontal + 8, 8, TvMetrics.pageHorizontal, 24),
                      child: Text(
                        'Episode metadata is not available for this title yet.',
                        style: TvText.body,
                      ),
                    ),
                  ),
                SliverToBoxAdapter(child: _tvFactsSection(item)),
                const SliverToBoxAdapter(child: SizedBox(height: 48)),
              ],
            ),
            if (_resolving) _tvBusyOverlay(item),
          ],
        );
      },
    );
  }

  Widget _tvSeasonSection(
    MediaItem item, {
    required List<int> seasons,
    required int selected,
    required List<EpisodeItem> episodes,
    required double episodeWidth,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const TvSectionHeader(
            'Seasons',
            padding: EdgeInsets.symmetric(horizontal: TvMetrics.pageHorizontal + 8),
          ),
          SizedBox(
            height: TvTab.height + TvRow.verticalPadding * 2,
            child: TvTabGroup(child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: TvMetrics.pageHorizontal + 8,
                vertical: TvRow.verticalPadding,
              ),
              itemCount: seasons.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final season = seasons[index];
                return TvTab(
                  key: ValueKey('tv-season-$season'),
                  label: season == 0 ? 'Specials' : 'Season $season',
                  selected: season == selected,
                  onPressed: () => _selectSeason(item, season),
                );
              },
            )),
          ),
          const SizedBox(height: 6),
          TvRow(
            key: ValueKey('tv-episodes-$selected'),
            title: selected == 0 ? 'Specials' : 'Season $selected',
            trailing: '${episodes.length} episode${episodes.length == 1 ? '' : 's'}',
            horizontalPadding: TvMetrics.pageHorizontal + 8,
            itemCount: episodes.length,
            itemWidth: episodeWidth,
            itemHeight: TvLandscapeCard.heightFor(episodeWidth),
            itemBuilder: (context, index, node) {
              final episode = episodes[index];
              final details = <String>[
                if (episode.releaseDate != null)
                  '${episode.releaseDate!.year}-${episode.releaseDate!.month.toString().padLeft(2, '0')}-${episode.releaseDate!.day.toString().padLeft(2, '0')}',
                if (episode.rating != null) '★ ${episode.rating!.toStringAsFixed(1)}',
                if (episode.isUpcoming) 'Upcoming',
              ];
              return TvLandscapeCard(
                key: ValueKey('tv-episode-${episode.season}-${episode.episode}'),
                focusNode: node,
                width: episodeWidth,
                imageUrl: episode.thumbnail ?? item.background,
                placeholderIcon: Icons.tv_rounded,
                badge: 'EPISODE ${episode.episode}',
                title: episode.title.trim().isEmpty
                    ? 'Episode ${episode.episode}'
                    : episode.title.trim(),
                subtitle: details.join('  •  '),
                enabled: !_resolving,
                onPressed: () => _findSourcesAndPlay(item, episode: episode),
              );
            },
          ),
        ],
      ),
    );
  }

  /// Covers the page while the chosen source is prepared: the artwork fading
  /// into black, the title, and how far the preparation is.
  Widget _tvBusyOverlay(MediaItem item) {
    final progress = _resolveProgress;
    final title = Text(
      item.title,
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TvText.display,
    );
    return Positioned.fill(
      child: ColoredBox(
        color: TvColors.canvas,
        child: Stack(
          fit: StackFit.expand,
          children: [
            TvNetworkImage(
              url: item.background ?? item.poster,
              cacheWidth: 1280,
              placeholder: const SizedBox.shrink(),
            ),
            const ColoredBox(color: Color(0xA6000000)),
            const DecoratedBox(
              decoration: BoxDecoration(gradient: TvScrims.bottom),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 64, vertical: 44),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (item.logo?.trim().isNotEmpty == true)
                    ConstrainedBox(
                      constraints:
                          const BoxConstraints(maxWidth: 380, maxHeight: 140),
                      child: TvNetworkImage(
                        url: item.logo,
                        cacheWidth: 760,
                        fit: BoxFit.contain,
                        placeholder: title,
                      ),
                    )
                  else
                    title,
                  const SizedBox(height: 30),
                  SizedBox(
                    width: 320,
                    child: LinearProgressIndicator(value: progress),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _status.isEmpty ? 'Preparing playback…' : _status,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TvText.body.copyWith(color: TvColors.text),
                  ),
                  if (progress != null) ...[
                    const SizedBox(height: 7),
                    Text(
                      '${(progress * 100).round()}%',
                      style: TvText.caption,
                    ),
                  ],
                ],
              ),
            ),
            Positioned(
              top: 18,
              left: 18,
              child: IconButton.filledTonal(
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tvFactsSection(MediaItem item) {
    final hasCredits = item.directors.isNotEmpty ||
        item.cast.isNotEmpty ||
        item.castMembers.isNotEmpty;
    final hasFacts = item.country?.trim().isNotEmpty == true ||
        item.certification?.trim().isNotEmpty == true;
    if (!hasCredits && !hasFacts) return const SizedBox.shrink();

    // One focus stop for the whole block, so the remote can scroll to it.
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          TvMetrics.pageHorizontal + 8, 18, TvMetrics.pageHorizontal + 8, 0),
      child: TvFocusable(
        key: const ValueKey('tv-details-facts'),
        semanticLabel: 'Details',
        builder: (context, focused) => AnimatedContainer(
          duration: TvMetrics.focusDuration,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: TvColors.surface,
            borderRadius: BorderRadius.circular(TvMetrics.radius),
          ),
          foregroundDecoration: tvFocusRing(focused),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Details', style: TvText.section),
              const SizedBox(height: 10),
              Wrap(
                spacing: 36,
                runSpacing: 10,
                children: [
                  if (item.directors.isNotEmpty)
                    _TvFact(
                      item.directors.length > 1 ? 'Directors' : 'Director',
                      item.directors.join(', '),
                    ),
                  if (item.country?.trim().isNotEmpty == true)
                    _TvFact('Country', item.country!.trim()),
                  if (item.certification?.trim().isNotEmpty == true)
                    _TvFact('Rated', item.certification!.trim()),
                ],
              ),
              if (item.castMembers.isNotEmpty) ...[
                const SizedBox(height: 18),
                _CastRail(
                  members: item.castMembers.take(14).toList(growable: false),
                  tv: true,
                ),
              ] else if (item.cast.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'Cast: ${item.cast.take(12).join(', ')}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TvText.body,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _hero(MediaItem item) {
    final tv = PlatformProfile.isAndroidTv;
    // On a narrow desktop window the title, pills and actions wrap onto extra
    // lines, so the hero grows past its usual height instead of clipping the
    // action buttons. Android Mobile and Android TV keep their fixed height.
    final growable = !Platform.isAndroid;
    // On desktop the hero lines up with the sections below it.
    final double side = tv
        ? 30
        : desktopOr(MediaQuery.sizeOf(context).width < 700 ? 18 : 40, 42);
    ButtonStyle? action({bool selected = false}) => PlatformProfile.isDesktop
        ? _desktopSecondaryButtonStyle(selected: selected)
        : null;
    final layers = <Widget>[
      if (item.background != null)
        CachedNetworkImage(
          imageUrl: item.background!,
          fit: BoxFit.cover,
          errorWidget: (_, __, ___) => const SizedBox.shrink(),
        ),
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: desktopOr(
            DesktopScrims.bottom,
            const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x2207090E), Color(0xFF050806)],
              stops: [.16, 1],
            ),
          ),
        ),
      ),
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: desktopOr(
            DesktopScrims.side,
            const LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                Color(0xFA07090E),
                Color(0xB807090E),
                Color(0x0007090E),
              ],
              stops: [0, .48, .92],
            ),
          ),
        ),
      ),
    ];
    final content = Padding(
        padding: EdgeInsets.fromLTRB(
          side,
          tv ? 64 : 100,
          side,
          tv ? 34 : 52,
        ),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (item.logo?.trim().isNotEmpty == true)
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: 360,
                      maxHeight: 115,
                    ),
                    child: CachedNetworkImage(
                      imageUrl: item.logo!,
                      fit: BoxFit.contain,
                      alignment: Alignment.centerLeft,
                      fadeInDuration: Duration.zero,
                      errorWidget: (_, __, ___) => Text(
                        item.title,
                        style: Theme.of(context)
                            .textTheme
                            .displaySmall
                            ?.copyWith(
                              fontWeight: headingWeight,
                              letterSpacing: -.9,
                            ),
                      ),
                    ),
                  )
                else
                  Text(
                    item.title,
                    style:
                        Theme.of(context).textTheme.displaySmall?.copyWith(
                              fontWeight: headingWeight,
                              letterSpacing: -.9,
                            ),
                  ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 9,
                  runSpacing: 8,
                  children: [
                    _MetaPill(item.typeLabel),
                    if (item.year != null) _MetaPill(item.year!),
                    if (item.runtime != null) _MetaPill(item.runtime!),
                    if (item.rating != null)
                      _MetaPill('★ ${item.rating!.toStringAsFixed(1)}'),
                    ...item.genres.take(4).map(_MetaPill.new),
                  ],
                ),
                if (item.description?.isNotEmpty == true) ...[
                  const SizedBox(height: 18),
                  Text(
                    item.description!,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, height: 1.55),
                  ),
                ],
                const SizedBox(height: 24),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    if (item.kind == MediaKind.movie)
                      FilledButton.icon(
                        onPressed: _resolving ? null : () => _play(item),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('Play'),
                        style: action(selected: true),
                      )
                    else
                      FilledButton.tonalIcon(
                        onPressed: null,
                        icon: const Icon(Icons.video_library_outlined),
                        label: const Text('Choose an episode below'),
                        style: action(),
                      ),
                    if (item.kind == MediaKind.movie)
                      OutlinedButton.icon(
                        onPressed: _resolving
                            ? null
                            : () => _findSourcesAndPlay(item),
                        icon: const Icon(Icons.travel_explore_rounded),
                        label: const Text('Find Sources'),
                        style: action(),
                      ),
                    FilledButton.tonalIcon(
                      onPressed: () => _toggleLibrary(item),
                      icon: Icon(
                        _inLibrary
                            ? Icons.video_library_rounded
                            : Icons.library_add_outlined,
                      ),
                      label: Text(
                        _inLibrary ? 'In Library' : 'Add to Library',
                      ),
                      style: action(selected: _inLibrary) ??
                          (_inLibrary
                              ? FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFFB9FF45),
                                  foregroundColor: Colors.black,
                                )
                              : null),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _toggleWatchlist(item),
                      icon: Icon(
                        _watchlisted
                            ? Icons.bookmark_rounded
                            : Icons.bookmark_add_outlined,
                      ),
                      label: Text(
                        _watchlisted ? 'In Watchlist' : 'Watchlist',
                      ),
                      style: action(),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    if (growable) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 560),
        child: Stack(
          alignment: Alignment.bottomLeft,
          children: [
            for (final layer in layers) Positioned.fill(child: layer),
            content,
          ],
        ),
      );
    }
    return SizedBox(
      height: tv ? 400 : 560,
      child: Stack(
        fit: StackFit.expand,
        children: [...layers, content],
      ),
    );
  }

  Widget _metadataSection(MediaItem item) {
    final hasCredits = item.cast.isNotEmpty || item.directors.isNotEmpty;
    final hasFacts = item.country?.trim().isNotEmpty == true ||
        item.certification?.trim().isNotEmpty == true ||
        item.genres.isNotEmpty;
    final pinKey = widget.sources.sourceTargetKey(item);

    return FutureBuilder<PinnedSourcePreference?>(
      future: widget.sources.getPinnedSourcePreference(pinKey),
      builder: (context, snapshot) {
        final pinned = snapshot.data;
        if (!hasCredits && !hasFacts && pinned == null) {
          return const SizedBox.shrink();
        }

        final compact = MediaQuery.sizeOf(context).width < 700;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 18 : 40,
            18,
            compact ? 18 : 40,
            20,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (pinned != null) ...[
                  _pinnedReleaseCard(item, pinned),
                  const SizedBox(height: 24),
                ],
                if (hasCredits || hasFacts) ...[
                  Text(
                    'Details',
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: headingWeight),
                  ),
                  const SizedBox(height: 14),
                  if (item.directors.isNotEmpty)
                    Text(
                      'Director${item.directors.length > 1 ? 's' : ''}  •  ${item.directors.join(', ')}',
                      style: const TextStyle(fontSize: 15, height: 1.5),
                    ),
                  if (item.country?.trim().isNotEmpty == true ||
                      item.certification?.trim().isNotEmpty == true) ...[
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (item.country?.trim().isNotEmpty == true)
                          item.country!.trim(),
                        if (item.certification?.trim().isNotEmpty == true)
                          'Rated ${item.certification!.trim()}',
                      ].join('  •  '),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (item.castMembers.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    if (PlatformProfile.isDesktop)
                      _DesktopCastRail(
                        members:
                            item.castMembers.take(16).toList(growable: false),
                      )
                    else
                      _CastRail(
                        members:
                            item.castMembers.take(16).toList(growable: false),
                        tv: false,
                      ),
                  ] else if (item.cast.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Text(
                      'Cast',
                      style: TextStyle(fontWeight: headingWeight),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: item.cast
                          .take(24)
                          .map((name) => Chip(label: Text(name)))
                          .toList(growable: false),
                    ),
                  ],
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  /// The pinned release of a title. Pressing it plays that release.
  Widget _pinnedReleaseCard(MediaItem item, PinnedSourcePreference pinned) {
    return DesktopRow(
      builder: (focusNode) => Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          focusNode: focusNode,
          onTap: () {
            final episode = item.kind == MediaKind.series
                ? _episodeForPinnedRelease(item, pinned)
                : null;
            _playPinnedRelease(item, episode: episode);
          },
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 15,
            ),
            decoration: desktopOr(
              DesktopStyle.row,
              BoxDecoration(
                color: const Color(0xFF0D150F),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF2D492F)),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.push_pin_rounded,
                  color: desktopOr(DesktopColors.primary, null),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.kind == MediaKind.series
                            ? 'Pinned release family'
                            : 'Pinned release',
                        style: TextStyle(
                          fontWeight: headingWeight,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        pinned.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: labelWeight,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        item.kind == MediaKind.movie
                            ? '${pinned.provider} • Click to play this exact pinned release'
                            : '${pinned.provider} • Click to play this pinned release family',
                        style: TextStyle(
                          color: Theme.of(context)
                              .colorScheme
                              .onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.play_arrow_rounded),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _episodeSection(MediaItem item) {
    final seasons = item.episodes.map((e) => e.season).toSet().toList()..sort();
    final selected = _selectedSeason ?? seasons.first;
    final episodes = item.episodes.where((e) => e.season == selected).toList()
      ..sort((a, b) => a.episode.compareTo(b.episode));
    final compact = MediaQuery.sizeOf(context).width < 700;
    final horizontalPadding = compact ? 18.0 : 40.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        18,
        horizontalPadding,
        18,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Seasons',
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(fontWeight: headingWeight),
          ),
          const SizedBox(height: 12),
          HorizontalScrollRail(
            height: compact ? 46 : 58,
            showArrows: false,
            separatorWidth: compact ? 8 : 10,
            scrollStep: 420,
            itemCount: seasons.length,
            itemBuilder: (context, index) {
              final season = seasons[index];
              return _MobileSeasonTile(
                season: season,
                selected: season == selected,
                onTap: () => _selectSeason(item, season),
              );
            },
          ),
          const SizedBox(height: 18),
          Text(
            'Season $selected',
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: headingWeight),
          ),
          const SizedBox(height: 14),
          if (compact)
            ...episodes.map((episode) => _episodeTile(item, episode))
          else
            HorizontalScrollRail(
              height: 190,
              separatorWidth: 14,
              scrollStep: 690,
              itemCount: episodes.length,
              itemBuilder: (context, index) =>
                  _desktopEpisodeCard(item, episodes[index]),
            ),
        ],
      ),
    );
  }

  Widget _desktopEpisodeCard(MediaItem item, EpisodeItem episode) {
    final image = episode.thumbnail ?? item.background ?? item.poster;
    final blank =
        desktopOr(DesktopColors.placeholder, const Color(0xFF141A16));
    return SizedBox(
      width: 285,
      height: 178,
      child: DesktopRow(
        radius: DesktopMetrics.radius,
        hover: !_resolving,
        builder: (focusNode) => Material(
          color: desktopOr(DesktopColors.placeholder, const Color(0xFF0D120F)),
          borderRadius:
              BorderRadius.circular(desktopOr(DesktopMetrics.radius, 14)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            focusNode: focusNode,
            onTap: _resolving ? null : () => _play(item, episode: episode),
            hoverColor: Colors.white.withValues(alpha: .035),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (image?.trim().isNotEmpty == true)
                  CachedNetworkImage(
                    imageUrl: image!,
                    fit: BoxFit.cover,
                    memCacheWidth: 650,
                    fadeInDuration: Duration.zero,
                    placeholder: (_, __) => ColoredBox(color: blank),
                    errorWidget: (_, __, ___) => ColoredBox(color: blank),
                  )
                else
                  ColoredBox(color: blank),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x18000000),
                        Color(0x10000000),
                        Color(0xE9000000),
                      ],
                      stops: [0, .42, 1],
                    ),
                  ),
                ),
                Positioned(
                  top: 9,
                  left: 10,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                    decoration: BoxDecoration(
                      color: desktopOr(
                        const Color(0xCC000000),
                        const Color(0xC9171C18),
                      ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      episode.label,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: headingWeight,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 7,
                  right: 7,
                  child: Row(
                    children: [
                      IconButton.filledTonal(
                        tooltip: 'Sources',
                        onPressed: _resolving
                            ? null
                            : () => _findSourcesAndPlay(
                                  item,
                                  episode: episode,
                                ),
                        style: IconButton.styleFrom(
                          backgroundColor: desktopOr(
                            const Color(0xCC000000),
                            const Color(0xCC151A17),
                          ),
                          foregroundColor: Colors.white,
                          minimumSize: const Size(34, 34),
                          padding: EdgeInsets.zero,
                        ),
                        icon: const Icon(
                          Icons.travel_explore_rounded,
                          size: 17,
                        ),
                      ),
                      const SizedBox(width: 5),
                      IconButton.filled(
                        tooltip: 'Play',
                        onPressed:
                            _resolving ? null : () => _play(item, episode: episode),
                        style: IconButton.styleFrom(
                          backgroundColor: desktopOr(
                            DesktopColors.primary,
                            const Color(0xE6B9FF45),
                          ),
                          foregroundColor: Colors.black,
                          minimumSize: const Size(34, 34),
                          padding: EdgeInsets.zero,
                        ),
                        icon: const Icon(Icons.play_arrow_rounded, size: 20),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 12,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        episode.title.trim().isEmpty
                            ? episode.label
                            : episode.title.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: headingWeight,
                        ),
                      ),
                      if (episode.overview?.trim().isNotEmpty == true) ...[
                        const SizedBox(height: 4),
                        Text(
                          episode.overview!.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: desktopOr(
                              const Color(0xFFCFCFCF),
                              const Color(0xFFC5CEC8),
                            ),
                            fontSize: desktopOr(11.5, 10),
                            fontWeight: desktopOr(
                              FontWeight.w400,
                              FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _episodeTile(MediaItem item, EpisodeItem episode) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 680;

        final thumbnail = ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: episode.thumbnail == null
              ? Container(
                  color: desktopOr(
                    DesktopColors.control,
                    const Color(0xFF121A13),
                  ),
                  child: const Center(child: Icon(Icons.movie_outlined)),
                )
              : CachedNetworkImage(
                  imageUrl: episode.thumbnail!,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) =>
                      const Center(child: Icon(Icons.movie_outlined)),
                ),
        );

        final title = Text(
          '${episode.label}  ${episode.title}',
          maxLines: compact ? 3 : 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontWeight: labelWeight),
        );

        final overview = episode.overview == null
            ? null
            : Text(
                episode.overview!,
                maxLines: compact ? 3 : 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.35,
                ),
              );

        final sourcesButton = OutlinedButton.icon(
          onPressed: _resolving
              ? null
              : () => _findSourcesAndPlay(item, episode: episode),
          icon: const Icon(Icons.travel_explore_rounded),
          label: const Text('Sources'),
        );

        final playButton = FilledButton.icon(
          onPressed: _resolving ? null : () => _play(item, episode: episode),
          style: compact && PlatformProfile.isAndroidMobile
              ? FilledButton.styleFrom(
                  // Mobile-only secondary lime: stays inside Orvix's green
                  // family without competing with the selected season chip.
                  backgroundColor: const Color(0xFFCBFF75),
                  foregroundColor: const Color(0xFF050806),
                )
              : null,
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Play'),
        );

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: EdgeInsets.all(compact ? 14 : 0),
          decoration: desktopOr(
            DesktopStyle.row,
            BoxDecoration(
              color: const Color(0xFF0B100D),
              borderRadius: BorderRadius.circular(17),
              border: Border.all(color: const Color(0xFF1D2A20)),
            ),
          ),
          child: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(width: 112, height: 72, child: thumbnail),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              title,
                              if (overview != null) ...[
                                const SizedBox(height: 6),
                                overview,
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(child: sourcesButton),
                        const SizedBox(width: 10),
                        Expanded(child: playButton),
                      ],
                    ),
                  ],
                )
              : ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  leading: SizedBox(width: 104, height: 68, child: thumbnail),
                  title: title,
                  subtitle: overview,
                  trailing: Wrap(
                    spacing: 8,
                    children: [sourcesButton, playButton],
                  ),
                ),
        );
      },
    );
  }

  Widget _busyOverlay(MediaItem item) {
    if (PlatformProfile.isAndroidMobile) {
      return Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
            decoration: const BoxDecoration(
              color: Color(0xF20B0F0C),
              border: Border(top: BorderSide(color: Color(0xFF263827))),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _status.isEmpty ? 'Preparing playback…' : _status,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFE6ECE7),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (_resolveProgress != null) ...[
                      const SizedBox(width: 12),
                      Text(
                        '${(_resolveProgress! * 100).round()}%',
                        style: const TextStyle(
                          color: Color(0xFFB9FF45),
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 9),
                _resolveProgress == null
                    ? const LinearProgressIndicator(minHeight: 3)
                    : LinearProgressIndicator(
                        value: _resolveProgress,
                        minHeight: 3,
                      ),
              ],
            ),
          ),
        ),
      );
    }

    final backdrop = item.background ?? item.poster;
    final canvas =
        desktopOr(DesktopColors.background, const Color(0xFF050806));
    return Positioned.fill(
      child: ColoredBox(
        color: canvas,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (backdrop?.trim().isNotEmpty == true)
              CachedNetworkImage(
                imageUrl: backdrop!,
                fit: BoxFit.cover,
                memCacheWidth: PlatformProfile.isAndroidTv ? 1280 : 900,
                fadeInDuration: Duration.zero,
                errorWidget: (_, __, ___) => ColoredBox(color: canvas),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    const Color(0x99000000),
                    canvas.withAlpha(0xCC),
                    canvas,
                  ],
                  stops: const [0, .55, 1],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [canvas.withAlpha(0xD9), canvas.withAlpha(0x33)],
                ),
              ),
            ),
            SafeArea(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: PlatformProfile.isAndroidTv ? 64 : 28,
                  vertical: PlatformProfile.isAndroidTv ? 44 : 30,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (item.logo?.trim().isNotEmpty == true)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: PlatformProfile.isAndroidTv ? 380 : 270,
                          maxHeight: PlatformProfile.isAndroidTv ? 140 : 100,
                        ),
                        child: CachedNetworkImage(
                          imageUrl: item.logo!,
                          fit: BoxFit.contain,
                          fadeInDuration: Duration.zero,
                          errorWidget: (_, __, ___) => Text(
                            item.title,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize:
                                  PlatformProfile.isAndroidTv ? 34 : 27,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      )
                    else
                      Text(
                        item.title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: PlatformProfile.isAndroidTv ? 34 : 27,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -.5,
                        ),
                      ),
                    const SizedBox(height: 30),
                    SizedBox(
                      width: PlatformProfile.isAndroidTv ? 320 : 250,
                      child: _resolveProgress == null
                          ? const LinearProgressIndicator(minHeight: 3)
                          : LinearProgressIndicator(
                              value: _resolveProgress,
                              minHeight: 3,
                            ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _status.isEmpty ? 'Preparing playback…' : _status,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFD7DDD8),
                        fontWeight: FontWeight.w700,
                        height: 1.35,
                      ),
                    ),
                    if (_resolveProgress != null) ...[
                      const SizedBox(height: 7),
                      Text(
                        '${(_resolveProgress! * 100).round()}%',
                        style: const TextStyle(
                          color: Color(0xFFA9B2AB),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Positioned(
              top: 18,
              left: 18,
              child: SafeArea(
                child: IconButton.filledTonal(
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _play(MediaItem item, {EpisodeItem? episode}) async {
    final autoPlay = await _autoPlayBestSource();
    if (!mounted) return;
    // Android Mobile and Android TV skip the cloud library lookups below.
    // By default Play opens the source list directly; with "Auto-play best
    // source" chosen it starts a source confirmed live, like desktop.
    if (_androidPlayback) {
      await _findSourcesAndPlay(
        item,
        episode: episode,
        autoUsePinned: autoPlay,
      );
      return;
    }
    setState(() {
      _resolving = true;
      _resolveProgress = null;
      _status = 'Checking connected libraries and playable sources…';
    });

    try {
      final preferred = await widget.cloudPreferences.getPreferred();
      if (preferred == CloudProvider.torbox &&
          await widget.torbox.isConnected) {
        final existingTorBox = await _findInTorBox(item, episode: episode);
        if (existingTorBox != null) {
          await _openTorBoxItem(existingTorBox, item, episode);
          return;
        }
      }
      final existing = await _findInPikPak(item, episode: episode);
      if (existing != null) {
        if (mounted) {
          setState(() => _status = 'Matched in PikPak: ${existing.name}');
        }
        await _openPikPakFile(existing, item, episode);
        return;
      }

      if (!mounted) return;
      setState(() {
        _resolving = false;
        _resolveProgress = null;
      });
      await _findSourcesAndPlay(
        item,
        episode: episode,
        // "Choose from source list" opens the list; "Auto-play best source"
        // (the desktop default) starts a pinned or live-confirmed source.
        autoUsePinned: autoPlay,
      );
    } catch (e) {
      _showPlayError(e);
    }
  }

  Future<void> resumeContinueWatching(
    MediaItem item,
    EpisodeItem? episode,
  ) async {
    final rich = await widget.catalog.details(item) ?? item;
    EpisodeItem? target = episode;
    if (episode != null && rich.kind == MediaKind.series) {
      final resumeSeason = episode.season;
      final resumeEpisode = episode.episode;
      for (final candidate in rich.episodes) {
        if (candidate.season == resumeSeason &&
            candidate.episode == resumeEpisode) {
          target = candidate;
          break;
        }
      }
    }
    final autoPlay = await _autoPlayBestSource();
    if (!mounted) return;
    await _findSourcesAndPlay(rich, episode: target, autoUsePinned: autoPlay);
  }

  Future<void> _findSourcesAndPlay(
    MediaItem item, {
    EpisodeItem? episode,
    bool autoUsePinned = false,
    bool forceRefresh = false,
  }) async {
    if (!mounted) return;

    // Android TV: every entry point (Play, Sources, episodes, Continue
    // Watching) opens the source browser at once, unless the user chose
    // "Auto-play best source" for Play. Provider results load inside it; no
    // torrent is checked before the user can browse.
    if (PlatformProfile.isAndroidTv && !autoUsePinned) {
      setState(() {
        _resolving = false;
        _resolveProgress = null;
        _status = '';
      });

      final resultsFuture = widget.sources.resolve(
        item,
        episode: episode,
        // TV should expose the complete provider response. Do not silently
        // remove a smaller 480p/low-bitrate source just because an HD source
        // also exists.
        includeLowQuality: true,
      );
      final hasCloudConnection = await _hasCloudConnection();
      await _openTvSourceBrowser(
        item,
        episode,
        resultsFuture: resultsFuture,
        hasCloudConnection: hasCloudConnection,
      );
      return;
    }

    setState(() {
      _resolving = true;
      _resolveProgress = null;
      _status = episode == null
          ? 'Finding sources for ${item.title}…'
          : 'Finding sources for ${item.title} ${episode.label}…';
    });

    SourceResolutionFeed? feed;
    try {
      // One cloud/debrid check for this whole play action (resolution, the
      // source list and playback), read while the providers are asked.
      final cloudCheck = _hasCloudConnection();
      // Providers answer one by one. The source list opens with the first
      // answer and fills in as slower providers answer.
      final sourceFeed = feed = SourceResolutionFeed(
        widget.sources.resolveProgressive(
          item,
          episode: episode,
          // Lower-resolution releases stay visible because they may be the
          // most portable source on real Android/TV hardware.
          includeLowQuality: true,
          // "Try Again" must ask the providers again, not replay the answer
          // that just came back empty.
          forceRefresh: forceRefresh,
        ),
      );
      final hasCloudConnection = await cloudCheck;
      // Play with "Auto-play best source" (the desktop default; opt-in on
      // Android Mobile and TV) may auto-pick a source. With a cloud path or
      // a pin it decides on every provider's answer, since the pin may come
      // from a slow provider. The Free P2P live check without a pin starts
      // on the first answers and takes in later ones as it goes.
      final freeP2pAutoPick = autoUsePinned && !hasCloudConnection;
      final hasPin = autoUsePinned &&
          ((await widget.sources.getPinnedSourceIdentity(
                    widget.sources.sourceTargetKey(item, episode: episode),
                  )) ??
                  '')
              .isNotEmpty;
      final waitForAllProviders =
          autoUsePinned && (!freeP2pAutoPick || hasPin);
      var update = await sourceFeed.firstUsable;
      if (waitForAllProviders) update = await sourceFeed.done;
      final results = update.results;
      if (!mounted) return;
      setState(() => _resolving = false);

      if (results.isEmpty) {
        if (PlatformProfile.isAndroidTv) {
          // Android TV auto-play: the TV source browser shows its own empty
          // state, made for the remote, as for every other TV entry point.
          await _openTvSourceBrowser(
            item,
            episode,
            resultsFuture: Future.value(results),
            hasCloudConnection: hasCloudConnection,
          );
          return;
        }
        await _showNoSourcesDialog(item, episode: episode);
        return;
      }

      SourceResult? chosen;
      SourceResult? pinnedResult;
      FreeP2pLiveProbeService? autoProbeSession;
      if (autoUsePinned) {
        final pinKey = widget.sources.sourceTargetKey(item, episode: episode);
        final pinned = await widget.sources.getPinnedSourceIdentity(pinKey);
        if (pinned != null && pinned.isNotEmpty) {
          for (final result in results) {
            if (widget.sources.matchesPinned(
              result,
              pinned,
              seriesWide: item.kind == MediaKind.series,
            )) {
              pinnedResult = result;
              break;
            }
          }
        }
      }
      // A pin is a preference, not a bypass of the Free P2P health gate. With
      // a cloud/debrid path, or for a direct HTTP pin, it is used as before.
      // A pinned torrent without a cloud path is probed first below and only
      // auto-plays once it is confirmed live.
      // With "Choose from source list" (the Android Mobile and TV default)
      // nothing auto-starts here (Continue Watching included): the source
      // list opens at once with the pin on top and "Play pinned" one tap
      // away. [pinnedResult] is only looked up for an auto-play.
      if (pinnedResult != null &&
          (hasCloudConnection || !pinnedResult.isMagnet)) {
        chosen = pinnedResult;
      }
      // With no debrid/cloud connection, Normal Play validates a bounded,
      // staged shortlist against the live swarm before auto-picking. It stops
      // early on strong two-window evidence and only auto-picks a torrent that
      // proved it can deliver media bytes now; otherwise it returns null and
      // the source picker opens with the same evidence.
      // It runs only for an auto-play: with "Choose from source list" (the
      // Android Mobile and TV default) browsing and manual playback never
      // wait for a live probe.
      if (autoUsePinned && !hasCloudConnection && chosen == null) {
        autoProbeSession = FreeP2pLiveProbeService(
          mediaDuration: FreeP2pLiveProbeService.parseMediaRuntime(item.runtime),
        );
        if (mounted) {
          setState(() {
            _resolving = true;
            _resolveProgress = null;
            _status = 'Checking the healthiest live P2P sources…';
          });
        }
        try {
          chosen = await autoProbeSession.probeBestCandidate(
            results,
            widget.sources,
            preferred: pinnedResult,
            // Providers still answering add candidates to later batches.
            latestResults: waitForAllProviders
                ? null
                : () => sourceFeed.value.results,
            onUpdate: (completed, total) {
              if (!mounted) return;
              setState(() {
                _status = 'Checking live P2P sources… $completed/$total';
              });
            },
          );
          if (chosen?.isMagnet == true) {
            await autoProbeSession.prepareForPlayback(chosen!);
          }
        } catch (_) {
          await autoProbeSession.release();
          rethrow;
        }
      }

      if (chosen == null && autoProbeSession != null) {
        // No torrent proved it can play right now. Do not launch a failed
        // candidate: keep the results and their live evidence and let the
        // user choose (or re-check) in the source picker.
        // The picker's live-check line states that nothing was confirmed.
        if (mounted) {
          setState(() {
            _resolving = false;
            _resolveProgress = null;
          });
        }
      }

      if (chosen == null && PlatformProfile.isAndroidTv) {
        // Android TV auto-play found nothing confirmed live: open the TV
        // source browser with the same results and live evidence.
        try {
          await _openTvSourceBrowser(
            item,
            episode,
            resultsFuture: sourceFeed.done.then((update) => update.results),
            hasCloudConnection: hasCloudConnection,
            probeSession: autoProbeSession,
          );
        } finally {
          await autoProbeSession?.release();
        }
        return;
      }

      if (chosen == null) {
        // A modal sheet cannot safely stay above/below a player route across
        // nested Navigators. Close it before playback, then reopen it from the
        // same in-memory result/probe session when the player returns. To the
        // user this is still one-step navigation:
        // player -> source list -> title, with no provider re-fetch.
        // Reuse the Normal Play live evidence when there is any, so the picker
        // shows the same health states instead of re-probing from scratch.
        final probeSession = autoProbeSession ??
            FreeP2pLiveProbeService(
              mediaDuration:
                  FreeP2pLiveProbeService.parseMediaRuntime(item.runtime),
            );
        try {
          // Player returned, or Back cancelled the preparation: the loop
          // reopens the source picker using the same
          // already-resolved results and cached live-probe ranking.
          await runSourcePlaybackLoop<SourceResult>(
            controller: _preparation,
            isActive: () => mounted,
            chooseSource: () => _chooseSource(
              // The latest answer: providers that answered while the player
              // was open are included when the list is shown again.
              sourceFeed.value.results.isEmpty
                  ? results
                  : sourceFeed.value.results,
              item,
              episode,
              probeSession: probeSession,
              feed: sourceFeed,
              knownCloudConnection: hasCloudConnection,
            ),
            prepareAndPlay: (selected) async {
              _preparingSource = selected;
              await _playSourceResult(
                selected,
                item,
                episode,
                hasCloudConnection: hasCloudConnection,
              );
            },
            onError: _showPlayError,
            onPreparationChanged: _onPreparationChanged,
          );
        } finally {
          await probeSession.release();
        }
        return;
      }

      if (!mounted) return;
      try {
        await _playSourceResult(
          chosen,
          item,
          episode,
          hasCloudConnection: hasCloudConnection,
        );
      } finally {
        await autoProbeSession?.release();
      }
    } catch (e) {
      _showPlayError(e);
    } finally {
      feed?.dispose();
    }
  }

  /// The Android TV source browser. Normal Play hands over its live-check
  /// evidence ([probeSession], owned and released by the caller) when it
  /// opened the browser because no source was confirmed live.
  Future<void> _openTvSourceBrowser(
    MediaItem item,
    EpisodeItem? episode, {
    required Future<List<SourceResult>> resultsFuture,
    required bool hasCloudConnection,
    FreeP2pLiveProbeService? probeSession,
  }) async {
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 140),
        pageBuilder: (_, animation, __) => FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          ),
          child: TvSourceBrowserScreen(
            sources: widget.sources,
            item: item,
            episode: episode,
            resultsFuture: resultsFuture,
            preferFreeP2p: !hasCloudConnection,
            probeSession: probeSession,
            onPlaySource: (chosen) async {
              await _playSourceResult(
                chosen,
                item,
                episode,
                hasCloudConnection: await _hasCloudConnection(),
              );
            },
          ),
        ),
      ),
    );
  }

  /// One cloud/debrid eligibility check for the whole details flow. Any
  /// connected PikPak, TorBox, Real-Debrid or Premiumize account is a cloud
  /// path: playback sends torrents there, so Free P2P live probing/ranking is
  /// only the automatic choice when none of them is connected.
  Future<bool> _hasCloudConnection() async =>
      (await widget.pikpak.isSignedIn) ||
      (await widget.torbox.isConnected) ||
      (await RealDebridService.instance.isConnected) ||
      (await PremiumizeService.instance.isConnected);

  String _sourceReleaseHint(SourceResult source) {
    final fileName = source.fileNameHint?.trim();
    if (fileName != null && fileName.isNotEmpty) return fileName;
    return source.title.split('\n').last.trim();
  }

  Future<void> _playSourceResult(
    SourceResult chosen,
    MediaItem item,
    EpisodeItem? episode, {
    bool? hasCloudConnection,
  }) async {
    final cloudConnected = hasCloudConnection ?? await _hasCloudConnection();
    final releaseHint = _sourceReleaseHint(chosen);

    if (!chosen.isMagnet) {
      if (!mounted) return;
      setState(() {
        _resolving = true;
        _resolveProgress = null;
        _status = 'Opening direct stream…';
      });
      await _openPlayerUrl(
        chosen.resource,
        item,
        episode,
        source: chosen,
        releaseHint: releaseHint,
        expectedSizeBytes: chosen.sizeBytes,
        expectedVideoHash: chosen.videoHash,
      );
      return;
    }

    if (!cloudConnected) {
      if (!mounted) return;
      setState(() {
        _resolving = true;
        _resolveProgress = null;
        _status = 'Starting local P2P torrent stream…';
      });
      final preparation = PlaybackPreparation.current;
      final attempt = FreeP2pPlaybackTrace.instance.attemptFor(chosen);
      _localAttempt = attempt;
      late final String localUrl;
      try {
        localUrl = await LocalTorrentService.instance.resolve(
          chosen,
          onProgress: (message) {
            if (mounted && preparation?.isCancelled != true) {
              setState(() => _status = message);
            }
          },
          trace: attempt,
          // Android waits for slow magnet metadata until the torrent
          // answers or the user goes Back, instead of failing at 45 s.
          patientMetadata: _androidPlayback,
          isCancelled: () => preparation?.isCancelled == true,
        );
      } catch (error) {
        if (preparation?.isCancelled == true ||
            error is LocalTorrentCancelled) {
          throw const PlaybackPreparationCancelled();
        }
        // Only an answer about this torrent counts against it. An engine
        // that could not start or stopped answering says nothing about the
        // release, and a slow swarm is not a failure.
        if (isSourceSpecificTorrentFailure(error)) {
          unawaited(
            widget.sources.recordPlaybackOutcome(
              chosen,
              success: false,
              reason: error.toString(),
            ),
          );
        }
        rethrow;
      }
      if (preparation?.isCancelled == true) {
        // Back was pressed while the torrent was resolving. Do not open the
        // player for it, and do not leave its torrent attached.
        await _releaseAbandonedLocalStream(chosen);
        throw const PlaybackPreparationCancelled();
      }
      if (!mounted) return;
      setState(() => _status = 'P2P stream ready — opening player…');
      await _openPlayerUrl(
        localUrl,
        item,
        episode,
        source: chosen,
        releaseHint: releaseHint,
        expectedSizeBytes: chosen.sizeBytes,
        expectedVideoHash: chosen.videoHash,
      );
      return;
    }

    final cloud = await _chooseCloudProvider();
    if (cloud == null || !mounted) return;
    PlaybackPreparation.throwIfCurrentCancelled();
    if (cloud == CloudProvider.torbox) {
      await _sendSourceToTorBox(chosen, item, episode);
    } else if (cloud == CloudProvider.realDebrid) {
      await _sendSourceToRealDebrid(chosen, item, episode);
    } else if (cloud == CloudProvider.premiumize) {
      await _sendSourceToPremiumize(chosen, item, episode);
    } else {
      await _sendSourceToPikPak(chosen, item, episode);
    }
  }

  /// Whether a failed playback resolve is evidence against the torrent itself
  /// (the engine rejected it, or it has no usable info hash), rather than an
  /// engine, transport or timing problem.
  @visibleForTesting
  static bool isSourceSpecificTorrentFailure(Object error) {
    if (error is! LocalTorrentException) return false;
    final message = error.toString();
    return message.contains('Local torrent engine returned HTTP') ||
        message.contains('Local torrent engine: ') ||
        message.contains('did not include a usable BitTorrent info hash');
  }

  EpisodeItem? _episodeForPinnedRelease(
    MediaItem item,
    PinnedSourcePreference pinned,
  ) {
    if (item.kind != MediaKind.series || item.episodes.isEmpty) return null;
    final match = RegExp(r's(\d{1,2})e(\d{1,3})', caseSensitive: false)
        .firstMatch(pinned.label);
    if (match != null) {
      final season = int.tryParse(match.group(1)!);
      final number = int.tryParse(match.group(2)!);
      for (final episode in item.episodes) {
        if (episode.season == season && episode.episode == number) {
          return episode;
        }
      }
    }
    final selected = _selectedSeason;
    final episodes = item.episodes
        .where((episode) => selected == null || episode.season == selected)
        .toList()
      ..sort((a, b) => a.episode.compareTo(b.episode));
    return episodes.isNotEmpty ? episodes.first : item.episodes.first;
  }

  Future<void> _playPinnedRelease(
    MediaItem item, {
    EpisodeItem? episode,
  }) async {
    if (_resolving || !mounted) return;
    if (item.kind == MediaKind.series && episode == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No episode is available for this series.')),
      );
      return;
    }
    final pinKey = widget.sources.sourceTargetKey(item);
    final pinned = await widget.sources.getPinnedSourcePreference(pinKey);
    if (pinned == null || !mounted) return;
    setState(() {
      _resolving = true;
      _resolveProgress = null;
      _status = 'Finding pinned release: ${pinned.label}…';
    });
    try {
      final results = await widget.sources.resolve(item, episode: episode);
      if (!mounted) return;
      SourceResult? match;
      for (final result in results) {
        if (widget.sources.matchesPinned(
          result,
          pinned.identity,
          seriesWide: item.kind == MediaKind.series,
        )) {
          match = result;
          break;
        }
      }
      if (match == null) {
        setState(() {
          _resolving = false;
          _resolveProgress = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Pinned release is not being returned by the current source providers right now: ${pinned.label}',
            ),
          ),
        );
        return;
      }
      await _playSourceResult(match, item, episode);
    } catch (error) {
      _showPlayError(error);
    }
  }

  Future<void> _showNoSourcesDialog(
    MediaItem item, {
    EpisodeItem? episode,
  }) async {
    final configured = await widget.sources.getAddonUrls();
    final providersFailed = widget.sources.lastResolveHadProviderFailures(
      item,
      episode: episode,
    );
    if (!mounted) return;

    final openSources = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          configured.isEmpty
              ? 'No source providers configured'
              : providersFailed
                  ? 'Source providers did not respond'
                  : 'No sources found',
        ),
        content: Text(
          configured.isEmpty
              ? 'Configure a Stremio-compatible source provider. Direct HTTP streams play immediately, and torrent/magnet sources can use Orvix built-in local P2P engine on Windows, Android, Android TV and macOS. PikPak/TorBox are optional cloud paths.'
              : providersFailed
                  ? 'One or more source providers timed out or returned an error. This is usually temporary, so try again in a moment.'
                  : 'Your configured providers did not return a source for this title. You can manage providers or try again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Close'),
          ),
          if (configured.isNotEmpty)
            TextButton(
              onPressed: () {
                Navigator.pop(context, false);
                _findSourcesAndPlay(
                  item,
                  episode: episode,
                  forceRefresh: true,
                );
              },
              child: const Text('Try Again'),
            ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.extension_outlined),
            label: const Text('Configure Sources'),
          ),
        ],
      ),
    );

    if (openSources == true && mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            backgroundColor:
                desktopOr(DesktopColors.background, const Color(0xFF050806)),
            appBar: AppBar(title: const Text('Source Providers')),
            body: SourcesScreen(sources: widget.sources),
          ),
        ),
      );
    }
  }

  Future<CloudProvider?> _chooseCloudProvider() async {
    final preferred = await widget.cloudPreferences.getPreferred();
    final connected = <CloudProvider>[];
    if (await widget.pikpak.isSignedIn) connected.add(CloudProvider.pikpak);
    if (await widget.torbox.isConnected) connected.add(CloudProvider.torbox);
    if (await RealDebridService.instance.isConnected) connected.add(CloudProvider.realDebrid);
    if (await PremiumizeService.instance.isConnected) connected.add(CloudProvider.premiumize);
    if (connected.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Connect PikPak, TorBox, Real-Debrid or Premiumize first. Direct / Free sources play without a debrid account.')),
        );
      }
      return null;
    }
    if (connected.length == 1) return connected.first;
    if (!mounted) return connected.contains(preferred) ? preferred : connected.first;
    final chosen = await showDialog<CloudProvider>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Send source to'),
        content: const Text('Choose the connected cloud/debrid service Orvix should use for this source.'),
        actions: [
          for (final provider in connected)
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(context, provider),
              icon: Icon(provider == CloudProvider.torbox ? Icons.bolt_rounded : Icons.cloud_outlined),
              label: Text(provider.label),
            ),
        ],
      ),
    );
    if (chosen != null) await widget.cloudPreferences.setPreferred(chosen);
    return chosen;
  }

  Future<void> _sendSourceToRealDebrid(SourceResult chosen, MediaItem item, EpisodeItem? episode) async {
    if (!mounted) return;
    setState(() { _resolving=true; _resolveProgress=null; _status='Preparing source with Real-Debrid…'; });
    final url=await RealDebridService.instance.resolveMagnet(chosen.resource,fileIndex:chosen.torrentFileIndex,fileNameHint:chosen.fileNameHint);
    if (!mounted) return;
    await _openPlayerUrl(url,item,episode,source:chosen,releaseHint:_sourceReleaseHint(chosen),expectedSizeBytes:chosen.sizeBytes,expectedVideoHash:chosen.videoHash,useLocalMediaBridge:true);
  }

  Future<void> _sendSourceToPremiumize(SourceResult chosen, MediaItem item, EpisodeItem? episode) async {
    if (!mounted) return;
    setState(() { _resolving=true; _resolveProgress=null; _status='Preparing source with Premiumize…'; });
    final url=await PremiumizeService.instance.resolveMagnet(chosen.resource,fileIndex:chosen.torrentFileIndex,fileNameHint:chosen.fileNameHint);
    if (!mounted) return;
    await _openPlayerUrl(url,item,episode,source:chosen,releaseHint:_sourceReleaseHint(chosen),expectedSizeBytes:chosen.sizeBytes,expectedVideoHash:chosen.videoHash,useLocalMediaBridge:true);
  }

  Future<void> _sendSourceToTorBox(
    SourceResult chosen,
    MediaItem item,
    EpisodeItem? episode,
  ) async {
    if (!mounted) return;
    setState(() {
      _resolving = true;
      _resolveProgress = .02;
      _status = 'Sending ${chosen.quality ?? 'source'} to TorBox…';
    });
    final taskName =
        episode == null ? item.title : '${item.title} ${episode.label}';
    final added = await widget.torbox.addResource(
      chosen.resource,
      name: taskName,
    );
    for (var attempt = 0; attempt < 90; attempt++) {
      if (!mounted) return;
      PlaybackPreparation.throwIfCurrentCancelled();
      if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 2));
      PlaybackPreparation.throwIfCurrentCancelled();
      final cloudItem = await widget.torbox.getItem(
        added.kind,
        added.id,
        fresh: true,
      );
      if (cloudItem == null) continue;
      setState(() {
        _resolveProgress =
            (cloudItem.progress / 100).clamp(0.0, 1.0).toDouble();
        _status = cloudItem.isReady
            ? 'TorBox is ready — opening player…'
            : 'TorBox • ${cloudItem.progress.toStringAsFixed(0)}%${cloudItem.state.isEmpty ? '' : ' • ${cloudItem.state}'}';
      });
      if (cloudItem.isError)
        throw TorBoxException('TorBox: ${cloudItem.state}');
      if (!cloudItem.isReady) continue;
      final file = widget.torbox.choosePlayableFile(
        cloudItem,
        fileNameHint: chosen.fileNameHint,
        fileIndex: chosen.torrentFileIndex,
      );
      if (file == null)
        throw const TorBoxException(
          'TorBox finished, but no playable video file was found.',
        );
      final url = await widget.torbox.requestDownloadUrl(cloudItem, file);
      await _openPlayerUrl(
        url,
        item,
        episode,
        source: chosen,
        releaseHint: file.identityPath,
        expectedSizeBytes: file.size,
        expectedVideoHash: chosen.videoHash,
        useLocalMediaBridge: true,
        torBoxItem: cloudItem,
        torBoxVideoFile: file,
      );
      return;
    }
    throw const TorBoxException(
      'TorBox is still preparing this source. Open Clouds to check its progress.',
    );
  }

  Future<void> _sendSourceToPikPak(
    SourceResult chosen,
    MediaItem item,
    EpisodeItem? episode,
  ) async {
    if (!mounted) return;
    setState(() {
      _resolving = true;
      _resolveProgress = .02;
      _status = 'Sending ${chosen.quality ?? 'source'} to PikPak…';
    });

    final taskName = episode == null
        ? '${item.title}${item.year == null ? '' : ' (${_extractYear(item.year!) ?? item.year!})'}'
        : '${item.title} ${episode.label}';
    final added = await widget.transfer.addResource(
      chosen.resource,
      name: taskName,
    );

    if (added.taskId != null) {
      await _waitForTask(
        added.taskId!,
        initialFileId: added.fileId,
        item: item,
        episode: episode,
        source: chosen,
      );
      return;
    }

    if (added.fileId != null &&
        await _tryOpenFileId(
          added.fileId!,
          item,
          episode,
          source: chosen,
        )) {
      return;
    }

    await _waitForLibraryMatch(
      item,
      episode: episode,
      source: chosen,
    );
  }

  Future<void> _waitForTask(
    String taskId, {
    required MediaItem item,
    EpisodeItem? episode,
    String? initialFileId,
    SourceResult? source,
  }) async {
    var fileId = initialFileId;
    for (var attempt = 0; attempt < 45; attempt++) {
      if (!mounted) return;
      PlaybackPreparation.throwIfCurrentCancelled();
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      PlaybackPreparation.throwIfCurrentCancelled();

      final status = await widget.transfer.getTaskStatus(taskId);
      fileId = status.fileId ?? fileId;
      final progress = (status.progress / 100).clamp(0.0, 1.0).toDouble();
      setState(() {
        _resolveProgress = progress;
        _status = status.isComplete
            ? 'PikPak finished preparing the cloud item…'
            : 'PikPak cloud task • ${status.progress.round()}%';
      });

      if (status.isError) {
        throw PikPakTransferException(
          status.message?.trim().isNotEmpty == true
              ? status.message!
              : 'PikPak cloud task failed.',
        );
      }

      if (status.isComplete) {
        setState(() {
          _resolveProgress = 1;
          _status = 'Ready — opening player…';
        });
        if (fileId != null &&
            await _tryOpenFileId(
              fileId,
              item,
              episode,
              source: source,
            )) {
          return;
        }
        for (var scan = 0; scan < 5; scan++) {
          final match = await _findInPikPak(item, episode: episode);
          if (match != null) {
            await _openPikPakFile(
              match,
              item,
              episode,
              source: source,
            );
            return;
          }
          await Future<void>.delayed(const Duration(seconds: 2));
        }
        throw const PikPakTransferException(
          'PikPak completed the task but the playable video is not visible yet.',
        );
      }
    }

    if (!mounted) return;
    setState(() {
      _resolving = false;
      _resolveProgress = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'The PikPak task is still running. You can check it again shortly.',
        ),
      ),
    );
  }

  Future<void> _waitForLibraryMatch(
    MediaItem item, {
    EpisodeItem? episode,
    SourceResult? source,
  }) async {
    for (var attempt = 1; attempt <= 18; attempt++) {
      if (!mounted) return;
      PlaybackPreparation.throwIfCurrentCancelled();
      setState(() {
        _resolveProgress = (.05 + attempt / 20).clamp(0, .94).toDouble();
        _status = 'Waiting for the new PikPak file… ${attempt * 5}s';
      });
      await Future<void>.delayed(const Duration(seconds: 5));
      PlaybackPreparation.throwIfCurrentCancelled();
      final match = await _findInPikPak(item, episode: episode);
      if (match != null) {
        await _openPikPakFile(
          match,
          item,
          episode,
          source: source,
        );
        return;
      }
    }

    if (!mounted) return;
    setState(() {
      _resolving = false;
      _resolveProgress = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Added to PikPak. It is still preparing; check My PikPak shortly.',
        ),
      ),
    );
  }

  Future<SourceResult?> _chooseSource(
    List<SourceResult> results,
    MediaItem item,
    EpisodeItem? episode, {
    FreeP2pLiveProbeService? probeSession,
    SourceResolutionFeed? feed,
    bool? knownCloudConnection,
  }) async {
    // Same eligibility as Normal Play and playback: Free P2P ranking and live
    // probing apply only when no cloud/debrid provider is connected. A play
    // action that already checked passes its answer in.
    final hasCloudConnection =
        knownCloudConnection ?? await _hasCloudConnection();
    // The list is shown again after a player closed: a later Re-check may
    // probe again.
    probeSession?.resumeAfterPlayback();

    if (PlatformProfile.isAndroidTv) {
      if (!mounted) return null;
      return Navigator.of(context).push<SourceResult>(
        PageRouteBuilder<SourceResult>(
          transitionDuration: const Duration(milliseconds: 180),
          reverseTransitionDuration: const Duration(milliseconds: 140),
          pageBuilder: (_, animation, __) => FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
            ),
            child: TvSourceBrowserScreen(
              sources: widget.sources,
              item: item,
              episode: episode,
              resultsFuture: Future.value(results),
              preferFreeP2p: !hasCloudConnection,
              probeSession: probeSession,
            ),
          ),
        ),
      );
    }
    var priority = await widget.sources.getPriorityOrder();
    var resultLimit = await widget.sources.getResultLimit();
    var compatibilityOnly = false;
    var smoothRanking = false;
    var freeStreamingRanking = !hasCloudConnection;
    final pinKey = widget.sources.sourceTargetKey(item, episode: episode);
    final seriesWidePin = item.kind == MediaKind.series;
    var pinnedIdentity = await widget.sources.getPinnedSourceIdentity(pinKey);
    if (!mounted) return null;

    final liveProbe = probeSession ??
        FreeP2pLiveProbeService(
          mediaDuration: FreeP2pLiveProbeService.parseMediaRuntime(item.runtime),
        );
    final ownsProbeSession = probeSession == null;
    var liveProbeStarted = liveProbe.hasAnyResult;
    var rankingRecorded = false;

    Future<void> customizePriority(
      BuildContext dialogContext,
      StateSetter setSheetState,
    ) async {
      final working = [...priority];
      final saved = await showDialog<List<SourceSortCriterion>>(
        context: dialogContext,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Source priority'),
            content: SizedBox(
              width: (MediaQuery.sizeOf(dialogContext).width - 80)
                  .clamp(260.0, 430.0)
                  .toDouble(),
              height: 300,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Drag criteria into the order you want. #1 has the highest priority.',
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: ReorderableListView.builder(
                      buildDefaultDragHandles: DesktopDragHandle.usesDefault,
                      itemCount: working.length,
                      onReorder: (oldIndex, newIndex) {
                        setDialogState(() {
                          if (newIndex > oldIndex) newIndex--;
                          final item = working.removeAt(oldIndex);
                          working.insert(newIndex, item);
                        });
                      },
                      itemBuilder: (context, index) {
                        final criterion = working[index];
                        return ListTile(
                          key: ValueKey(criterion.name),
                          leading: CircleAvatar(child: Text('${index + 1}')),
                          title: Text(
                            criterion.label,
                            style: TextStyle(fontWeight: labelWeight),
                          ),
                          trailing: DesktopDragHandle(
                            index: index,
                            child: const Icon(Icons.drag_indicator_rounded),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, [
                  ...SourceProviderService.defaultPriority,
                ]),
                child: const Text('Reset default'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, working),
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
      if (saved != null) {
        await widget.sources.setPriorityOrder(saved);
        setSheetState(() => priority = saved);
      }
    }

    // Providers that are still answering add rows to the open list. Rows are
    // re-ranked in place; the list keeps its scroll position.
    BuildContext? openSheetContext;
    StateSetter? refreshSheet;
    void onProvidersAnswered() {
      final sheet = openSheetContext;
      if (sheet != null && sheet.mounted) refreshSheet?.call(() {});
    }

    final initialResults = results;
    feed?.addListener(onProvidersAnswered);
    final selected = await showModalBottomSheet<SourceResult>(
      context: context,
      backgroundColor:
          desktopOr(DesktopColors.surface, const Color(0xFF090D0B)),
      barrierColor: Colors.black.withValues(alpha: .68),
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      clipBehavior: Clip.antiAlias,
      shape: desktopOr(
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(DesktopMetrics.panelRadius),
          ),
          side: BorderSide(color: DesktopColors.controlHover),
        ),
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      constraints: const BoxConstraints(maxWidth: 1080),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          openSheetContext = sheetContext;
          refreshSheet = setSheetState;
          final results = feed == null || feed.value.results.isEmpty
              ? initialResults
              : feed.value.results;
          final providersComplete = feed == null || feed.value.complete;
          // Android Mobile never starts a background torrent check: the list
          // is usable at once, rows keep the static Free P2P order, and no
          // probe session competes with the stream the user then chooses.
          // The desktop check starts once every provider has answered.
          if (freeStreamingRanking &&
              !liveProbeStarted &&
              !_androidPlayback &&
              providersComplete) {
            liveProbeStarted = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              unawaited(
                liveProbe
                    .probeTopCandidates(
                      results,
                      widget.sources,
                      onUpdate: () {
                        if (sheetContext.mounted) {
                          setSheetState(() {});
                        }
                      },
                    )
                    .catchError((_) {}),
              );
            });
          }

          final sheetWidth = MediaQuery.sizeOf(context).width;
          final compactSheet = sheetWidth < 680;
          final desktopSheet = PlatformProfile.isDesktop && !compactSheet;
          final ranked = freeStreamingRanking
              ? liveProbe.rank(results, widget.sources)
              : smoothRanking
                  ? widget.sources.sortForSmoothPlayback(results)
                  : widget.sources.sortResults(results, priority);
          final filtered = compatibilityOnly
              ? ranked
                  .where((result) => result.compatibilityFriendly)
                  .toList(growable: false)
              : [...ranked];
          final compatibilityHiddenCount = ranked.length - filtered.length;

          var ordered = [...filtered];
          if (pinnedIdentity != null) {
            bool isPinnedResult(SourceResult result) =>
                widget.sources.matchesPinned(
                  result,
                  pinnedIdentity,
                  seriesWide: seriesWidePin,
                );
            if (freeStreamingRanking) {
              // A pin stays on top unless it was just confirmed unplayable
              // while another torrent is confirmed live.
              ordered = liveProbe.applyPinnedPreference(
                ordered,
                isPinnedResult,
              );
            } else {
              final pinnedIndex = ordered.indexWhere(isPinnedResult);
              if (pinnedIndex > 0) {
                final pinned = ordered.removeAt(pinnedIndex);
                ordered.insert(0, pinned);
              }
            }
          }

          final totalAfterFilter = ordered.length;
          final sorted = resultLimit > 0 && ordered.length > resultLimit
              ? ordered.take(resultLimit).toList(growable: false)
              : ordered;
          final limitHiddenCount = totalAfterFilter - sorted.length;
          final best = sorted.isEmpty ? null : sorted.first;
          if (!rankingRecorded && providersComplete) {
            rankingRecorded = true;
            SourceRankingSnapshot.record(
              SourceRankingSnapshot.capture(
                sources: widget.sources,
                target: _rankingTarget(item, episode),
                resolved: results,
                displayed: sorted,
                mode: freeStreamingRanking
                    ? 'freeP2p'
                    : smoothRanking
                        ? 'smooth'
                        : 'priority',
                priority: priority,
                cloudConnected: hasCloudConnection,
                compatibilityOnly: compatibilityOnly,
                resultLimit: resultLimit,
                isPinned: (source) => widget.sources.matchesPinned(
                  source,
                  pinnedIdentity,
                  seriesWide: seriesWidePin,
                ),
                liveProbe: liveProbe,
              ),
            );
          }
          final color = Theme.of(context).colorScheme;
          final priorityText =
              priority.map((e) => e.label.toLowerCase()).join(' → ');
          final rankingText = freeStreamingRanking
              ? 'Free P2P: live data now → first byte → real speed vs bitrate → live peers → history → provider seeds → exact file → size; quality only breaks ties'
              : smoothRanking
                  ? 'Smooth: compatibility → 1080/720 → efficient codec → seeders → smaller files → cache'
                  : 'Default: $priorityText';
          final summaryParts = <String>[
            resultLimit > 0
                ? 'Showing ${sorted.length} of $totalAfterFilter results'
                : '${sorted.length} result${sorted.length == 1 ? '' : 's'} shown',
            if (freeStreamingRanking) 'free P2P ranking on',
            if (smoothRanking) 'smooth ranking on',
            if (compatibilityHiddenCount > 0)
              '$compatibilityHiddenCount risky hidden',
            if (limitHiddenCount > 0) '$limitHiddenCount beyond limit',
          ];

          final liveSummary =
              freeStreamingRanking ? liveProbe.summary(results).text : null;

          Widget quickPlayButton(SourceResult source) {
            // Quick Play in Free P2P only launches a torrent that is confirmed
            // live, pinned or not. Every row stays selectable for a manual
            // choice, including an unconfirmed pin.
            final pinned = widget.sources.matchesPinned(source, pinnedIdentity);
            // Android: Quick Play is a manual choice and never waits for a
            // live check. Other platforms keep their live-check gate.
            final waitingForProbe = freeStreamingRanking &&
                !_androidPlayback &&
                !liveProbe.quickPlayAllowed(source);
            final checking = freeStreamingRanking && liveProbe.isRunning;
            return FilledButton.tonalIcon(
              onPressed: waitingForProbe
                  ? null
                  : () {
                      liveProbe.freezeRanking(results, widget.sources);
                      Navigator.pop(sheetContext, source);
                    },
              icon: Icon(
                waitingForProbe
                    ? Icons.radar_rounded
                    : Icons.play_arrow_rounded,
              ),
              label: Text(
                waitingForProbe
                    ? checking
                        ? 'Checking live…'
                        : 'No live source'
                    : pinned
                        ? 'Play pinned'
                        : 'Quick Play ${source.quality ?? ''}'.trim(),
              ),
              style: FilledButton.styleFrom(
                padding: EdgeInsets.symmetric(
                  horizontal: compactSheet ? 14 : 18,
                  vertical: compactSheet ? 10 : 12,
                ),
              ),
            );
          }

          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height *
                  (desktopSheet ? .88 : .84),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  compactSheet ? 16 : 22,
                  4,
                  compactSheet ? 16 : 22,
                  24,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Choose source',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleLarge
                                    ?.copyWith(
                                      fontWeight: headingWeight,
                                      letterSpacing: -.35,
                                    ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                episode == null
                                    ? item.title
                                    : '${item.title} • ${episode.label}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: desktopOr(
                                    DesktopColors.textMuted,
                                    const Color(0xFF98A19A),
                                  ),
                                  fontSize: desktopOr(13, 12),
                                  fontWeight: desktopOr(
                                    FontWeight.w500,
                                    FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (desktopSheet && best != null)
                          quickPlayButton(best),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      summaryParts.join(' • '),
                      style: TextStyle(color: color.onSurfaceVariant),
                    ),
                    if (!providersComplete) ...[
                      const SizedBox(height: 4),
                      Row(
                        key: const ValueKey('source-picker-more-providers'),
                        children: [
                          Icon(
                            Icons.cloud_sync_rounded,
                            size: 16,
                            color: color.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Checking more providers… '
                              '${feed.value.completedProviders} of '
                              '${feed.value.totalProviders} answered',
                              style: TextStyle(
                                color: color.onSurfaceVariant,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilterChip(
                          showCheckmark: false,
                          selected: freeStreamingRanking,
                          avatar: Icon(
                            Icons.bolt_rounded,
                            size: 18,
                            color: chipIconColor(
                              selected: freeStreamingRanking,
                            ),
                          ),
                          label: const Text('Free P2P'),
                          tooltip:
                              'Rank viable sources by broad device compatibility, exact file routing, swarm health and practical size. Resolution is not a priority.',
                          onSelected: (value) => setSheetState(() {
                            freeStreamingRanking = value;
                            if (value) smoothRanking = false;
                          }),
                        ),
                        FilterChip(
                          showCheckmark: false,
                          selected: compatibilityOnly,
                          avatar: Icon(
                            compatibilityOnly
                                ? Icons.verified_rounded
                                : Icons.verified_outlined,
                            size: 18,
                            color: chipIconColor(selected: compatibilityOnly),
                          ),
                          label: const Text('Compatibility'),
                          tooltip:
                              'Hide known-risk formats such as AV1, 8K, Hi10P and Dolby Vision-only releases.',
                          onSelected: (value) =>
                              setSheetState(() => compatibilityOnly = value),
                        ),
                        FilterChip(
                          showCheckmark: false,
                          selected: smoothRanking,
                          avatar: Icon(
                            smoothRanking
                                ? Icons.speed_rounded
                                : Icons.speed_outlined,
                            size: 18,
                            color: chipIconColor(selected: smoothRanking),
                          ),
                          label: const Text('Smooth'),
                          tooltip:
                              'Prioritize compatible, efficient and healthy sources.',
                          onSelected: (value) => setSheetState(() {
                            smoothRanking = value;
                            if (value) freeStreamingRanking = false;
                          }),
                        ),
                        if (!PlatformProfile.isAndroidMobile)
                          OutlinedButton.icon(
                            onPressed: () =>
                                customizePriority(sheetContext, setSheetState),
                            icon: const Icon(Icons.tune_rounded),
                            label: const Text('Sort'),
                          ),
                      ],
                    ),
                    if (PlatformProfile.isAndroidMobile) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: () =>
                                customizePriority(sheetContext, setSheetState),
                            icon: const Icon(Icons.tune_rounded),
                            label: const Text('Sort'),
                          ),
                          if (best != null) ...[
                            const SizedBox(width: 10),
                            Flexible(child: quickPlayButton(best)),
                          ],
                        ],
                      ),
                    ] else if (best != null && !desktopSheet) ...[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: quickPlayButton(best),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: desktopOr(
                        DesktopStyle.row,
                        BoxDecoration(
                          color: color.primaryContainer.withValues(alpha: .22),
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.sort_rounded,
                            size: 18,
                            color: color.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              rankingText,
                              style: TextStyle(
                                color: desktopOr(
                                  DesktopColors.textMuted,
                                  color.primary,
                                ),
                                fontSize: desktopOr(12.5, 12),
                                fontWeight: desktopOr(
                                  FontWeight.w500,
                                  FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (liveSummary != null) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              liveProbe.noLiveConfirmed
                                  ? LocalTorrentService
                                              .instance.engineStartFailure ==
                                          null
                                      ? '$liveSummary\nNo source delivered live data. Choose one manually or re-check.'
                                      : '$liveSummary\n${LocalTorrentService.instance.engineStartFailure} Re-check to try again.'
                                  : liveSummary,
                              style: TextStyle(
                                color: color.onSurfaceVariant,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Copy live-check report',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.content_copy_rounded,
                                size: 18),
                            onPressed: () => unawaited(
                              Clipboard.setData(
                                ClipboardData(
                                  text: <String>[
                                    liveProbe.diagnosticReport(results),
                                    if (SourceRankingSnapshot.latest != null)
                                      SourceRankingSnapshot.latest!.toReport(),
                                    FreeP2pPlaybackTrace.instance.report(),
                                  ].join('\n'),
                                ),
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: liveProbe.isRunning
                                ? null
                                : () => setSheetState(() {
                                      liveProbe.clear();
                                      liveProbeStarted = false;
                                    }),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Re-check'),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (!PlatformProfile.isDesktop) const Divider(height: 1),
                    Expanded(
                      child: ListView.separated(
                        itemCount: sorted.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final result = sorted[index];
                          final isPinned = widget.sources.matchesPinned(
                            result,
                            pinnedIdentity,
                            seriesWide: seriesWidePin,
                          );
                          final health = freeStreamingRanking
                              ? liveProbe.healthFor(result)
                              : null;
                          final healthMetrics = health?.metrics;
                          final statusLabel = isPinned
                              ? health != null
                                  ? 'Pinned • ${health.label}'
                                  : 'Pinned'
                              : health != null
                                  ? health.label
                                  : index == 0 && smoothRanking
                                      ? 'Smooth'
                                      : null;
                          // Provider seeds are a snapshot from the addon, not
                          // proof the torrent is usable; live numbers come
                          // from the probe.
                          final providerText =
                              '${result.provider}${result.isMagnet ? ' • torrent / P2P' : ' • direct URL'}'
                              '${freeStreamingRanking && result.isMagnet && result.seeders != null ? ' • ${result.seeders} seeders reported' : ''}'
                              '${healthMetrics == null ? '' : ' • $healthMetrics'}'
                              '${result.compatibilityFriendly ? '' : ' • ⚠ compatibility risk'}';

                          if (compactSheet) {
                            return DesktopRow(
                              builder: (focusNode) => InkWell(
                                focusNode: focusNode,
                                borderRadius: BorderRadius.circular(14),
                                focusColor: desktopOr(Colors.transparent, null),
                                hoverColor: desktopOr(Colors.transparent, null),
                                onTap: () {
                                  liveProbe.freezeRanking(results, widget.sources);
                                  Navigator.pop(sheetContext, result);
                                },
                                child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 10),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (PlatformProfile.isDesktop)
                                        _DesktopQualityBadge(result.quality)
                                      else
                                        CircleAvatar(
                                          radius: 23,
                                          child: Text(
                                            result.quality
                                                    ?.replaceAll('P', '') ??
                                                '—',
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w900,
                                            ),
                                          ),
                                        ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              result.title,
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(height: 1.35),
                                            ),
                                            const SizedBox(height: 5),
                                            Text(
                                              providerText,
                                              style: TextStyle(
                                                color: color.onSurfaceVariant,
                                                fontSize: 12,
                                              ),
                                            ),
                                            if (statusLabel != null) ...[
                                              const SizedBox(height: 6),
                                              Align(
                                                alignment: Alignment.centerLeft,
                                                child: Chip(
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  avatar: isPinned
                                                      ? const Icon(
                                                          Icons.push_pin_rounded,
                                                          size: 15,
                                                        )
                                                      : null,
                                                  label: Text(statusLabel),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: isPinned
                                            ? 'Unpin source'
                                            : 'Pin source',
                                        icon: Icon(
                                          isPinned
                                              ? Icons.push_pin_rounded
                                              : Icons.push_pin_outlined,
                                          color: isPinned
                                              ? desktopOr(
                                                  DesktopColors.primary, null)
                                              : null,
                                        ),
                                        onPressed: () async {
                                          if (isPinned) {
                                            await widget.sources
                                                .unpinSource(pinKey);
                                            if (!context.mounted) return;
                                            setSheetState(
                                              () => pinnedIdentity = null,
                                            );
                                          } else {
                                            await widget.sources.pinSource(
                                              pinKey,
                                              result,
                                              seriesWide: seriesWidePin,
                                            );
                                            final identity =
                                                widget.sources.sourceIdentity(
                                              result,
                                              seriesWide: seriesWidePin,
                                            );
                                            if (!context.mounted) return;
                                            setSheetState(
                                              () => pinnedIdentity = identity,
                                            );
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }

                          final rowRadius = BorderRadius.circular(
                            desktopOr(DesktopMetrics.controlRadius, 15),
                          );
                          return DesktopRow(
                            builder: (focusNode) => Material(
                              color: desktopOr(
                                DesktopColors.card,
                                const Color(0xFF0C110E),
                              ),
                              borderRadius: rowRadius,
                              child: InkWell(
                                focusNode: focusNode,
                                borderRadius: rowRadius,
                                focusColor: desktopOr(Colors.transparent, null),
                                hoverColor: desktopOr(Colors.transparent, null),
                                onTap: () {
                                  liveProbe.freezeRanking(results, widget.sources);
                                  Navigator.pop(sheetContext, result);
                                },
                                child: Container(
                                  decoration: PlatformProfile.isDesktop
                                      ? null
                                      : BoxDecoration(
                                          borderRadius: rowRadius,
                                          border: Border.all(
                                            color: isPinned
                                                ? const Color(0x66B9FF45)
                                                : Colors.white
                                                    .withValues(alpha: .08),
                                          ),
                                        ),
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    leading: PlatformProfile.isDesktop
                                        ? _DesktopQualityBadge(result.quality)
                                        : CircleAvatar(
                                            radius: 25,
                                            backgroundColor:
                                                const Color(0xFF263B18),
                                            foregroundColor:
                                                const Color(0xFFDCFFAA),
                                            child: Text(
                                              result.quality
                                                      ?.replaceAll('P', '') ??
                                                  '—',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w900,
                                              ),
                                            ),
                                          ),
                                    title: Text(
                                      result.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        height: 1.38,
                                        fontSize: desktopOr(14.5, null),
                                      ),
                                    ),
                                    subtitle: Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        providerText,
                                        style: TextStyle(
                                          color: desktopOr(
                                            DesktopColors.textMuted,
                                            const Color(0xFFAAB3AC),
                                          ),
                                        ),
                                      ),
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (statusLabel != null)
                                          Chip(
                                            avatar: isPinned
                                                ? const Icon(
                                                    Icons.push_pin_rounded,
                                                    size: 16,
                                                  )
                                                : null,
                                            label: Text(statusLabel),
                                          ),
                                        const SizedBox(width: 4),
                                        IconButton(
                                          tooltip: isPinned
                                              ? 'Unpin source'
                                              : 'Pin source',
                                          icon: Icon(
                                            isPinned
                                                ? Icons.push_pin_rounded
                                                : Icons.push_pin_outlined,
                                            color: isPinned
                                                ? desktopOr(
                                                    DesktopColors.primary, null)
                                                : null,
                                          ),
                                          onPressed: () async {
                                            if (isPinned) {
                                              await widget.sources
                                                  .unpinSource(pinKey);
                                              if (!context.mounted) return;
                                              setSheetState(
                                                () => pinnedIdentity = null,
                                              );
                                            } else {
                                              await widget.sources.pinSource(
                                                pinKey,
                                                result,
                                                seriesWide: seriesWidePin,
                                              );
                                              final identity =
                                                  widget.sources.sourceIdentity(
                                                result,
                                                seriesWide: seriesWidePin,
                                              );
                                              if (!context.mounted) return;
                                              setSheetState(
                                                () => pinnedIdentity = identity,
                                              );
                                            }
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ).whenComplete(() {
      feed?.removeListener(onProvidersAnswered);
      openSheetContext = null;
    });

    if (selected != null && freeStreamingRanking) {
      await liveProbe.prepareForPlayback(selected);
    } else if (ownsProbeSession) {
      await liveProbe.release();
    }
    return selected;
  }

  static String _rankingTarget(MediaItem item, EpisodeItem? episode) =>
      episode == null
          ? '${item.kind.name}:${item.id}'
          : '${item.kind.name}:${item.id}:${episode.season}:${episode.episode}';

  Future<TorBoxItem?> _findInTorBox(
    MediaItem item, {
    EpisodeItem? episode,
  }) async {
    final items = await widget.torbox.listTorrents();
    TorBoxItem? best;
    var score = -1;
    for (final entry in items.where((e) => e.isReady)) {
      final s = _matchScore(entry.name, item, episode: episode);
      if (s > score) {
        score = s;
        best = entry;
      }
    }
    return score >= 85 ? best : null;
  }

  Future<void> _openTorBoxItem(
    TorBoxItem cloudItem,
    MediaItem item,
    EpisodeItem? episode,
  ) async {
    final file = widget.torbox.choosePlayableFile(
      cloudItem,
      fileNameHint: episode?.label,
    );
    if (file == null)
      throw const TorBoxException('No playable video file found in TorBox.');
    final url = await widget.torbox.requestDownloadUrl(cloudItem, file);
    await _openPlayerUrl(
      url,
      item,
      episode,
      releaseHint: file.identityPath,
      expectedSizeBytes: file.size,
      useLocalMediaBridge: true,
      torBoxItem: cloudItem,
      torBoxVideoFile: file,
    );
  }

  Future<PikPakFile?> _findInPikPak(
    MediaItem item, {
    EpisodeItem? episode,
  }) async {
    if (!await widget.pikpak.isSignedIn) return null;

    final folders = <String>[''];
    var scanned = 0;
    PikPakFile? bestMatch;
    var bestScore = -1;

    while (folders.isNotEmpty && scanned < 1200) {
      final folder = folders.removeAt(0);
      final files = await widget.pikpak.listFiles(parentId: folder);

      for (final file in files) {
        scanned++;
        if (file.isFolder) {
          if (folders.length < 100) folders.add(file.id);
          continue;
        }
        if (!_looksLikeVideo(file)) continue;

        final score = _matchScore(file.name, item, episode: episode);
        if (score > bestScore) {
          bestScore = score;
          bestMatch = file;
        }
      }
    }

    // Do not guess. Only strong matches are allowed to auto-play.
    return bestScore >= 85 ? bestMatch : null;
  }

  int _matchScore(String fileName, MediaItem item, {EpisodeItem? episode}) {
    final normalizedName = _normalize(fileName);
    final nameTokens =
        normalizedName.split(' ').where((e) => e.isNotEmpty).toSet();
    final normalizedTitle = _normalize(item.title);
    final titleTokens =
        normalizedTitle.split(' ').where((e) => e.isNotEmpty).toList();
    final meaningful = titleTokens
        .where((word) => !_weakTitleWords.contains(word))
        .toList(growable: false);
    final paddedName = ' $normalizedName ';
    final exactTitlePhrase = paddedName.contains(' $normalizedTitle ');

    if (!exactTitlePhrase) {
      final requiredTokens = meaningful.isEmpty ? titleTokens : meaningful;
      if (requiredTokens.isEmpty) return -1;

      // This is intentionally strict: every meaningful title token must exist.
      // It prevents e.g. "The Whisper Man" from matching "Spider-Man Noir".
      if (!requiredTokens.every(nameTokens.contains)) return -1;
      if (requiredTokens.length == 1 &&
          !nameTokens.contains(requiredTokens.first)) {
        return -1;
      }
    }

    if (episode != null) {
      if (!_matchesEpisode(normalizedName, episode)) return -1;
    } else if (item.kind == MediaKind.movie &&
        RegExp(r'\bs\d{1,2}e\d{1,3}\b').hasMatch(normalizedName)) {
      return -1;
    }

    final targetYear = item.year == null ? null : _extractYear(item.year!);
    final fileYears = RegExp(r'\b(?:19|20)\d{2}\b')
        .allMatches(normalizedName)
        .map((m) => m.group(0)!)
        .toSet();

    if (targetYear != null &&
        fileYears.isNotEmpty &&
        !fileYears.contains(targetYear)) {
      return -1;
    }

    var score = exactTitlePhrase ? 110 : 90;
    if (targetYear != null && fileYears.contains(targetYear)) score += 20;
    if (episode != null) score += 25;

    final lower = fileName.toLowerCase();
    if (lower.contains('2160p') || lower.contains('4k')) {
      score += 4;
    } else if (lower.contains('1080p')) {
      score += 3;
    } else if (lower.contains('720p')) {
      score += 2;
    }
    return score;
  }

  bool _matchesEpisode(String normalizedName, EpisodeItem episode) {
    final s = episode.season;
    final e = episode.episode;
    final ss = s.toString().padLeft(2, '0');
    final ee = e.toString().padLeft(2, '0');
    final variants = <String>{
      's${s}e$e',
      's${s}e$ee',
      's${ss}e$e',
      's${ss}e$ee',
      '${s}x$e',
      '${s}x$ee',
      'season $s episode $e',
      'season $s episode $ee',
    };
    final padded = ' $normalizedName ';
    return variants.any((value) => padded.contains(' $value '));
  }

  bool _looksLikeVideo(PikPakFile file) {
    final mime = file.mimeType?.toLowerCase().trim();
    if (mime != null && mime.isNotEmpty) {
      if (mime.startsWith('video/')) return true;
      if (!mime.contains('octet-stream')) return false;
    }

    final name = file.name.toLowerCase();
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return true;
    return _videoExtensions.contains(name.substring(dot + 1));
  }

  Future<bool> _tryOpenFileId(
    String fileId,
    MediaItem item,
    EpisodeItem? episode, {
    SourceResult? source,
  }) async {
    try {
      final windowsAi =
          Platform.isWindows && await AiSinhalaPreferencesService.isEnabled();
      if (windowsAi && mounted) {
        setState(() {
          _resolving = true;
          _resolveProgress = null;
          _status =
              'AI Sinhala • requesting the original PikPak container…';
        });
      }

      final url = await widget.transfer.fetchPlayableUrl(
        fileId,
        preferOriginal: windowsAi,
      );
      unawaited(
        AiSinhalaTraceService.write(
          'pikpak-file-id originalRequested=$windowsAi '
          'resolved=${url != null && url.isNotEmpty} '
          'host=${AiSinhalaTraceService.safeHost(url)}',
        ),
      );
      if (url == null || url.isEmpty) {
        if (windowsAi) {
          throw const PikPakTransferException(
            'PikPak did not expose the original video container. Only a provider rendition/transcode is available, so Orvix cannot safely recover embedded subtitles or an exact-file hash.',
          );
        }
        return false;
      }

      await _openPlayerUrl(
        url,
        item,
        episode,
        source: source,
        releaseHint: source?.fileNameHint,
        expectedSizeBytes: source?.sizeBytes,
        expectedVideoHash: source?.videoHash,
        useLocalMediaBridge: true,
      );
      return true;
    } catch (_) {
      if (source != null) rethrow;
      return false;
    }
  }

  Future<void> _openPikPakFile(
    PikPakFile file,
    MediaItem item,
    EpisodeItem? episode, {
    SourceResult? source,
  }) async {
    if (!mounted) return;

    final windowsAi =
        Platform.isWindows && await AiSinhalaPreferencesService.isEnabled();
    setState(() {
      _resolving = true;
      _resolveProgress = null;
      _status = windowsAi
          ? 'AI Sinhala • resolving the original PikPak container…'
          : 'Resolving PikPak streaming URL…';
    });

    final url = await widget.transfer.fetchPlayableUrl(
          file.id,
          preferOriginal: windowsAi,
        ) ??
        (windowsAi ? null : file.webContentLink);
    unawaited(
      AiSinhalaTraceService.write(
        'pikpak-library originalRequested=$windowsAi '
        'resolved=${url != null && url.isNotEmpty} '
        'host=${AiSinhalaTraceService.safeHost(url)}',
      ),
    );

    if (url == null || url.isEmpty) {
      if (windowsAi) {
        throw const PikPakTransferException(
          'PikPak exposed only a transcoded rendition for this file. AI Sinhala requires the original container so embedded subtitles and exact-file fingerprinting remain valid.',
        );
      }
      throw Exception('PikPak did not return a playable URL yet.');
    }

    final parsedFileSize = int.tryParse(file.size ?? '');
    await _openPlayerUrl(
      url,
      item,
      episode,
      source: source,
      releaseHint: source?.fileNameHint ?? file.name,
      expectedSizeBytes: source?.sizeBytes ?? parsedFileSize,
      expectedVideoHash: source?.videoHash,
      useLocalMediaBridge: true,
    );
  }

  Future<AiGeneratedSubtitleFile?> _tryTorBoxSiblingSubtitle({
    required TorBoxItem cloudItem,
    required TorBoxFile videoFile,
    required String title,
    EpisodeItem? episode,
  }) async {
    final textSubtitleCount =
        cloudItem.files.where((file) => file.isTextSubtitle).length;
    final candidates = TorBoxService.rankSubtitleCandidatesForVideo(
      cloudItem,
      videoFile,
      season: episode?.season,
      episode: episode?.episode,
    );

    String safeName(String raw) {
      final clean = raw.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
      return clean.length <= 180 ? clean : clean.substring(0, 180);
    }

    unawaited(
      AiSinhalaTraceService.write(
        'torbox-subtitle-scan itemId=${cloudItem.id} '
        'files=${cloudItem.files.length} textSubs=$textSubtitleCount '
        'video="${safeName(videoFile.identityPath)}" '
        'candidates=${candidates.length}',
      ),
    );

    if (textSubtitleCount == 0) {
      unawaited(
        AiSinhalaTraceService.write(
          'torbox-subtitle-miss reason=no-text-subtitle-files',
        ),
      );
      return null;
    }

    if (candidates.isEmpty) {
      final names = cloudItem.files
          .where((file) => file.isTextSubtitle)
          .take(8)
          .map((file) => safeName(file.identityPath))
          .join(' | ');
      unawaited(
        AiSinhalaTraceService.write(
          'torbox-subtitle-miss reason=no-safe-video-match '
          'available="$names"',
        ),
      );
      return null;
    }

    for (final candidate in candidates.take(5)) {
      final subtitle = candidate.file;
      final candidateName = safeName(subtitle.identityPath);
      unawaited(
        AiSinhalaTraceService.write(
          'torbox-subtitle-candidate id=${subtitle.id} '
          'score=${candidate.score} reason=${candidate.reason} '
          'name="$candidateName"',
        ),
      );

      if (mounted) {
        setState(() {
          _status =
              'AI Sinhala • checking TorBox subtitle • $candidateName';
        });
      }

      try {
        final subtitleUrl =
            await widget.torbox.requestDownloadUrl(cloudItem, subtitle);
        final generated = await AiSinhalaSubtitleService
            .prepareGeneratedSinhalaFromVerifiedExternalSubtitle(
          title: title,
          subtitleUrl: subtitleUrl,
          subtitleIdentity:
              'torbox://${cloudItem.kind.name}/${cloudItem.id}/${subtitle.id}',
          subtitleLabel: 'TorBox exact torrent • ${subtitle.name}',
          sourceName: 'torbox-same-torrent-subtitle',
          onStatus: (message) {
            if (!mounted) return;
            setState(() => _status = 'AI Sinhala • $message');
          },
        );

        unawaited(
          AiSinhalaTraceService.write(
            'torbox-subtitle-selected id=${subtitle.id} '
            'score=${candidate.score} name="$candidateName"',
          ),
        );
        return generated;
      } on AiSubtitleException catch (error) {
        final lower = error.message.toLowerCase();
        final candidateSpecific =
            lower.contains('not verified as english') ||
            lower.contains('could not be parsed safely');
        unawaited(
          AiSinhalaTraceService.write(
            'torbox-subtitle-rejected id=${subtitle.id} '
            'candidateSpecific=$candidateSpecific '
            'detail="${safeName(error.message)}"',
          ),
        );
        if (!candidateSpecific) rethrow;
      } on TorBoxException catch (error) {
        unawaited(
          AiSinhalaTraceService.write(
            'torbox-subtitle-fetch-failed id=${subtitle.id} '
            'detail="${safeName(error.message)}"',
          ),
        );
      }
    }

    unawaited(
      AiSinhalaTraceService.write(
        'torbox-subtitle-miss reason=candidates-not-usable',
      ),
    );
    return null;
  }

  Future<void> _openPlayerUrl(
    String url,
    MediaItem item,
    EpisodeItem? episode, {
    SourceResult? source,
    String? aiSourceUrl,
    String? releaseHint,
    int? expectedSizeBytes,
    String? expectedVideoHash,
    bool useLocalMediaBridge = false,
    TorBoxItem? torBoxItem,
    TorBoxFile? torBoxVideoFile,
  }) async {
    if (!mounted) return;

    final aiSettingEnabled =
        await AiSinhalaPreferencesService.isEnabled();
    PlaybackPreparation.throwIfCurrentCancelled();
    // AI Sinhala V2 (kill switch orvix_ai_sub_engine_v2_v1, default off),
    // read only when AI Sinhala is on. While it is false every path below
    // is the legacy one, unchanged.
    final aiSinhalaV2Enabled =
        aiSettingEnabled && await V2EnginePreferences().isV2EngineEnabled();

    // AI Sinhala no longer blocks Windows behind a complete-file preflight.
    // The cross-platform MPV player now opens the exact source first, discovers
    // the subtitle tracks the real player can actually see, and progressively
    // translates those native English cues. Keep the old complete-file engine
    // code below as a dormant recovery path while the new architecture is
    // validated; it must not delay normal startup.
    // V2 translates while MPV plays, so it never waits for this preflight.
    final legacyWindowsAiPreflight = Platform.isWindows &&
        aiSettingEnabled &&
        !aiSinhalaV2Enabled &&
        _legacyCompleteFileAiPreflightEnabled;
    // AI Sinhala beta is temporarily limited to original Free P2P sources.
    // Debrid/cloud playback must stay normal and must never enter AI preflight.
    final nativeCueAi = aiSettingEnabled;
    final originalUri = Uri.tryParse(url);
    final originalLocalP2p = originalUri != null &&
        (originalUri.host == '127.0.0.1' || originalUri.host == 'localhost') &&
        originalUri.port == 11470 &&
        originalUri.pathSegments.length >= 2 &&
        RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(originalUri.pathSegments.first) &&
        int.tryParse(originalUri.pathSegments[1]) != null;

    unawaited(
      AiSinhalaTraceService.write(
        'open-player ai=$aiSettingEnabled windows=${Platform.isWindows} '
        'provider=${source?.provider ?? 'unknown'} '
        'cloudBridge=$useLocalMediaBridge localP2p=$originalLocalP2p '
        'torBoxTree=${torBoxItem != null && torBoxVideoFile != null} '
        'nativeCueAi=$nativeCueAi '
        'host=${AiSinhalaTraceService.safeHost(url)}',
      ),
    );

    LocalMediaBridgeHandle? bridgeHandle;
    var playbackUrl = url;

    // The normal Windows path now converges cloud/debrid media onto the same
    // modified stream-server used by Free P2P. The old standalone 11471
    // complete-file preflight is disabled and retained only as dormant recovery
    // code, so active playback + AI share one 11470 transport.
    if (useLocalMediaBridge && !legacyWindowsAiPreflight) {
      var nativeEngineReady = false;

      if (Platform.isWindows) {
        setState(() {
          _resolving = true;
          _status = 'Opening through the Orvix stream engine…';
        });
        try {
          playbackUrl = await LocalTorrentService.instance.proxyRemoteUrl(
            url,
            fileNameHint: releaseHint,
          );
          nativeEngineReady = true;
        } catch (_) {
          if (mounted) {
            setState(() {
              _status =
                  'Native stream engine could not read this source; using the local media bridge…';
            });
          }
        }
      }

      PlaybackPreparation.throwIfCurrentCancelled();
      if (!nativeEngineReady) {
        setState(() {
          _resolving = true;
          _status = 'Opening through the Orvix local media bridge…';
        });
        bridgeHandle = await LocalMediaBridgeService.instance.bridge(
          url,
          fileNameHint: releaseHint,
        );
        playbackUrl = bridgeHandle.url;
        if (PlaybackPreparation.current?.isCancelled == true) {
          await LocalMediaBridgeService.instance.release(
            bridgeHandle.sessionId,
          );
          throw const PlaybackPreparationCancelled();
        }
      }
    }

    final title = episode == null
        ? item.title
        : '${item.title} • ${episode.label} ${episode.title}';
    final next = _nextEpisode(item, episode);

    AiGeneratedSubtitleFile? preparedAiSubtitleFile;
    var aiPreflightAttempted = false;
    String? aiPreflightFailure;

    // Windows debrid/cloud AI now mirrors the proven complete-file Free P2P
    // subtitle flow: inspect the exact selected media before opening MPV,
    // extract the full English text subtitle through the modified 11470 engine,
    // translate every cue, write one Sinhala SRT, then open the player.
    //
    // IMPORTANT: original Free P2P playback is explicitly excluded here. Its
    // existing resolver/stream lifecycle is left untouched; this block only
    // makes cloud/debrid behave like that known-good subtitle architecture.
    final windowsDebridCompleteSubtitlePreflight = false;

    if (windowsDebridCompleteSubtitlePreflight) {
      aiPreflightAttempted = true;
      if (mounted) {
        setState(() {
          _resolving = true;
          _resolveProgress = null;
          _status =
              'AI Sinhala • extracting the complete English subtitle before playback…';
        });
      }

      unawaited(
        AiSinhalaTraceService.write(
          'complete-preflight-start mode=debrid-11470 '
          'provider=${source?.provider ?? 'unknown'} '
          'playbackHost=${AiSinhalaTraceService.safeHost(playbackUrl)}',
        ),
      );

      Future<AiGeneratedSubtitleFile?> prepareFromExactP2pOracle() async {
        if (source == null ||
            !source.isMagnet ||
            (source.torrentFileIndex == null &&
                source.fileNameHint?.trim().isNotEmpty != true)) {
          return null;
        }

        String? oracleUrl;
        try {
          if (mounted) {
            setState(() {
              _status =
                  'AI Sinhala • debrid subtitle was not readable. Checking the exact same torrent through the Free P2P subtitle engine…';
            });
          }
          unawaited(
            AiSinhalaTraceService.write(
              'complete-preflight-p2p-oracle-start '
              'fileIdx=${source.torrentFileIndex ?? -1}',
            ),
          );

          // Use the same Windows warm-up as real Free P2P playback. The old
          // subtitle-oracle experiment used warmForPlayback=false and could ask
          // for embedded tracks before the torrent engine had enough metadata.
          oracleUrl = await LocalTorrentService.instance.resolve(
            source,
            warmForPlayback: true,
            onProgress: (message) {
              if (!mounted) return;
              setState(() {
                _status = 'AI Sinhala • Free P2P subtitle check • $message';
              });
            },
          );

          final generated = await AiSinhalaSubtitleService
              .prepareGeneratedSinhalaFromEmbeddedSubtitle(
            title: title,
            videoUrl: oracleUrl,
            videoFileNameHint: source.fileNameHint ?? releaseHint,
            onStatus: (message) {
              if (!mounted) return;
              setState(() => _status = 'AI Sinhala • $message');
            },
          );
          unawaited(
            AiSinhalaTraceService.write(
              'complete-preflight-p2p-oracle-match '
              'provider=${source.provider}',
            ),
          );
          return generated;
        } catch (error) {
          unawaited(
            AiSinhalaTraceService.write(
              'complete-preflight-p2p-oracle-miss '
              'type=${error.runtimeType}',
            ),
          );
          return null;
        } finally {
          // The torrent is subtitle-only in debrid mode. Playback itself stays
          // on the already prepared cloud/CDN URL.
          try {
            await LocalTorrentService.instance.releaseCurrentStream();
          } catch (_) {}
        }
      }

      try {
        preparedAiSubtitleFile = await AiSinhalaSubtitleService
            .prepareGeneratedSinhalaFromEmbeddedSubtitle(
          title: title,
          videoUrl: playbackUrl,
          videoFileNameHint: source?.fileNameHint ?? releaseHint,
          onStatus: (message) {
            if (!mounted) return;
            setState(() => _status = 'AI Sinhala • $message');
          },
        );

        unawaited(
          AiSinhalaTraceService.write(
            'complete-preflight-match mode=debrid-11470 '
            'source=${preparedAiSubtitleFile?.source ?? 'unknown'}',
          ),
        );
      } on AiSubtitleException catch (error) {
        unawaited(
          AiSinhalaTraceService.write(
            'complete-preflight-remote-miss type=AiSubtitleException '
            'detail=${error.message.replaceAll(RegExp(r'\\s+'), ' ').trim()}',
          ),
        );

        // Exact sibling .srt/.ass files inside the same TorBox torrent are
        // trustworthy and tiny, so keep this same-release path before waking
        // the P2P oracle.
        if (torBoxItem != null && torBoxVideoFile != null) {
          try {
            preparedAiSubtitleFile = await _tryTorBoxSiblingSubtitle(
              cloudItem: torBoxItem,
              videoFile: torBoxVideoFile,
              title: title,
              episode: episode,
            );
          } catch (siblingError) {
            unawaited(
              AiSinhalaTraceService.write(
                'complete-preflight-torbox-sibling-miss '
                'type=${siblingError.runtimeType}',
              ),
            );
          }
        }

        preparedAiSubtitleFile ??= await prepareFromExactP2pOracle();

        if (preparedAiSubtitleFile == null) {
          aiPreflightFailure =
              'No readable English text subtitle could be extracted from this exact release. '
              'Orvix will not use the inaccurate live/audio Sinhala fallback.';
        }
      } catch (error) {
        unawaited(
          AiSinhalaTraceService.write(
            'complete-preflight-error type=${error.runtimeType}',
          ),
        );
        preparedAiSubtitleFile = await prepareFromExactP2pOracle();
        if (preparedAiSubtitleFile == null) {
          aiPreflightFailure =
              'AI Sinhala could not prepare a complete subtitle for this exact release. '
              'Orvix will play the native subtitles instead of guessing live Sinhala.';
        }
      }

      if (preparedAiSubtitleFile != null && mounted) {
        setState(() {
          _status =
              'AI Sinhala • complete Sinhala subtitle ready. Opening player…';
        });
      }
    }

    // Dormant compatibility path for the retired standalone 11471 preflight.
    // Active beta.38 Windows playback does not enter this branch.
    if (legacyWindowsAiPreflight) {
      aiPreflightAttempted = true;
      if (mounted) {
        setState(() {
          _resolving = true;
          _resolveProgress = null;
          _status =
              'AI Sinhala • starting the Orvix media engine before playback…';
        });
      }

      try {
        unawaited(
          AiSinhalaTraceService.write(
            'preflight-start provider=${source?.provider ?? 'unknown'} '
            'host=${AiSinhalaTraceService.safeHost(url)}',
          ),
        );
        final preparation = await OrvixMediaEngineService.instance.prepare(
          url,
          onStatus: (message) {
            if (!mounted) return;
            setState(() => _status = 'AI Sinhala • $message');
          },
        );

        final enginePlaybackUrl = preparation.playbackUrl;
        unawaited(
          AiSinhalaTraceService.write(
            'preflight-result embedded=${preparation.hasEmbeddedText} '
            'fingerprint=${preparation.hasExactFingerprint} '
            'playbackSession=${enginePlaybackUrl != null && enginePlaybackUrl.isNotEmpty}',
          ),
        );
        if (enginePlaybackUrl == null || enginePlaybackUrl.isEmpty) {
          throw const AiSubtitleException(
            'The Orvix media engine did not create a local playback session.',
          );
        }

        if (preparation.hasEmbeddedText) {
          final identity =
              'orvix-media-engine://${preparation.movieHash ?? 'unknown'}/${preparation.embeddedStreamIndex ?? -1}';
          preparedAiSubtitleFile = await AiSinhalaSubtitleService
              .prepareGeneratedSinhalaFromEngineEmbedded(
            title: title,
            embeddedSrt: preparation.embeddedSrt!,
            embeddedIdentity: identity,
            embeddedLabel:
                preparation.embeddedLabel ?? 'English embedded',
            onStatus: (message) {
              if (!mounted) return;
              setState(() => _status = 'AI Sinhala • $message');
            },
          );
        } else {
          final sourceHash = expectedVideoHash?.trim().toLowerCase();
          final sourceHashValid = sourceHash != null &&
              RegExp(r'^[0-9a-f]{16}$').hasMatch(sourceHash) &&
              expectedSizeBytes != null &&
              expectedSizeBytes > 0;

          final engineHash = preparation.movieHash?.trim().toLowerCase();
          final engineHashValid = engineHash != null &&
              RegExp(r'^[0-9a-f]{16}$').hasMatch(engineHash) &&
              preparation.movieByteSize != null &&
              preparation.movieByteSize! > 0;

          final sameTuple = sourceHashValid &&
              engineHashValid &&
              sourceHash == engineHash &&
              expectedSizeBytes == preparation.movieByteSize;

          unawaited(
            AiSinhalaTraceService.write(
              'fingerprints source=$sourceHashValid engine=$engineHashValid '
              'sameTuple=$sameTuple',
            ),
          );

          // TorBox already owns the full torrent file tree. Before searching
          // another subtitle service or waking the P2P engine, inspect sibling
          // .srt/.ass/.ssa/.vtt files from this exact cloud torrent.
          if (torBoxItem != null && torBoxVideoFile != null) {
            if (mounted) {
              setState(() {
                _status =
                    'AI Sinhala • checking subtitles inside this exact TorBox torrent…';
              });
            }
            preparedAiSubtitleFile = await _tryTorBoxSiblingSubtitle(
              cloudItem: torBoxItem,
              videoFile: torBoxVideoFile,
              title: title,
              episode: episode,
            );
          }

          Future<AiGeneratedSubtitleFile?> tryExact({
            required String hash,
            required int size,
            required String label,
          }) async {
            try {
              if (mounted) {
                setState(() {
                  _status =
                      'AI Sinhala • checking the $label exact-file fingerprint…';
                });
              }
              final generated = await AiSinhalaSubtitleService
                  .prepareGeneratedSinhalaFromExactFingerprint(
                title: title,
                movieHash: hash,
                movieByteSize: size,
                onStatus: (message) {
                  if (!mounted) return;
                  setState(() => _status = 'AI Sinhala • $message');
                },
              );
              unawaited(
                AiSinhalaTraceService.write('exact-match label=$label'),
              );
              return generated;
            } on AiSubtitleException catch (error) {
              if (!error.message
                  .toLowerCase()
                  .contains('returned no exact-file subtitle')) {
                rethrow;
              }
              unawaited(
                AiSinhalaTraceService.write('exact-miss label=$label'),
              );
              return null;
            }
          }

          if (preparedAiSubtitleFile == null && sourceHashValid) {
            preparedAiSubtitleFile = await tryExact(
              hash: sourceHash!,
              size: expectedSizeBytes!,
              label: 'source',
            );
          }

          if (preparedAiSubtitleFile == null &&
              engineHashValid &&
              !sameTuple) {
            preparedAiSubtitleFile = await tryExact(
              hash: engineHash!,
              size: preparation.movieByteSize!,
              label: 'engine',
            );
          }

          if (preparedAiSubtitleFile == null) {
            if (mounted) {
              setState(() {
                _status =
                    'AI Sinhala • checking the official hash-scoped subtitle addons…';
              });
            }

            final tuples = <({String hash, int size, String label})>[];
            if (sourceHashValid) {
              tuples.add((
                hash: sourceHash!,
                size: expectedSizeBytes!,
                label: 'source',
              ));
            }
            if (engineHashValid && !sameTuple) {
              tuples.add((
                hash: engineHash!,
                size: preparation.movieByteSize!,
                label: 'engine',
              ));
            }

            for (final tuple in tuples) {
              final candidates = await OnlineSubtitleService.search(
                item: item,
                episode: episode,
                releaseHint: releaseHint,
                videoSize: tuple.size,
                videoHash: tuple.hash,
                preferredLanguage: 'eng',
                includeTranscriptFallbacks: false,
              );
              OnlineSubtitleResult? selectedCandidate;

              // The official legacy addon has a materially stronger route:
              // the OpenSubtitles file hash is the resource id itself. Prefer
              // that over v3 results even when v3 has a larger ranking bonus.
              for (final candidate in candidates) {
                if (candidate.language == 'eng' && candidate.exactHashPath) {
                  selectedCandidate = candidate;
                  break;
                }
              }

              // OpenSubtitles v3 receives videoHash/videoSize as optional extra
              // parameters but can still return generic IMDb/episode results.
              // Do not silently treat those as exact. Only auto-use v3 when
              // its result metadata also matches a release-specific token.
              if (selectedCandidate == null) {
                for (final candidate in candidates) {
                  if (candidate.language == 'eng' &&
                      candidate.hashScoped &&
                      candidate.strongReleaseMatchCount > 0) {
                    selectedCandidate = candidate;
                    break;
                  }
                }
              }

              if (selectedCandidate == null) {
                unawaited(
                  AiSinhalaTraceService.write(
                    'hash-addon-rejected label=${tuple.label} '
                    'reason=no-exact-or-release-specific-match',
                  ),
                );
                continue;
              }

              unawaited(
                AiSinhalaTraceService.write(
                  'hash-addon-match label=${tuple.label} '
                  'provider=${selectedCandidate.provider} '
                  'score=${selectedCandidate.score} '
                  'exactHashPath=${selectedCandidate.exactHashPath} '
                  'releaseMatches=${selectedCandidate.releaseMatchCount} '
                  'strongReleaseMatches=${selectedCandidate.strongReleaseMatchCount}',
                ),
              );
              preparedAiSubtitleFile = await AiSinhalaSubtitleService
                  .prepareGeneratedSinhalaFromOnlineSubtitle(
                title: title,
                subtitleUrl: selectedCandidate.url,
                subtitleIdentity:
                    'hash-addon|${tuple.label}|${selectedCandidate.provider}|${selectedCandidate.id}',
                subtitleLabel:
                    '${selectedCandidate.provider} • ${selectedCandidate.label}',
                onStatus: (message) {
                  if (!mounted) return;
                  setState(() => _status = 'AI Sinhala • $message');
                },
              );
              break;
            }
          }

          // Debrid/cloud playback can lose the exact subtitle path even when
          // the original Torrentio source is a magnet that the proven Free P2P
          // engine can inspect by exact info-hash + file index. Reuse that
          // torrent only as a short-lived subtitle oracle: extract/translate
          // the exact source subtitle locally, then keep video playback on the
          // fast debrid/CDN session returned by the standalone media engine.
          //
          // This deliberately runs after the remote embedded + exact-hash
          // paths. It never falls back to a different release or an unverified
          // OpenSubtitles timeline.
          if (preparedAiSubtitleFile == null &&
              source != null &&
              source.isMagnet &&
              !originalLocalP2p &&
              (source.torrentFileIndex != null ||
                  source.fileNameHint?.trim().isNotEmpty == true)) {
            try {
              unawaited(
                AiSinhalaTraceService.write(
                  'p2p-subtitle-oracle-start provider=${source.provider} '
                  'fileIdx=${source.torrentFileIndex ?? -1} '
                  'hasFileHint=${source.fileNameHint?.trim().isNotEmpty == true}',
                ),
              );
              if (mounted) {
                setState(() {
                  _status =
                      'AI Sinhala • exact debrid subtitle was unavailable. '
                      'Checking the same torrent through the Free P2P subtitle engine…';
                });
              }

              final subtitleOracleUrl =
                  await LocalTorrentService.instance.resolve(
                source,
                warmForPlayback: false,
                onProgress: (message) {
                  if (!mounted) return;
                  setState(() {
                    _status = 'AI Sinhala • subtitle check • $message';
                  });
                },
              );

              preparedAiSubtitleFile = await AiSinhalaSubtitleService
                  .prepareGeneratedSinhalaFromEmbeddedSubtitle(
                title: title,
                videoUrl: subtitleOracleUrl,
                videoFileNameHint: source.fileNameHint ?? releaseHint,
                onStatus: (message) {
                  if (!mounted) return;
                  setState(() => _status = 'AI Sinhala • $message');
                },
              );

              unawaited(
                AiSinhalaTraceService.write(
                  'p2p-subtitle-oracle-match provider=${source.provider}',
                ),
              );
            } on AiSubtitleException catch (error) {
              unawaited(
                AiSinhalaTraceService.write(
                  'p2p-subtitle-oracle-miss type=AiSubtitleException '
                  'detail=${error.message.replaceAll(RegExp(r'\\s+'), ' ').trim()}',
                ),
              );
            } catch (error) {
              unawaited(
                AiSinhalaTraceService.write(
                  'p2p-subtitle-oracle-miss type=${error.runtimeType}',
                ),
              );
            } finally {
              // The torrent was opened only to recover the exact subtitle. The
              // actual movie continues through TorBox/PikPak/debrid.
              try {
                await LocalTorrentService.instance.releaseCurrentStream();
              } catch (_) {}
            }
          }

          if (preparedAiSubtitleFile == null) {
            final detail = [
              preparation.probeError,
              preparation.hashError,
            ]
                .whereType<String>()
                .where((value) => value.trim().isNotEmpty)
                .join(' • ');
            throw AiSubtitleException(
              detail.isEmpty
                  ? 'No safe subtitle matched this exact file.'
                  : 'No safe subtitle matched this exact file. $detail',
            );
          }
        }

        playbackUrl = enginePlaybackUrl;

        if (mounted) {
          setState(() {
            _status =
                'AI Sinhala • complete subtitle ready. Opening player…';
          });
        }
      } catch (error) {
        unawaited(
          AiSinhalaTraceService.write(
            'preflight-failed type=${error.runtimeType}',
          ),
        );
        if (originalLocalP2p) {
          try {
            await LocalTorrentService.instance.releaseCurrentStream();
          } catch (_) {}
        }
        if (mounted) {
          setState(() {
            _resolving = false;
            _resolveProgress = null;
            _status = '';
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'AI Sinhala preparation failed before playback: ${error.toString()}',
              ),
              duration: const Duration(seconds: 9),
            ),
          );
        }
        // Fail closed: with Windows AI Sinhala enabled, normal playback is
        // never allowed to start without a complete prepared Sinhala SRT.
        return;
      }
    }

    if (PlaybackPreparation.current?.isCancelled != true && mounted) {
      setState(() {
        _resolving = false;
        _resolveProgress = null;
        _status = '';
      });
    }

    try {
      PlaybackPreparation.throwIfCurrentCancelled();
      final preference = await PlayerEnginePreferencesService.get();
      final aiEnabled =
          _androidPlayback && aiSettingEnabled;
      final engine = PlayerEngineRouter.choose(
        preference: preference,
        isAndroid: _androidPlayback,
        isAndroidTv: PlatformProfile.isAndroidTv,
        url: playbackUrl,
        releaseHint: releaseHint,
        aiSinhalaEnabled: aiEnabled && !useLocalMediaBridge,
        aiSinhalaV2Enabled: aiSinhalaV2Enabled,
      );

      // MPV may hand a stream it cannot start to ExoPlayer only when Auto
      // picked MPV in the first place (Android Mobile). When ExoPlayer was
      // tried first (Android TV Auto) and the user chose MPV from its error
      // screen, MPV never bounces back to ExoPlayer.
      final androidAutoFallbackToExo = _androidPlayback &&
          preference == PlayerEnginePreference.auto &&
          engine == PlayerEngineKind.mpv &&
          (!aiSettingEnabled || aiSinhalaV2Enabled) &&
          !useLocalMediaBridge &&
          source?.isMagnet != true;

      if (engine == PlayerEngineKind.exoPlayer && _androidPlayback) {
        final result = await _openExoPlayer(
          playbackUrl,
          title,
          item,
          episode,
          source: source,
          // A failure shows ExoPlayer's error screen with MPV as an explicit
          // choice; the engine is never switched behind the user's back.
          autoFallbackToMpv: false,
          next: next,
          releaseHint: releaseHint,
          expectedSizeBytes: expectedSizeBytes,
          expectedVideoHash: expectedVideoHash,
          allowAiSinhalaV2: aiSinhalaV2Enabled,
          aiSourceUrl: aiSourceUrl ?? playbackUrl,
        );

        final shouldFallback = result?.switchToMpv == true;
        // The torrent is released even when this screen is already gone.
        if (!shouldFallback || !mounted) {
          // ExoPlayer has closed for good: detach its local torrent so it
          // does not keep downloading in the background.
          if (originalLocalP2p) {
            await Future<void>.delayed(const Duration(milliseconds: 120));
            await LocalTorrentService.instance.releaseCurrentStream();
          }
          if (result?.playNext == true && next != null && mounted) {
            await _play(item, episode: next);
          }
          return;
        }

        if (result?.failed == true) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Opening this source in MPV…'),
              duration: Duration(seconds: 2),
            ),
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 180));
      }

      await _openMpvPlayer(
        playbackUrl,
        title,
        item,
        episode,
        next,
        source: source,
        aiSourceUrl: aiSourceUrl ?? playbackUrl,
        releaseHint: releaseHint,
        expectedSizeBytes: expectedSizeBytes,
        expectedVideoHash: expectedVideoHash,
        preparedAiSubtitleFile: preparedAiSubtitleFile,
        aiPreflightAttempted: useLocalMediaBridge ? false : aiPreflightAttempted,
        aiPreflightFailure: useLocalMediaBridge ? null : aiPreflightFailure,
        fallbackToExo: androidAutoFallbackToExo,
        releaseLocalP2pOnExit: originalLocalP2p,
        exoFallbackAllowsAiSinhalaV2: aiSinhalaV2Enabled,
      );
    } finally {
      if (bridgeHandle != null) {
        await LocalMediaBridgeService.instance.release(
          bridgeHandle.sessionId,
        );
      }
    }
  }

  Future<AndroidExoPlayerResult?> _openExoPlayer(
    String url,
    String title,
    MediaItem item,
    EpisodeItem? episode, {
    SourceResult? source,
    bool autoFallbackToMpv = false,
    EpisodeItem? next,
    String? releaseHint,
    int? expectedSizeBytes,
    String? expectedVideoHash,
    bool allowAiSinhalaV2 = false,
    String? aiSourceUrl,
  }) async {
    if (!mounted || !_androidPlayback) return null;
    // Never open a player for a preparation the user already backed out of.
    PlaybackPreparation.throwIfCurrentCancelled();
    final attempt = _attemptFor(source);
    attempt?.stage('player', 'exoPlayer');
    final exoLauncher = debugExoLauncher;
    final result = exoLauncher != null
        ? await exoLauncher(url)
        : await Navigator.of(context).push<AndroidExoPlayerResult>(
            MaterialPageRoute(
              builder: (_) => AndroidExoPlayerScreen(
                url: url,
                title: title,
                mediaState: widget.mediaState,
                item: item,
                episode: episode,
                autoFallbackToMpv: autoFallbackToMpv,
                nextEpisodeLabel:
                    next == null ? null : '${next.label} ${next.title}',
                releaseHint: releaseHint,
                expectedSizeBytes: expectedSizeBytes,
                expectedVideoHash: expectedVideoHash,
                allowAiSinhalaV2: allowAiSinhalaV2,
                aiSourceUrl: aiSourceUrl,
                onStartupStage: attempt == null
                    ? null
                    : (stage, result, detail) =>
                        attempt.stage(stage, result, detail: detail),
              ),
            ),
          );
    if (result?.started == true) {
      attempt?.stage('playerStart', 'started');
      attempt?.finish(FreeP2pPlaybackOutcome.playing);
    } else if (result?.failed == true) {
      attempt?.finish(
        FreeP2pPlaybackOutcome.playerFailure,
        detail: result?.error,
      );
    } else if (result?.switchToMpv != true) {
      attempt?.finish(FreeP2pPlaybackOutcome.closedBeforeStart);
    }
    if (!mounted) return result;

    if (source != null && result?.started == true) {
      unawaited(widget.sources.recordPlaybackOutcome(source, success: true));
    } else if (source != null && result?.failed == true) {
      unawaited(
        widget.sources.recordPlaybackOutcome(
          source,
          success: false,
          reason: result?.error,
        ),
      );
    }
    return result;
  }

  /// The open trace attempt for [source]'s local torrent, if any.
  FreeP2pPlaybackAttempt? _attemptFor(SourceResult? source) {
    final attempt = _localAttempt;
    if (source == null || attempt == null || !attempt.isOpen) return null;
    return attempt.isFor(source) ? attempt : null;
  }

  Future<void> _recordSourceStartupFailure(
    SourceResult source,
    String url,
    String message,
  ) async {
    var reason = message.trim();
    if (source.isMagnet) {
      final health = await LocalTorrentService.instance.healthForStreamUrl(url);
      if (health != null) {
        reason = '$reason • ${health.summary}';
      }
    }
    await widget.sources.recordPlaybackOutcome(
      source,
      success: false,
      reason: reason,
    );
  }

  Future<void> _openMpvPlayer(
    String url,
    String title,
    MediaItem item,
    EpisodeItem? episode,
    EpisodeItem? next, {
    SourceResult? source,
    String? aiSourceUrl,
    String? releaseHint,
    int? expectedSizeBytes,
    String? expectedVideoHash,
    AiGeneratedSubtitleFile? preparedAiSubtitleFile,
    bool aiPreflightAttempted = false,
    String? aiPreflightFailure,
    bool fallbackToExo = false,
    bool releaseLocalP2pOnExit = false,
    bool exoFallbackAllowsAiSinhalaV2 = false,
  }) async {
    if (!mounted) return;
    final uri = Uri.tryParse(url);
    final localP2p = uri != null &&
        (uri.host == '127.0.0.1' || uri.host == 'localhost') &&
        uri.port == 11470 &&
        uri.pathSegments.length >= 2 &&
        RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(uri.pathSegments.first) &&
        int.tryParse(uri.pathSegments[1]) != null;

    final attempt = _attemptFor(source);
    attempt?.stage('player', 'mpv');
    final VoidCallback? onPlaybackStarted = source == null
        ? null
        : () {
            if (attempt != null) {
              if (attempt.isOpen) {
                attempt.stage('playerStart', 'started');
                attempt.finish(FreeP2pPlaybackOutcome.playing);
              } else {
                attempt.markRecovered();
              }
            }
            unawaited(
              widget.sources.recordPlaybackOutcome(
                source,
                success: true,
              ),
            );
          };
    final ValueChanged<String>? onStartupFailed = source == null
        ? null
        : (message) {
            attempt?.finish(
              FreeP2pPlaybackOutcome.playerFailure,
              detail: message,
            );
            unawaited(
              _recordSourceStartupFailure(source, url, message),
            );
          };
    // Keep the originally selected local torrent/player; do not
    // automatically switch to ExoPlayer while it gathers peers.
    final Future<void> Function(String message)? onStartupFallback =
        !fallbackToExo || (_androidPlayback && localP2p)
            ? null
            : (message) async {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('MPV could not start — trying ExoPlayer…'),
                    duration: Duration(seconds: 2),
                  ),
                );
                await _openExoPlayer(
                  url,
                  title,
                  item,
                  episode,
                  source: source,
                  autoFallbackToMpv: false,
                  allowAiSinhalaV2: exoFallbackAllowsAiSinhalaV2,
                  aiSourceUrl: aiSourceUrl,
                );
              };

    // Never open a player for a preparation the user already backed out of.
    PlaybackPreparation.throwIfCurrentCancelled();
    final launcher = debugPlayerLauncher;
    if (launcher != null) {
      await launcher(DebugPlayerLaunch(
        url: url,
        source: source,
        onPlaybackStarted: onPlaybackStarted,
        onStartupFailed: onStartupFailed,
        onStartupFallback: onStartupFallback,
      ));
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PlayerScreen(
            playback: widget.playback,
            url: url,
            aiSourceUrl: aiSourceUrl,
            title: title,
            mediaState: widget.mediaState,
            item: item,
            episode: episode,
            aiSubtitle: null,
            preparedAiSubtitleFile: preparedAiSubtitleFile,
            aiPreflightAttempted: aiPreflightAttempted,
            aiPreflightFailure: aiPreflightFailure,
            allowAiSinhala: true,
            releaseHint: releaseHint,
            expectedSizeBytes: expectedSizeBytes,
            expectedVideoHash: expectedVideoHash,
            nextEpisodeLabel:
                next == null ? null : '${next.label} ${next.title}',
            onPlaybackStarted: onPlaybackStarted,
            onStartupFailed: onStartupFailed,
            onStartupFallback: onStartupFallback,
            onStartupStage: attempt == null
                ? null
                : (stage, result, detail) =>
                    attempt.stage(stage, result, detail: detail),
            onNext: next == null
                ? null
                : () async {
                    if (!mounted) return;
                    await _play(item, episode: next);
                  },
          ),
        ),
      );
    }
    if (attempt != null && attempt.isOpen && onStartupFallback == null) {
      attempt.finish(FreeP2pPlaybackOutcome.closedBeforeStart);
    }

    // Only detach after the MPV route and native video surface are fully gone.
    // Android TV may still need the same P2P URL for its Exo fallback, so that
    // handoff path deliberately keeps the torrent attached.
    if ((localP2p || releaseLocalP2pOnExit) &&
        (!fallbackToExo || (_androidPlayback && localP2p))) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await LocalTorrentService.instance.releaseCurrentStream();
    }
  }

  EpisodeItem? _nextEpisode(MediaItem item, EpisodeItem? current) {
    if (current == null || item.episodes.isEmpty) return null;
    final episodes = [...item.episodes]..sort((a, b) {
        final season = a.season.compareTo(b.season);
        return season != 0 ? season : a.episode.compareTo(b.episode);
      });
    final index = episodes.indexWhere(
      (episode) =>
          episode.id == current.id ||
          (episode.season == current.season &&
              episode.episode == current.episode),
    );
    if (index < 0 || index + 1 >= episodes.length) return null;
    return episodes[index + 1];
  }

  String? _extractYear(String value) {
    return RegExp(r'\b(?:19|20)\d{2}\b').firstMatch(value)?.group(0);
  }

  String _normalize(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  void _showPlayError(Object error) {
    if (!mounted) return;
    setState(() {
      _resolving = false;
      _resolveProgress = null;
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Could not play: $error')));
  }
}

/// A label with its value under it, in the details block on Android TV.
class _TvFact extends StatelessWidget {
  const _TvFact(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TvText.caption.copyWith(color: TvColors.textDim, height: 1.3),
        ),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TvText.body.copyWith(color: TvColors.text),
        ),
      ],
    );
  }
}

class _CastRail extends StatelessWidget {
  const _CastRail({
    required this.members,
    required this.tv,
  });

  final List<CastMember> members;
  final bool tv;

  @override
  Widget build(BuildContext context) {
    if (members.isEmpty) return const SizedBox.shrink();
    final photoFill = tv ? TvColors.cardRaised : const Color(0xFF171C18);
    final noPhoto = ColoredBox(
      color: photoFill,
      child: tv
          ? const Icon(Icons.person_rounded, size: 30, color: TvColors.textDim)
          : const Icon(Icons.person_outline_rounded),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Cast',
          style: tv
              ? TvText.section
              : const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 12),
        SizedBox(
          // On a TV just enough for the photo, a name and a character on two
          // lines, at any text size.
          height:
              tv ? 84 + MediaQuery.textScalerOf(context).scale(48) : 150,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: members.length,
            separatorBuilder: (_, __) => SizedBox(width: tv ? 16 : 12),
            itemBuilder: (context, index) {
              final member = members[index];
              return SizedBox(
                width: tv ? 96 : 82,
                child: Column(
                  children: [
                    ClipOval(
                      child: SizedBox.square(
                        dimension: 72,
                        child: member.photo?.trim().isNotEmpty == true
                            ? CachedNetworkImage(
                                imageUrl: member.photo!,
                                fit: BoxFit.cover,
                                memCacheWidth: 220,
                                fadeInDuration: Duration.zero,
                                placeholder: (_, __) =>
                                    ColoredBox(color: photoFill),
                                errorWidget: (_, __, ___) => noPhoto,
                              )
                            : noPhoto,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      member.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: tv ? 13.5 : 11.5,
                        fontWeight: tv ? FontWeight.w600 : FontWeight.w800,
                      ),
                    ),
                    if (member.character?.trim().isNotEmpty == true) ...[
                      const SizedBox(height: 2),
                      Text(
                        member.character!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color:
                              tv ? TvColors.textDim : const Color(0xFF8E9990),
                          fontSize: tv ? 13 : 10,
                          height: 1.15,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _MobileSeasonTile extends StatefulWidget {
  const _MobileSeasonTile({
    required this.season,
    required this.selected,
    required this.onTap,
  });

  final int season;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_MobileSeasonTile> createState() => _MobileSeasonTileState();
}

class _MobileSeasonTileState extends State<_MobileSeasonTile> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    const lime = Color(0xFFB9FF45);
    const selectedLime = Color(0xFF9FE52E);
    final active = widget.selected;
    final highlighted = _hovered || _focused;
    final label = widget.season == 0 ? 'Specials' : 'Season ${widget.season}';
    if (PlatformProfile.isDesktop) return _buildDesktop(label);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedScale(
        scale: highlighted ? 1.025 : 1,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            focusColor: Colors.transparent,
            hoverColor: Colors.transparent,
            splashColor: Colors.transparent,
            onFocusChange: (value) => setState(() => _focused = value),
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: 38,
              constraints: const BoxConstraints(minWidth: 92),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active
                    ? selectedLime
                    : highlighted
                        ? const Color(0xFF1B211A)
                        : const Color(0xFF101411),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: active
                      ? lime
                      : highlighted
                          ? lime.withValues(alpha: .72)
                          : Colors.white.withValues(alpha: .10),
                  width: active || highlighted ? 1.6 : 1,
                ),
              ),
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  color: active ? Colors.black : Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -.1,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktop(String label) {
    final selected = widget.selected;
    return Center(
      widthFactor: 1,
      child: Semantics(
        button: true,
        selected: selected,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: DesktopFocusRing(
            focused: _focused,
            radius: DesktopMetrics.controlRadius,
            child: InkWell(
              focusColor: Colors.transparent,
              hoverColor: Colors.transparent,
              highlightColor: Colors.transparent,
              onFocusChange: (value) => setState(() => _focused = value),
              onTap: widget.onTap,
              child: AnimatedContainer(
                duration: DesktopMetrics.hoverDuration,
                height: 38,
                constraints: const BoxConstraints(minWidth: 84),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected
                      ? DesktopColors.primary
                      : _hovered
                          ? DesktopColors.controlHover
                          : DesktopColors.control,
                  borderRadius:
                      BorderRadius.circular(DesktopMetrics.controlRadius),
                ),
                child: Text(
                  label,
                  maxLines: 1,
                  style: DesktopText.label.copyWith(
                    color:
                        selected ? DesktopColors.onPrimary : DesktopColors.text,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An episode on the wide desktop page: its still, then the title, number and
/// overview under it.
class _DesktopEpisodeCard extends StatefulWidget {
  const _DesktopEpisodeCard({
    required this.episode,
    required this.fallbackImage,
    required this.onTap,
    required this.onSources,
  });

  final EpisodeItem episode;

  /// Shown when the episode has no still of its own.
  final String? fallbackImage;
  final VoidCallback? onTap;

  /// Adds a button for the source list, on the platform where a click plays
  /// the episode at once.
  final VoidCallback? onSources;

  static const width = 300.0;
  static const imageHeight = width * 9 / 16;

  /// Height of a card at the reader's text size.
  static double height(BuildContext context) =>
      imageHeight + 20 + MediaQuery.textScalerOf(context).scale(72);

  @override
  State<_DesktopEpisodeCard> createState() => _DesktopEpisodeCardState();
}

class _DesktopEpisodeCardState extends State<_DesktopEpisodeCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final episode = widget.episode;
    final title = episode.title.trim();
    final overview = episode.overview
            ?.replaceFirst(RegExp(r'^★\s*\d+(?:\.\d+)?\s*'), '')
            .trim() ??
        '';
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: SizedBox(
        width: _DesktopEpisodeCard.width,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            InkWell(
              focusColor: Colors.transparent,
              hoverColor: Colors.transparent,
              highlightColor: Colors.transparent,
              onFocusChange: (value) => setState(() => _focused = value),
              onTap: widget.onTap,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: _DesktopEpisodeCard.imageHeight,
                    child: _still(),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    title.isEmpty ? episode.label : title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DesktopText.label,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      episode.label,
                      if (episode.rating != null)
                        '★ ${episode.rating!.toStringAsFixed(1)}',
                    ].join(' · '),
                    maxLines: 1,
                    style: DesktopText.caption,
                  ),
                  if (overview.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      overview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: DesktopText.caption.copyWith(
                        height: 1.4,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            // Beside the card's own ink rather than in it, so focusing this
            // button does not light the card up as well.
            if (widget.onSources != null)
              Positioned(
                top: 8,
                right: 8,
                child: IconButton(
                  tooltip: 'Sources',
                  onPressed: widget.onSources,
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xCC000000),
                    foregroundColor: DesktopColors.text,
                    fixedSize: const Size(34, 34),
                    minimumSize: const Size(34, 34),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.travel_explore_rounded, size: 18),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _still() {
    final still = widget.episode.thumbnail?.trim() ?? '';
    final image = still.isNotEmpty ? still : widget.fallbackImage?.trim() ?? '';
    final active = _hovered || _focused;
    return AnimatedScale(
      scale: active ? 1.025 : 1,
      duration: DesktopMetrics.hoverDuration,
      curve: Curves.easeOutCubic,
      child: DesktopFocusRing(
        focused: _focused,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(DesktopMetrics.radius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: DesktopColors.placeholder),
              if (image.isNotEmpty)
                CachedNetworkImage(
                  imageUrl: image,
                  fit: BoxFit.cover,
                  memCacheWidth: 720,
                  fadeInDuration: Duration.zero,
                  errorWidget: (_, __, ___) => const SizedBox.shrink(),
                ),
              AnimatedOpacity(
                opacity: active ? 1 : 0,
                duration: DesktopMetrics.hoverDuration,
                child: const ColoredBox(
                  color: Color(0x73000000),
                  child: Icon(
                    Icons.play_arrow_rounded,
                    size: 52,
                    color: DesktopColors.text,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cast portraits in a row that scrolls like the other desktop shelves.
class _DesktopCastRail extends StatelessWidget {
  const _DesktopCastRail({required this.members, this.horizontalPadding = 0});

  final List<CastMember> members;
  final double horizontalPadding;

  static const _portrait = 96.0;

  @override
  Widget build(BuildContext context) {
    const blank = ColoredBox(
      color: DesktopColors.control,
      child: Icon(Icons.person_outline_rounded, color: DesktopColors.textDim),
    );
    return HorizontalScrollRail(
      height: _portrait + 38 + MediaQuery.textScalerOf(context).scale(48),
      padding: EdgeInsets.symmetric(
        horizontal: horizontalPadding,
        vertical: 14,
      ),
      separatorWidth: 22,
      scrollStep: 590,
      artworkHeight: _portrait,
      trackpad: true,
      itemCount: members.length,
      itemBuilder: (context, index) {
        final member = members[index];
        final photo = member.photo?.trim() ?? '';
        final role = member.character?.trim() ?? '';
        return SizedBox(
          width: _portrait,
          child: Column(
            children: [
              ClipOval(
                child: SizedBox.square(
                  dimension: _portrait,
                  child: photo.isEmpty
                      ? blank
                      : CachedNetworkImage(
                          imageUrl: photo,
                          fit: BoxFit.cover,
                          memCacheWidth: 220,
                          fadeInDuration: Duration.zero,
                          placeholder: (_, __) => const ColoredBox(
                            color: DesktopColors.control,
                          ),
                          errorWidget: (_, __, ___) => blank,
                        ),
                ),
              ),
              const SizedBox(height: 8),
              // Name and role share three lines, so a long name wraps
              // instead of being cut.
              Text.rich(
                TextSpan(
                  text: member.name,
                  style: DesktopText.label.copyWith(fontSize: 13),
                  children: [
                    if (role.isNotEmpty)
                      TextSpan(
                        text: '\n$role',
                        style: DesktopText.caption.copyWith(
                          fontSize: 12,
                          height: 1.3,
                        ),
                      ),
                  ],
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The resolution of a source, at the start of its row.
class _DesktopQualityBadge extends StatelessWidget {
  const _DesktopQualityBadge(this.quality);

  final String? quality;

  @override
  Widget build(BuildContext context) => Container(
        width: 52,
        height: 32,
        alignment: Alignment.center,
        decoration: DesktopStyle.badge,
        child: Text(
          quality?.replaceAll('P', '') ?? '—',
          maxLines: 1,
          style: DesktopText.caption.copyWith(
            color: DesktopColors.text,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
}

class _MetaPill extends StatelessWidget {
  const _MetaPill(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: desktopOr(
        const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      ),
      decoration: desktopOr(
        DesktopStyle.badge,
        BoxDecoration(
          color: Colors.black.withValues(alpha: .42),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white.withValues(alpha: .14)),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontWeight: desktopOr(FontWeight.w600, FontWeight.w700),
          fontSize: 12,
        ),
      ),
    );
  }
}
