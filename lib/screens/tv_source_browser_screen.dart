import 'dart:async';

import 'package:flutter/material.dart';

import '../models/media_item.dart';
import '../services/free_p2p_live_probe_service.dart';
import '../services/source_ranking_diagnostics.dart';
import '../services/source_provider_service.dart';
import '../tv/tv_focus.dart';
import '../tv/tv_theme.dart';
import '../tv/tv_widgets.dart';
import '../utils/tv_keys.dart';

/// The margin beside a page without the menu, as on the details page.
const _tvPickerHorizontal = TvMetrics.pageHorizontal + 8;

/// Android TV source picker.
///
/// Remote-first Android TV source picker.
///
/// Source modes share the same provider data and priority settings as mobile.
/// Free P2P adds reliability-oriented ordering and small, explicit hints; hold
/// OK opens the pin confirmation through a keyboard state machine rather than
/// relying on pointer long-press gestures.
class TvSourceBrowserScreen extends StatefulWidget {
  const TvSourceBrowserScreen({
    super.key,
    required this.sources,
    required this.item,
    required this.resultsFuture,
    this.episode,
    this.onPlaySource,
    this.preferFreeP2p = true,
    this.probeSession,
  });

  final SourceProviderService sources;
  final MediaItem item;
  final EpisodeItem? episode;
  final Future<List<SourceResult>> resultsFuture;
  final Future<void> Function(SourceResult source)? onPlaySource;
  final bool preferFreeP2p;

  /// Live-probe evidence already gathered by Normal Play. When provided, the
  /// browser shows and ranks with it instead of re-probing from scratch; the
  /// caller owns its release.
  final FreeP2pLiveProbeService? probeSession;

  @override
  State<TvSourceBrowserScreen> createState() => _TvSourceBrowserScreenState();
}

class _TvSourceBrowserScreenState extends State<TvSourceBrowserScreen> {
  List<SourceResult> _results = const [];
  bool _loading = true;
  String? _error;
  String? _openingResource;
  List<SourceSortCriterion> _priority = [
    ...SourceProviderService.defaultPriority,
  ];
  String? _pinnedIdentity;
  String? _providerFilter;
  bool _compatibilityOnly = false;
  late _TvSourceSort _sort;
  late final FreeP2pLiveProbeService _liveProbe;
  bool _liveProbeStarted = false;
  bool _probeHandedToPlayback = false;

  String get _pinKey =>
      widget.sources.sourceTargetKey(widget.item, episode: widget.episode);

  bool get _seriesWidePin => widget.item.kind == MediaKind.series;

  @override
  void initState() {
    super.initState();
    _liveProbe = widget.probeSession ??
        FreeP2pLiveProbeService(
          mediaDuration:
              FreeP2pLiveProbeService.parseMediaRuntime(widget.item.runtime),
        );
    _liveProbeStarted = _liveProbe.hasAnyResult;
    _sort =
        widget.preferFreeP2p ? _TvSourceSort.free : _TvSourceSort.best;
    unawaited(_load());
  }

  Future<void> _load({bool refresh = false}) async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      // Remove only the legacy TV pins created by the experimental long-press
      // browser. This runs once and leaves normal mobile/desktop behavior alone.
      await widget.sources.clearLegacyTvPinsOnce();

      final resultsFuture = refresh
          ? widget.sources.resolve(
              widget.item,
              episode: widget.episode,
              includeLowQuality: true,
              forceRefresh: true,
            )
          : widget.resultsFuture;

      final values = await Future.wait<dynamic>([
        resultsFuture,
        widget.sources.getPriorityOrder(),
        widget.sources.getPinnedSourceIdentity(_pinKey),
      ]);

      if (!mounted) return;
      setState(() {
        _results = values[0] as List<SourceResult>;
        _priority = values[1] as List<SourceSortCriterion>;
        _pinnedIdentity = values[2] as String?;
        _loading = false;
        _error = null;
        if (refresh) {
          _liveProbe.clear();
          _liveProbeStarted = false;
        }
      });
      // Sources are browsable and playable at once. No torrent is checked
      // automatically; "Re-check live" runs a check only when asked.
      _recordRanking();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  void _startLiveProbe() {
    if (_liveProbeStarted || _results.isEmpty) return;
    _liveProbeStarted = true;
    unawaited(
      _liveProbe
          .probeTopCandidates(
            _results,
            widget.sources,
            onUpdate: () {
              if (mounted) setState(() {});
            },
          )
          .catchError((_) {}),
    );
  }

