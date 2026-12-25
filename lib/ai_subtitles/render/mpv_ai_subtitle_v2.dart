import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' as mk;

import '../../models/media_item.dart';
import '../acquire/app_sources.dart';
import '../acquire/extraction/extraction_backend.dart';
import '../acquire/media_context.dart';
import '../acquire/sources/embedded_progressive_source.dart';
import '../ai_subtitle_controller.dart';
import '../translate/app_managed_auth.dart';
import '../translate/contract/prompt_builder.dart';
import '../v2_engine_preferences.dart';
import 'clocks/media_kit_clock.dart';
import 'sinhala_subtitle_layer.dart';

/// The V2 engine as one MPV player screen uses it: a [MediaKitClock], an
/// [AiSubtitleController] and the [SinhalaSubtitleLayer] they drive.
///
/// It lives here, not in the player screen, so the player's hook stays a
/// few lines that can be reverted on their own.
class MpvAiSubtitleV2 {
  MpvAiSubtitleV2._(this.clock, this.controller);

  /// Replaces the controller [attachIfEnabled] creates once the kill switch
  /// and AI Sinhala are both on. Tests only.
  @visibleForTesting
  static AiSubtitleController Function(V2EnginePreferences preferences)?
      debugControllerFactory;

  final MediaKitClock clock;
  final AiSubtitleController controller;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  /// Creates the V2 engine for [player] only when the kill switch
  /// `orvix_ai_sub_engine_v2_v1` is on **and** [aiSinhalaEnabled] says the
  /// user turned AI Sinhala on. Otherwise returns null without creating
  /// anything, which is the default for every user.
  ///
  /// [mediaContext] describes the playing file for the transcript race, and
  /// [startsAt] is the position a resumed film goes on at. Both are only
  /// called once the engine is being created. [beforePlayback]: the video has
  /// not been opened yet, so "Translate full subtitle before playing" applies
  /// when it is on.
  static Future<MpvAiSubtitleV2?> attachIfEnabled({
    required mk.Player player,
    required Future<bool> Function() aiSinhalaEnabled,
    required String title,
    MediaItem? item,
    EpisodeItem? episode,
    V2EnginePreferences? preferences,
    MediaContext Function()? mediaContext,
    Future<Duration> Function()? startsAt,
    TranscriptSourcesFactory? transcriptSources,
    Duration userOffset = Duration.zero,
    bool beforePlayback = false,
  }) async {
    final prefs = preferences ?? V2EnginePreferences();
    if (!await shouldAttach(
      preferences: prefs,
      aiSinhalaEnabled: aiSinhalaEnabled,
    )) {
      return null;
    }
    final start = await startsAt?.call() ?? Duration.zero;
    final wholeTitleFirst =
        beforePlayback && await prefs.isPretranslateFullEnabled();
    MediaContext? media;
    if (mediaContext != null) {
      try {
        media = mediaContext();
      } catch (error) {
        // The session reports it: it has nothing to look for.
        media = MediaContext(mediaUrl: '', title: title);
        transcriptSources = (_) => throw error;
      }
    }
    final clock = MediaKitClock(player, startingAt: start);
    final controller = (debugControllerFactory?.call(prefs) ??
        AiSubtitleController(
          preferences: prefs,
          managedAuth: AppManagedAuth.current(),
          transcriptSources: media == null
              ? null
              : transcriptSources ??
                  AppTranscriptSources.factory(item: item, episode: episode),
        ))
      ..attachClock(clock)
      ..setUserOffset(userOffset);
    unawaited(controller.startSession(
      mediaIdentity:
          mediaIdentityFor(title: title, item: item, episode: episode),
      metadata: metadataFor(title: title, item: item, episode: episode),
      media: media,
      wholeTitleFirst: wholeTitleFirst,
    ));
    return MpvAiSubtitleV2._(clock, controller);
  }

  /// Whether the player should create the V2 engine: the kill switch is
  /// read first and, while it is off (the default), [aiSinhalaEnabled] is
  /// not even asked.
  static Future<bool> shouldAttach({
    required V2EnginePreferences preferences,
    required Future<bool> Function() aiSinhalaEnabled,
  }) async {
    if (!await preferences.isV2EngineEnabled()) return false;
    try {
      return await aiSinhalaEnabled();
    } catch (_) {
      return false;
    }
  }

  /// A stable identity for the translation cache: the catalogue id plus
  /// season and episode, or the title when there is no id.
  static String mediaIdentityFor({
    required String title,
    MediaItem? item,
    EpisodeItem? episode,
  }) {
    final base = item?.id ?? 'title:$title';
    if (episode == null) return base;
    return '$base:${episode.season}:${episode.episode}';
  }

