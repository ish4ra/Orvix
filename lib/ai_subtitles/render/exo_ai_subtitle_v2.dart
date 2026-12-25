import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../models/media_item.dart';
import '../../services/orvix_exo_player.dart';
import '../acquire/app_sources.dart';
import '../acquire/extraction/extraction_backend.dart';
import '../acquire/media_context.dart';
import '../ai_subtitle_controller.dart';
import '../translate/app_managed_auth.dart';
import '../v2_engine_preferences.dart';
import 'clocks/exo_clock.dart';
import 'mpv_ai_subtitle_v2.dart';
import 'sinhala_subtitle_layer.dart';

/// The V2 engine as the ExoPlayer screen uses it (D4): an [ExoClock], an
/// [AiSubtitleController] and the same [SinhalaSubtitleLayer] the MPV
/// player shows.
///
/// It lives here, not in the player screen, so the screen's hook stays a
/// few lines that can be reverted on their own.
class ExoAiSubtitleV2 {
  ExoAiSubtitleV2._(this.clock, this.controller);

  /// Wraps an existing [clock] and [controller]; for tests that drive the
  /// engine with fakes.
  @visibleForTesting
  factory ExoAiSubtitleV2.withController({
    required ExoClock clock,
    required AiSubtitleController controller,
  }) {
    controller.attachClock(clock);
    return ExoAiSubtitleV2._(clock, controller);
  }

  /// Replaces the controller [attachIfEnabled] creates once the kill switch
  /// and AI Sinhala are both on. Tests only.
  @visibleForTesting
  static AiSubtitleController Function(V2EnginePreferences preferences)?
      debugControllerFactory;

  final ExoClock clock;
  final AiSubtitleController controller;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  /// Creates the V2 engine only when the kill switch
  /// `orvix_ai_sub_engine_v2_v1` is on **and** [aiSinhalaEnabled] says the
  /// user turned AI Sinhala on. Otherwise returns null without creating
  /// anything, which is the default for every user.
  ///
  /// [player] is the native player's controller; it may be null while the
  /// screen is still creating it (see [bindPlayer]). [mediaContext] and
  /// [startsAt], the position a resumed film goes on at, are only called
  /// once the engine is being created. [userOffset] is the screen's current
  /// subtitle delay. [beforePlayback]: the video has not been opened yet, so
  /// "Translate full subtitle before playing" applies when it is on.
  static Future<ExoAiSubtitleV2?> attachIfEnabled({
    required Future<bool> Function() aiSinhalaEnabled,
    required String title,
    ValueListenable<OrvixExoValue>? player,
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
    final clock = ExoClock.forPlayer(player, startingAt: start);
    final controller = debugControllerFactory?.call(prefs) ??
        AiSubtitleController(
          preferences: prefs,
          managedAuth: AppManagedAuth.current(),
          transcriptSources: media == null
              ? null
              : transcriptSources ??
                  AppTranscriptSources.factory(item: item, episode: episode),
        );
    controller
      ..attachClock(clock)
      ..setUserOffset(userOffset);
    unawaited(controller.startSession(
      mediaIdentity: MpvAiSubtitleV2.mediaIdentityFor(
        title: title,
        item: item,
        episode: episode,
      ),
      metadata: MpvAiSubtitleV2.metadataFor(
        title: title,
        item: item,
        episode: episode,
      ),
      media: media,
      wholeTitleFirst: wholeTitleFirst,
    ));
    return ExoAiSubtitleV2._(clock, controller);
  }

  /// Whether the screen should create the V2 engine: the kill switch is
  /// read first and, while it is off (the default), [aiSinhalaEnabled] is
  /// not even asked. The same rule as the MPV player.
  static Future<bool> shouldAttach({
    required V2EnginePreferences preferences,
    required Future<bool> Function() aiSinhalaEnabled,
  }) =>
      MpvAiSubtitleV2.shouldAttach(
        preferences: preferences,
        aiSinhalaEnabled: aiSinhalaEnabled,
      );

  /// Describes the file ExoPlayer opens for the transcript race. The rules
  /// are the MPV player's: see [MpvAiSubtitleV2.mediaContextFor].
  static MediaContext mediaContextFor({
    required String url,
    required String title,
    String? aiSourceUrl,
    MediaItem? item,
    EpisodeItem? episode,
    String? releaseHint,
    Duration initialPlayhead = Duration.zero,
    Duration? mediaDuration,
  }) =>
      MpvAiSubtitleV2.mediaContextFor(
        url: url,
        title: title,
        aiSourceUrl: aiSourceUrl,
        item: item,
        episode: episode,
        releaseHint: releaseHint,
        initialPlayhead: initialPlayhead,
        mediaDuration: mediaDuration,
      );

  /// The film's own subtitle that shows while V2 has nothing to draw: the
  /// English text V2 itself would read, or else English pictures.
  static OrvixExoTrack? standInFrom(List<OrvixExoTrack> tracks) {
    final index = MpvAiSubtitleV2.indexOfStandIn(<EmbeddedSubtitleTrack>[
      for (final (index, track) in tracks.indexed)
        if (track.isText && track.supported)
          EmbeddedSubtitleTrack(
            trackIndex: index,
            language: track.language?.toLowerCase() ?? '',
            title: track.label ?? '',
            isBitmap: track.isBitmapSubtitle,
            isForced: track.forced,
          ),
    ]);
    return index == null ? null : tracks[index];
  }

  /// Follows the screen's current native player. The screen replaces it
  /// when it retries a stream; null detaches.
  void bindPlayer(ValueListenable<OrvixExoValue>? player) {
    if (_disposed) return;
    clock.bindPlayer(player);
  }

  /// The user's subtitle delay: positive shows subtitles later.
  void setOffset(Duration offset) {
    if (_disposed) return;
    controller.setUserOffset(offset);
  }

  /// The overlay for the player's stack. It never takes focus or touches
  /// (see [SinhalaSubtitleLayer]), so the TV remote keeps the controls.
  ///
  /// [textBuilder] draws the lines in the player's subtitle style, so size,
  /// color, outline and background apply to AI Sinhala as well.
  Widget buildLayer({
    double bottomPadding = 48,
    double? topPadding,
    double? horizontalPadding,
    double? fontSize,
    SubtitleTextBuilder? textBuilder,
    Alignment alignment = Alignment.center,
    EdgeInsets hudPadding = const EdgeInsets.only(top: 16, right: 16),
    double hudFontSize = 12,
  }) =>
      SinhalaSubtitleLayer(
        key: const ValueKey<String>('orvix-ai-sub-v2-exo-layer'),
        controller: controller,
        textBuilder: textBuilder,
        alignment: alignment,
        hudPadding: hudPadding,
        hudFontSize: hudFontSize,
        style: const SinhalaSubtitleStyle().copyWith(
          bottomPadding: bottomPadding,
          topPadding: topPadding,
          horizontalPadding: horizontalPadding,
          fontSize: fontSize,
        ),
      );

  /// Stops translation and releases the clock's player listener.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    controller.dispose();
    await clock.dispose();
  }
}