  void _recordRanking() {
    final episode = widget.episode;
    final item = widget.item;
    SourceRankingSnapshot.record(
      SourceRankingSnapshot.capture(
        sources: widget.sources,
        target: episode == null
            ? '${item.kind.name}:${item.id}'
            : '${item.kind.name}:${item.id}:${episode.season}:${episode.episode}',
        resolved: _results,
        displayed: _visibleResults,
        mode: switch (_sort) {
          _TvSourceSort.free => 'freeP2p',
          _TvSourceSort.smooth => 'smooth',
          _TvSourceSort.best => 'priority',
        },
        priority: _priority,
        cloudConnected: !widget.preferFreeP2p,
        compatibilityOnly: _compatibilityOnly,
        isPinned: (source) => widget.sources.matchesPinned(
          source,
          _pinnedIdentity,
          seriesWide: _seriesWidePin,
        ),
        liveProbe: _liveProbe,
      ),
    );
  }

  List<String> get _providers {
    final providers = <String>[];
    for (final source in _results) {
      final name = source.provider.trim();
      if (name.isNotEmpty && !providers.contains(name)) providers.add(name);
    }
    return providers;
  }

  List<SourceResult> get _visibleResults {
    List<SourceResult> sorted;
    switch (_sort) {
      case _TvSourceSort.free:
        sorted = _liveProbe.rank(_results, widget.sources);
      case _TvSourceSort.smooth:
        sorted = widget.sources.sortForSmoothPlayback(_results);
      case _TvSourceSort.best:
        sorted = widget.sources.sortResults(_results, _priority);
    }

    if (_providerFilter != null) {
      sorted = sorted
          .where((source) => source.provider == _providerFilter)
          .toList(growable: false);
    }
    if (_compatibilityOnly) {
      sorted = sorted
          .where((source) => source.compatibilityFriendly)
          .toList(growable: false);
    }

    var ordered = [...sorted];
    if (_pinnedIdentity != null) {
      bool isPinned(SourceResult source) => widget.sources.matchesPinned(
            source,
            _pinnedIdentity,
            seriesWide: _seriesWidePin,
          );
      if (_sort == _TvSourceSort.free) {
        // Same pin rule as mobile/desktop: a pin confirmed unplayable does not
        // hold a confirmed-live torrent below it.
        ordered = _liveProbe.applyPinnedPreference(ordered, isPinned);
      } else {
        final pinnedIndex = ordered.indexWhere(isPinned);
        if (pinnedIndex > 0) {
          final pinned = ordered.removeAt(pinnedIndex);
          ordered.insert(0, pinned);
        }
      }
    }
    return ordered;
  }

  Future<void> _togglePin(SourceResult source) async {
    final pinned = widget.sources.matchesPinned(
      source,
      _pinnedIdentity,
      seriesWide: _seriesWidePin,
    );
    if (pinned) {
      await widget.sources.unpinSource(_pinKey);
      if (mounted) setState(() => _pinnedIdentity = null);
      return;
    }

    await widget.sources.pinSource(
      _pinKey,
      source,
      seriesWide: _seriesWidePin,
    );
    if (!mounted) return;
    setState(() {
      _pinnedIdentity = widget.sources.sourceIdentity(
        source,
        seriesWide: _seriesWidePin,
      );
    });
  }

  Future<void> _confirmPin(SourceResult source) async {
    final pinned = widget.sources.matchesPinned(
      source,
      _pinnedIdentity,
      seriesWide: _seriesWidePin,
    );
    final release = source.fileNameHint?.trim().isNotEmpty == true
        ? source.fileNameHint!.trim()
        : source.title.split('\n').last.trim();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => TvHeldKeyGuard(
        child: AlertDialog(
        title: Text(pinned ? 'Unpin this source?' : 'Pin this source?'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Text(
            pinned
                ? 'Stop keeping this release at the top for this title.'
                : 'Keep this release at the top for this title'
                    '${_seriesWidePin ? ' and matching episodes' : ''}?\n\n'
                    '$release',
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            icon: Icon(
              pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded,
            ),
            label: Text(pinned ? 'Unpin' : 'Pin source'),
          ),
        ],
        ),
      ),
    );