  static TitleMetadata metadataFor({
    required String title,
    MediaItem? item,
    EpisodeItem? episode,
  }) =>
      TitleMetadata(
        title: item?.title ?? title,
        year: int.tryParse(item?.year ?? ''),
        kind: item?.kind.name,
        genres: item?.genres ?? const <String>[],
        season: episode?.season,
        episode: episode?.episode,
      );

  /// Describes the file the player opens for the transcript race: the
  /// local stream engine's `/{infoHash}/{fileIdx}` URL for Free P2P, or the
  /// provider URL behind the engine's `/proxy/?d=` bridge for debrid.
  static MediaContext mediaContextFor({
    required String url,
    required String title,
    String? aiSourceUrl,
    MediaItem? item,
    EpisodeItem? episode,
    String? releaseHint,
    Duration initialPlayhead = Duration.zero,
    Duration? mediaDuration,
  }) {
    final uri = Uri.tryParse(url);
    final onEngine = uri != null &&
        (uri.host == '127.0.0.1' || uri.host == 'localhost') &&
        uri.port == localStreamServerPort;
    String? infoHash;
    int? fileIndex;
    String? original = aiSourceUrl?.trim();
    if (onEngine) {
      final segments = uri.pathSegments;
      if (segments.length >= 2 &&
          RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(segments[0]) &&
          int.tryParse(segments[1]) != null) {
        infoHash = segments[0].toLowerCase();
        fileIndex = int.parse(segments[1]);
      }
      if ((original == null || original.isEmpty) &&
          uri.queryParameters['d']?.trim().isNotEmpty == true) {
        original = uri.queryParameters['d']!.trim();
      }
    }
    final imdbId = item?.id.trim();
    return MediaContext(
      mediaUrl: url,
      originalDebridUrl: original == null || original.isEmpty || original == url
          ? null
          : original,
      title: item?.title ?? title,
      year: int.tryParse(item?.year ?? ''),
      kind: item?.kind.name,
      imdbId:
          imdbId != null && RegExp(r'^tt\d+$').hasMatch(imdbId) ? imdbId : null,
      season: episode?.season,
      episode: episode?.episode,
      releaseName: releaseHint?.trim().isEmpty == true ? null : releaseHint,
      streamServerBaseUrl: onEngine
          ? Uri(scheme: uri.scheme, host: uri.host, port: uri.port).toString()
          : null,
      infoHash: infoHash,
      fileIndex: fileIndex,
      initialPlayhead: initialPlayhead,
      mediaDuration: mediaDuration,
    );
  }

  /// The film's own subtitle that shows while V2 has nothing to draw: the
  /// English text V2 itself would read, or else English pictures.
  static mk.SubtitleTrack? standInFrom(List<mk.SubtitleTrack> tracks) {
    final index = indexOfStandIn(<EmbeddedSubtitleTrack>[
      for (final (index, track) in tracks.indexed)
        if (track.id != 'auto' && track.id != 'no')
          EmbeddedSubtitleTrack(
            trackIndex: index,
            language: track.language?.trim().toLowerCase() ?? '',
            codec: track.codec?.trim().toLowerCase() ?? '',
            title: track.title ?? '',
          ),
    ]);
    return index == null ? null : tracks[index];
  }

  /// See [standInFrom]; returns the `trackIndex` of the track.
  static int? indexOfStandIn(List<EmbeddedSubtitleTrack> tracks) =>
      (EmbeddedProgressiveSource.chooseTrack(tracks) ??
              EmbeddedProgressiveSource.bitmapEnglishTrack(tracks))
          ?.trackIndex;

  /// The user's subtitle delay: positive shows subtitles later.
  void setOffset(Duration offset) {
    if (_disposed) return;
    controller.setUserOffset(offset);
  }

  /// The local stream engine's port (Free P2P and the debrid proxy).
  static const int localStreamServerPort = 11470;

  /// The overlay for the player's stack.
  Widget buildLayer({double bottomPadding = 48, double? fontSize}) =>
      SinhalaSubtitleLayer(
        key: const ValueKey<String>('orvix-ai-sub-v2-layer'),
        controller: controller,
        style: const SinhalaSubtitleStyle().copyWith(
          bottomPadding: bottomPadding,
          fontSize: fontSize,
        ),
      );

  /// Stops translation and releases the clock's player subscriptions.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    controller.dispose();
    await clock.dispose();
  }
}