    if (confirmed == true && mounted) {
      await _togglePin(source);
    }
  }

  Future<void> _showPriorityEditor() async {
    final working = [..._priority];
    final saved = await showDialog<List<SourceSortCriterion>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Source priority'),
          content: SizedBox(
            width: 560,
            height: 360,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'This is the same priority used by Android/mobile. #1 wins first when Default mode is selected.',
                ),
                const SizedBox(height: 14),
                Expanded(
                  child: ListView.separated(
                    itemCount: working.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final criterion = working[index];
                      return Container(
                        key: ValueKey(criterion.name),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: TvColors.cardRaised,
                          borderRadius:
                              BorderRadius.circular(TvMetrics.controlRadius),
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 36,
                              child: Text(
                                '${index + 1}',
                                textAlign: TextAlign.center,
                                style: TvText.label
                                    .copyWith(color: TvColors.primary),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                criterion.label,
                                style: TvText.label
                                    .copyWith(color: TvColors.text),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Move up',
                              onPressed: index == 0
                                  ? null
                                  : () {
                                      setDialogState(() {
                                        final item = working.removeAt(index);
                                        working.insert(index - 1, item);
                                      });
                                    },
                              icon: const Icon(Icons.keyboard_arrow_up_rounded),
                            ),
                            IconButton(
                              tooltip: 'Move down',
                              onPressed: index == working.length - 1
                                  ? null
                                  : () {
                                      setDialogState(() {
                                        final item = working.removeAt(index);
                                        working.insert(index + 1, item);
                                      });
                                    },
                              icon:
                                  const Icon(Icons.keyboard_arrow_down_rounded),
                            ),
                          ],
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
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop([
                ...SourceProviderService.defaultPriority,
              ]),
              child: const Text('Reset'),
            ),
            FilledButton(
              autofocus: true,
              onPressed: () => Navigator.of(dialogContext).pop(working),
              child: const Text('Save order'),
            ),
          ],
        ),
      ),
    );

    if (saved == null || !mounted) return;
    await widget.sources.setPriorityOrder(saved);
    if (!mounted) return;
    setState(() => _priority = saved);
  }

  Future<void> _showSourceModeHelp() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Source modes'),
        content: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 620),
          child: Text(
            'Free P2P: ranks sources by what is playing right now. Torrents that delivered real media bytes in the live check come first, then unchecked ones, then torrents whose metadata did not resolve, then torrents with no usable data. Among live torrents: first-byte speed, real throughput against the file\'s bitrate, and live peers decide; quality only breaks ties. Provider seeder counts are a snapshot, not proof a torrent works.\n\n'
            'Smooth: favors TV-friendly formats, 1080p/720p, efficient codecs, healthy seeders and smaller files.\n\n'
            'Default: uses your normal Orvix source-priority settings.\n\n'
            'Compatible only: hides sources that look risky for a typical TV decoder, such as 8K, AV1, Hi10P/10-bit AVC, or Dolby Vision-only releases. It does not change the player or torrent engine.',
          ),
        ),
        actions: [
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  Future<void> _play(SourceResult source) async {
    if (_openingResource != null) return;
    // Busy from the first OK, so a second press cannot open a second player.
    setState(() => _openingResource = source.resource);

    // Any source plays when chosen, checked or not. A running Re-check
    // stops here so its probes never compete with the chosen stream.
    await _liveProbe.prepareForPlayback(source);
    _probeHandedToPlayback = true;

    final callback = widget.onPlaySource;
    if (callback == null) {
      if (mounted) Navigator.of(context).pop(source);
      return;
    }

    try {
      await callback(source);
      // The player closed and this browser is shown again.
      _liveProbe.resumeAfterPlayback();
      _probeHandedToPlayback = false;
      if (mounted) setState(() {});
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Could not play this source: $error'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    } finally {
      if (mounted) setState(() => _openingResource = null);
    }
  }

  @override
  void dispose() {
    if (!_probeHandedToPlayback) {
      unawaited(_liveProbe.release());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final episode = widget.episode;
    final title = episode == null
        ? widget.item.title
        : '${widget.item.title} • ${episode.label}';
    final subtitle = episode == null
        ? [
            if ((widget.item.year ?? '').trim().isNotEmpty) widget.item.year!,
            if ((widget.item.runtime ?? '').trim().isNotEmpty)
              widget.item.runtime!,
          ].join(' • ')
        : episode.title.trim();
    final art = (widget.item.background ?? '').trim().isNotEmpty
        ? widget.item.background
        : widget.item.poster;
    final visibleCount =
        _loading || _error != null ? null : _visibleResults.length;

    return Scaffold(
      backgroundColor: TvColors.background,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Title artwork behind a fixed scrim: no live blur, so it costs
          // one decoded image and two gradients on low-end TV hardware.
          if ((art ?? '').trim().isNotEmpty)
            Positioned.fill(
              child: Opacity(
                opacity: .42,
                child: TvNetworkImage(
                  key: const ValueKey('tv-picker-backdrop'),
                  url: art,
                  cacheWidth: tvCacheWidth(context, 960, max: 1280),
                  alignment: Alignment.topRight,
                  placeholder: const SizedBox.shrink(),
                ),
              ),
            ),
          const Positioned.fill(child: _TvSourceScrim()),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  _tvPickerHorizontal, 24, _tvPickerHorizontal, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      _TvHeaderButton(
                        tooltip: 'Back',
                        icon: Icons.arrow_back_rounded,
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'Choose source',
                              style: TextStyle(
                                color: TvColors.textMuted,
                                fontSize: 13,
                                height: 1.2,
                                fontWeight: FontWeight.w500,
                                letterSpacing: .3,
                              ),
                            ),
                            const SizedBox(height: 2),
                            // One line: when it is too long the details go
                            // first, then the end of the title.
                            Text.rich(
                              TextSpan(
                                text: title,
                                children: [
                                  if (subtitle.isNotEmpty)
                                    TextSpan(
                                      text: '    $subtitle',
                                      style: const TextStyle(
                                        color: TvColors.textMuted,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500,
                                        letterSpacing: 0,
                                      ),
                                    ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: TvColors.text,
                                fontSize: 22,
                                height: 1.2,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      if (visibleCount != null)
                        _TvSourceCount(
                          shown: visibleCount,
                          total: _results.length,
                        ),
                      const SizedBox(width: 14),
                      _TvHeaderButton(
                        tooltip: 'Refresh',
                        icon: Icons.refresh_rounded,
                        onPressed:
                            _loading ? null : () => _load(refresh: true),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _sourceControls(),
                  const SizedBox(height: 10),
                  Expanded(child: _body()),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sourceControls() {
    final free = _sort == _TvSourceSort.free;
    final liveSummary =
        free && !_loading ? _liveProbe.summary(_results).text : null;
    // Rows of controls grow with the TV's text size instead of clipping it.
    final scaler = MediaQuery.textScalerOf(context);
    double rowHeight(double base) =>
        scaler.scale(base).clamp(base, base * 1.6).toDouble();
    int countFor(String? provider) => provider == null
        ? _results.length
        : _results.where((source) => source.provider == provider).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // How the list is ordered and what it shows, then the actions at the
        // right edge.
        _TvControlRow(
          key: const ValueKey('tv-sources-controls'),
          height: rowHeight(TvMetrics.controlHeight),
          leading: [
            _TvModeGroup(
              children: [
                _TvFilterChip(
                  selected: _sort == _TvSourceSort.free,
                  segment: true,
                  label: 'Free P2P',
                  icon: Icons.bolt_rounded,
                  onPressed: () => setState(() => _sort = _TvSourceSort.free),
                ),
                _TvFilterChip(
                  selected: _sort == _TvSourceSort.smooth,
                  segment: true,
                  label: 'Smooth',
                  icon: Icons.speed_rounded,
                  onPressed: () =>
                      setState(() => _sort = _TvSourceSort.smooth),
                ),
                _TvFilterChip(
                  selected: _sort == _TvSourceSort.best,
                  segment: true,
                  label: 'Default',
                  icon: Icons.tune_rounded,
                  onPressed: () => setState(() => _sort = _TvSourceSort.best),
                ),
              ],
            ),
            const SizedBox(width: 12),
            _TvFilterChip(
              selected: _compatibilityOnly,
              toggle: true,
              label: 'Compatible only',
              icon: Icons.tv_rounded,
              onPressed: () => setState(
                () => _compatibilityOnly = !_compatibilityOnly,
              ),
            ),
            const SizedBox(width: 8),
            _TvFilterChip(
              selected: false,
              label: 'Order',
              icon: Icons.swap_vert_rounded,
              onPressed: () => unawaited(_showPriorityEditor()),
            ),
          ],
          trailing: [
            if (free) ...[
              _TvFilterChip(
                selected: false,
                busy: _liveProbe.isRunning,
                label: 'Re-check live',
                icon: Icons.radar_rounded,
                onPressed: _recheckLive,
              ),
              const SizedBox(width: 8),
            ],
            _TvFilterChip(
              selected: false,
              iconOnly: true,
              label: 'What are these?',
              icon: Icons.question_mark_rounded,
              onPressed: () => unawaited(_showSourceModeHelp()),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // Which provider's results are listed.
        _TvControlRow(
          height: rowHeight(_TvProviderTab.height),
          leading: [
            _TvProviderTab(
              selected: _providerFilter == null,
              label: 'All',
              count: _loading ? null : countFor(null),
              onPressed: () => setState(() => _providerFilter = null),
            ),
            for (final provider in _providers) ...[
              const SizedBox(width: 2),
              _TvProviderTab(
                selected: _providerFilter == provider,
                label: provider,
                count: countFor(provider),
                onPressed: () => setState(() => _providerFilter = provider),
              ),
            ],
          ],
        ),
        if (free && liveSummary != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                _liveProbe.isRunning
                    ? Icons.radar_rounded
                    : Icons.sensors_rounded,
                size: 15,
                color: _liveProbe.noLiveConfirmed
                    ? TvColors.textDim
                    : TvColors.primary,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  _liveProbe.noLiveConfirmed
                      ? '$liveSummary — no source delivered live data; choose one or re-check'
                      : liveSummary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TvText.caption,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// Live health replaces the static provider-metadata assessment once a
  /// source has been checked; unchecked sources keep the static hint.
  FreeSourceAssessment _freeAssessment(SourceResult source) {
    final health = _liveProbe.healthFor(source);
    if (health == null) return widget.sources.assessFreePlayback(source);
    final checking = health.state == FreeP2pHealthState.checking;
    return FreeSourceAssessment(
      label: health.label,
      detail: health.metrics ??
          (checking
              ? 'Checking whether this torrent delivers media right now.'
              : health.isLive
                  ? 'Delivered real media bytes in the live check.'
                  : 'Did not deliver usable media in the live check.'),
      recommended: health.isLive,
      warning: !health.isLive && !checking,
    );
  }

  void _recheckLive() {
    if (_liveProbe.isRunning || _results.isEmpty) return;
    setState(() {
      _liveProbe.clear();
      _liveProbeStarted = false;
    });
    _startLiveProbe();
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: _TvPickerMessage(
          key: ValueKey('tv-sources-loading'),
          busy: true,
          title: 'Finding sources…',
          message: 'Asking your source providers. This can take a few seconds.',
        ),
      );
    }

    final error = _error;
    if (error != null) {
      return Center(
        child: _TvPickerMessage(
          icon: Icons.cloud_off_rounded,
          title: 'Could not load sources',
          message: error,
          action: FilledButton.icon(
            autofocus: true,
            onPressed: () => _load(refresh: true),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Retry'),
          ),
        ),
      );
    }

    final visible = _visibleResults;

    if (visible.isEmpty) {
      final filtered = _providerFilter != null || _compatibilityOnly;
      return Center(
        child: _TvPickerMessage(
          icon: Icons.filter_alt_off_rounded,
          title: 'No sources match the current filters.',
          message: _results.isEmpty
              ? 'Your providers returned nothing for this title. Refresh, or '
                  'check your source providers in Settings.'
              : '${_results.length} sources are hidden by the filters.',
          action: filtered
              ? FilledButton.icon(
                  key: const ValueKey('tv-sources-clear-filters'),
                  autofocus: true,
                  onPressed: () => setState(() {
                    _providerFilter = null;
                    _compatibilityOnly = false;
                  }),
                  icon: const Icon(Icons.filter_alt_off_rounded),
                  label: const Text('Show all sources'),
                )
              : null,
        ),
      );
    }

    String rowKey(SourceResult source) =>
        'tv-source-${widget.sources.sourceIdentity(source, seriesWide: false)}';
    final indexByKey = <String, int>{
      for (var i = 0; i < visible.length; i++) rowKey(visible[i]): i,
    };

    // ListView.builder with findChildIndexCallback keeps each row's element,
    // and therefore its focus, attached to the same source when a live-check
    // checkpoint reorders the list. Focus follows the source instead of
    // jumping to whichever row now occupies the old index.
    return TvGridClip(
      child: ListView.builder(
        clipBehavior: Clip.none,
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 36),
        itemCount: visible.length,
        findChildIndexCallback: (key) =>
            key is ValueKey<String> ? indexByKey[key.value] : null,
        itemBuilder: (context, index) {
          final source = visible[index];
          final pinned = widget.sources.matchesPinned(
            source,
            _pinnedIdentity,
            seriesWide: _seriesWidePin,
          );
          final free = _sort == _TvSourceSort.free;
          return Padding(
            key: ValueKey(rowKey(source)),
            padding: EdgeInsets.only(
              bottom: index == visible.length - 1 ? 0 : 6,
            ),
            child: _TvSourceRow(
              source: source,
              assessment: free ? _freeAssessment(source) : null,
              freeP2p: free,
              pinned: pinned,
              autofocus: index == 0,
              busy: _openingResource == source.resource,
              onPressed: () => unawaited(_play(source)),
              onPinRequest: () => unawaited(_confirmPin(source)),
            ),
          );
        },
      ),
    );
  }
}

/// The release line of a source title. Orvix puts a summary line in front
/// of the release name ("🎞 BluRay • 📺 1080P • 👥 72 seeders • 💾 4 GB");
/// on TV that summary is shown as structured facts instead, so it is not
/// repeated above the name.
@visibleForTesting
String tvSourceReleaseName(String title) {
  final lines = title
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  if (lines.length > 1 &&
      lines.first.contains('👥') &&
      lines.first.contains('💾')) {
    return lines.skip(1).join(' • ');
  }
  return lines.join(' • ');
}

/// The short resolution label of the quality tile: 4K, 1080p, 720p…
@visibleForTesting
String tvSourceQualityLabel(SourceResult source) {
  final raw = (source.quality ?? source.releaseQuality ?? '').trim();
  if (raw.isEmpty) return '—';
  final upper = raw.toUpperCase();
  if (upper.contains('2160') || upper.contains('4K')) return '4K';
  final p = RegExp(r'^(\d{3,4})P$').firstMatch(upper);
  if (p != null) return '${p.group(1)}p';
  return upper;
}

/// Dims the artwork towards the list side and the bottom so every line of
/// text stays readable on any picture.
class _TvSourceScrim extends StatelessWidget {
  const _TvSourceScrim();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [Color(0xF7000000), Color(0xE0000000), Color(0x9E000000)],
          stops: [0, .55, 1],
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x00000000), Color(0xFF000000)],
            stops: [.35, .92],
          ),
        ),
      ),
    );
  }
}

/// How many sources are listed, as plain text beside the title.
class _TvSourceCount extends StatelessWidget {
  const _TvSourceCount({required this.shown, required this.total});

  final int shown;
  final int total;

  @override
  Widget build(BuildContext context) {
    final filtered = shown != total;
    return Padding(
      key: const ValueKey('tv-sources-count'),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(
            text: filtered ? '$shown' : '$total',
            style: const TextStyle(
              color: TvColors.text,
              fontWeight: FontWeight.w600,
            ),
          ),
          TextSpan(text: filtered ? ' of $total sources' : ' sources'),
        ]),
        style: const TextStyle(
          color: TvColors.textMuted,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// Loading, error and empty states of the list area.
class _TvPickerMessage extends StatelessWidget {
  const _TvPickerMessage({
    super.key,
    this.icon,
    this.busy = false,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData? icon;
  final bool busy;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 48,
            height: 48,
            child: busy
                ? const Padding(
                    padding: EdgeInsets.all(10),
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: TvColors.primary,
                    ),
                  )
                : Icon(icon, size: 40, color: TvColors.textMuted),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TvText.section,
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TvText.body,
          ),
          if (action != null) ...[
            const SizedBox(height: 18),
            action!,
          ],
        ],
      ),
    );
  }
}

class _TvSourceRow extends StatefulWidget {
  const _TvSourceRow({
    required this.source,
    required this.assessment,
    required this.freeP2p,
    required this.pinned,
    required this.autofocus,
    required this.busy,
    required this.onPressed,
    required this.onPinRequest,
  });

  final SourceResult source;
  final FreeSourceAssessment? assessment;

  /// Free P2P mode: provider seed/peer counts are labelled as reported
  /// snapshots so they are not read as live evidence.
  final bool freeP2p;
  final bool pinned;
  final bool autofocus;
  final bool busy;
  final VoidCallback onPressed;
  final VoidCallback onPinRequest;

  @override
  State<_TvSourceRow> createState() => _TvSourceRowState();
}

class _TvSourceRowState extends State<_TvSourceRow> {
  bool _focused = false;
  late final TvHoldOk _holdOk;

  @override
  void initState() {
    super.initState();
    _holdOk = TvHoldOk(
      onTap: () {
        if (!widget.busy) widget.onPressed();
      },
      onHold: () {
        if (!widget.busy) widget.onPinRequest();
      },
    );
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (widget.busy) return KeyEventResult.handled;
    return _holdOk.handle(event);
  }

  @override
  void dispose() {
    _holdOk.reset();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final focused = _focused;
    final reported = widget.freeP2p ? ' reported' : '';
    final assessment = widget.assessment;
    // What decides between two sources is brighter; an icon marks only what
    // is out of the ordinary.
    final facts = <Widget>[
      _TvSourceFact(source.provider, focused: focused),
      if (source.sizeLabel != null)
        _TvSourceFact(source.sizeLabel!, strong: true, focused: focused),
      if (source.seeders != null)
        _TvSourceFact('${source.seeders} seeders$reported',
            strong: true, focused: focused),
      if (source.peers != null)
        _TvSourceFact('${source.peers} peers$reported', focused: focused),
      _TvSourceFact(source.isMagnet ? 'P2P' : 'Direct', focused: focused),
      if (source.cached)
        _TvSourceFact('Cached', icon: Icons.bolt_rounded, focused: focused),
      if (source.preferredGroup)
        _TvSourceFact('Preferred group',
            icon: Icons.star_rounded, focused: focused),
    ];

    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (value) {
        if (!value) {
          _holdOk.reset();
        }
        setState(() => _focused = value);
        if (value) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _focused) tvReveal(context, margin: 24);
          });
        }
      },
      onKeyEvent: _handleKey,
      child: AnimatedScale(
        scale: focused ? TvMetrics.wideFocusScale : 1,
        duration: TvMetrics.focusDuration,
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: TvMetrics.focusDuration,
          decoration: BoxDecoration(
            color: focused ? TvColors.cardFocused : TvColors.card,
            borderRadius: BorderRadius.circular(TvMetrics.radius),
          ),
          foregroundDecoration: tvFocusRing(focused),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              canRequestFocus: false,
              focusColor: Colors.transparent,
              hoverColor: Colors.transparent,
              splashColor: Colors.transparent,
              onTap: widget.busy ? null : widget.onPressed,
              onLongPress: widget.busy ? null : widget.onPinRequest,
              borderRadius: BorderRadius.circular(TvMetrics.radius),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 9, 14, 9),
                child: Row(
                  children: [
                    _TvQualityLabel(source: source, focused: focused),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tvSourceReleaseName(source.title),
                            // The full name when focused, one tidy line
                            // otherwise.
                            maxLines: focused ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: focused
                                  ? TvColors.text
                                  : const Color(0xFFDADADA),
                              fontSize: 15,
                              height: 1.3,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(spacing: 14, runSpacing: 3, children: facts),
                          if (assessment != null) ...[
                            const SizedBox(height: 4),
                            _TvAssessmentLine(assessment: assessment),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    _TvPlayAffordance(
                      focused: focused,
                      busy: widget.busy,
                      pinned: widget.pinned,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Resolution with the release type under it, as a column of plain text:
/// 4K and 1080p in white, everything else quieter.
class _TvQualityLabel extends StatelessWidget {
  const _TvQualityLabel({required this.source, required this.focused});

  final SourceResult source;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    final label = tvSourceQualityLabel(source);
    final hd = label == '4K' || label == '1080p';
    final kind = source.quality != null ? source.releaseQuality : null;
    return SizedBox(
      // Holds "1080p" and "WEB-DL", also with the TV's larger text.
      width: MediaQuery.textScalerOf(context).scale(56).clamp(56.0, 84.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.fade,
            softWrap: false,
            style: TextStyle(
              color: hd ? TvColors.text : TvColors.textMuted,
              fontSize: 18,
              height: 1.15,
              fontWeight: FontWeight.w700,
              letterSpacing: -.2,
            ),
          ),
          if (kind != null) ...[
            const SizedBox(height: 2),
            Text(
              kind,
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: TextStyle(
                color: focused ? TvColors.textMuted : TvColors.textDim,
                fontSize: 13,
                height: 1.2,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TvSourceFact extends StatelessWidget {
  const _TvSourceFact(
    this.label, {
    this.icon,
    this.strong = false,
    required this.focused,
  });

  final String label;
  final IconData? icon;
  final bool strong;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      label,
      style: TvText.caption.copyWith(
        height: 1.25,
        color: strong || focused ? const Color(0xFFD6D6D6) : TvColors.textDim,
      ),
    );
    if (icon == null) return text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: TvColors.primary),
        const SizedBox(width: 4),
        text,
      ],
    );
  }
}

/// The Free P2P status (RECOMMENDED, LIVE, STALLED…) behind a small light,
/// and the reason in the same line.
class _TvAssessmentLine extends StatelessWidget {
  const _TvAssessmentLine({required this.assessment});

  final FreeSourceAssessment assessment;

  @override
  Widget build(BuildContext context) {
    final color = assessment.warning
        ? TvColors.danger
        : assessment.recommended
            ? TvColors.primary
            : TvColors.textMuted;
    return Row(
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 7),
        Text(
          assessment.label,
          maxLines: 1,
          style: TvText.caption.copyWith(
            color: const Color(0xFFD6D6D6),
            height: 1.25,
            fontWeight: FontWeight.w600,
            letterSpacing: .4,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            assessment.detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TvText.caption.copyWith(height: 1.25),
          ),
        ),
      ],
    );
  }
}

/// Play on OK. The focused row also tells that holding OK pins the source; a
/// pinned one always says so. The space is the same in every state, so
/// nothing moves with the focus.
class _TvPlayAffordance extends StatelessWidget {
  const _TvPlayAffordance({
    required this.focused,
    required this.busy,
    required this.pinned,
  });

  final bool focused;
  final bool busy;
  final bool pinned;

  @override
  Widget build(BuildContext context) {
    final hint = pinned
        ? 'Pinned'
        : focused && !busy
            ? 'Hold OK'
            : null;
    final hintColor = pinned ? TvColors.primary : TvColors.textMuted;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 70),
          child: hint == null
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Icon(
                      pinned
                          ? Icons.push_pin_rounded
                          : Icons.push_pin_outlined,
                      size: 14,
                      color: hintColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      hint,
                      style: TvText.caption.copyWith(color: hintColor),
                    ),
                  ],
                ),
        ),
        const SizedBox(width: 12),
        AnimatedContainer(
          duration: TvMetrics.focusDuration,
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: focused && !busy ? TvColors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
          ),
          child: busy
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: TvColors.primary,
                  ),
                )
              : TvIcon(
                  Icons.play_arrow_rounded,
                  size: 18,
                  color: focused ? TvColors.onPrimary : TvColors.textDim,
                ),
        ),
      ],
    );
  }
}

enum _TvSourceSort { free, smooth, best }

/// The three ordering modes as one segmented control.
class _TvModeGroup extends StatelessWidget {
  const _TvModeGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: TvColors.card,
        borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
      ),
      // Every segment is as tall as the control.
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// One line of controls: [leading] from the left, [trailing] at the right
/// edge. When large text makes them wider than the screen, the line scrolls
/// with the focus instead of cutting a control off.
class _TvControlRow extends StatelessWidget {
  const _TvControlRow({
    super.key,
    required this.height,
    required this.leading,
    this.trailing = const [],
  });

  final double height;
  final List<Widget> leading;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: leading,
                ),
                if (trailing.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [const SizedBox(width: 12), ...trailing],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A picker control: a mode segment, a toggle, or a quiet action.
///
/// Focus is a solid lime fill with black text; the selected one keeps a
/// raised fill with lime text, so the two never look alike.
class _TvFilterChip extends StatefulWidget {
  const _TvFilterChip({
    required this.selected,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.segment = false,
    this.toggle = false,
    this.busy = false,
    this.iconOnly = false,
  });

  final bool selected;
  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  /// One of the mode segments, which share one background.
  final bool segment;

  /// An on/off option: on shows a check.
  final bool toggle;

  /// A running action (Re-check live): the icon turns into a spinner.
  final bool busy;

  /// Shows [label] over the icon only while it has the focus.
  final bool iconOnly;

  @override
  State<_TvFilterChip> createState() => _TvFilterChipState();
}

class _TvFilterChipState extends State<_TvFilterChip> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final focused = _focused;
    final Color fill;
    final Color foreground;
    if (focused) {
      fill = TvColors.primary;
      foreground = TvColors.onPrimary;
    } else if (selected) {
      fill = const Color(0xFF2A2A2A);
      foreground = TvColors.primary;
    } else {
      fill = TvColors.card;
      foreground = widget.segment ? TvColors.textMuted : TvColors.text;
    }
    final icon = selected && widget.toggle ? Icons.check_rounded : widget.icon;
    final glyph = widget.busy
        ? SizedBox.square(
            dimension: TvMetrics.controlIcon,
            child: Padding(
              padding: const EdgeInsets.all(1),
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: foreground,
              ),
            ),
          )
        : Icon(icon, size: TvMetrics.controlIcon, color: foreground);
    final control = AnimatedContainer(
      duration: TvMetrics.focusDuration,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
        boxShadow: focused ? tvLift : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          focusColor: Colors.transparent,
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          onFocusChange: (value) {
            setState(() => _focused = value);
            if (value) tvReveal(context, margin: 24);
          },
          onTap: widget.onPressed,
          borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
          child: widget.iconOnly
              ? SizedBox(width: TvMetrics.controlHeight, child: glyph)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(11, 0, 14, 0),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      glyph,
                      const SizedBox(width: 7),
                      Text(
                        widget.label,
                        style: TvText.control.copyWith(color: foreground),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: widget.label,
      excludeSemantics: true,
      child: !widget.iconOnly
          ? control
          : Stack(
              clipBehavior: Clip.none,
              fit: StackFit.passthrough,
              children: [
                control,
                if (focused)
                  Positioned(
                    right: 0,
                    bottom: TvMetrics.controlHeight + 1,
                    child: Text(
                      widget.label,
                      style: TvText.caption.copyWith(color: TvColors.text),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// A provider filter: text with a count; the selected one is lime and
/// underlined, the focused one gets the lime fill.
class _TvProviderTab extends StatefulWidget {
  const _TvProviderTab({
    required this.selected,
    required this.label,
    required this.count,
    required this.onPressed,
  });

  static const height = 32.0;

  final bool selected;
  final String label;
  final int? count;
  final VoidCallback onPressed;

  @override
  State<_TvProviderTab> createState() => _TvProviderTabState();
}

class _TvProviderTabState extends State<_TvProviderTab> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final focused = _focused;
    final color = focused
        ? TvColors.onPrimary
        : selected
            ? TvColors.primary
            : TvColors.textMuted;
    return Semantics(
      button: true,
      selected: selected,
      label: widget.label,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: TvMetrics.focusDuration,
        decoration: BoxDecoration(
          color: focused ? TvColors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            focusColor: Colors.transparent,
            hoverColor: Colors.transparent,
            splashColor: Colors.transparent,
            onFocusChange: (value) {
              setState(() => _focused = value);
              if (value) tvReveal(context, margin: 24);
            },
            onTap: widget.onPressed,
            borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.label,
                        style: TvText.control.copyWith(
                          color: color,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                        ),
                      ),
                      if (widget.count != null) ...[
                        const SizedBox(width: 6),
                        Text(
                          '${widget.count}',
                          style: TvText.caption.copyWith(
                            color: color.withValues(alpha: .7),
                            height: 1.2,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  AnimatedContainer(
                    duration: TvMetrics.focusDuration,
                    height: 2,
                    width: selected && !focused ? 18 : 0,
                    decoration: BoxDecoration(
                      color: TvColors.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Back and Refresh: a dark square, solid lime under focus.
class _TvHeaderButton extends StatefulWidget {
  const _TvHeaderButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  State<_TvHeaderButton> createState() => _TvHeaderButtonState();
}

class _TvHeaderButtonState extends State<_TvHeaderButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.tooltip,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: TvMetrics.focusDuration,
        width: TvMetrics.controlHeight,
        height: TvMetrics.controlHeight,
        decoration: BoxDecoration(
          color: _focused ? TvColors.primary : TvColors.cardRaised,
          borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
          boxShadow: _focused ? tvLift : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            canRequestFocus: enabled,
            borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
            focusColor: Colors.transparent,
            hoverColor: Colors.transparent,
            splashColor: Colors.transparent,
            onFocusChange: (value) => setState(() => _focused = value),
            onTap: widget.onPressed,
            child: Center(
              child: Icon(
                widget.icon,
                size: TvMetrics.buttonIcon,
                color: _focused
                    ? TvColors.onPrimary
                    : enabled
                        ? TvColors.text
                        : TvColors.textDim,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
