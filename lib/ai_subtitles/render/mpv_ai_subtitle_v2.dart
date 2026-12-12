import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' as mk;

import '../../models/media_item.dart';
import '../ai_subtitle_controller.dart';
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

  final MediaKitClock clock;
  final AiSubtitleController controller;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  /// Creates the V2 engine for [player] only when the kill switch
  /// `orvix_ai_sub_engine_v2_v1` is on **and** [aiSinhalaEnabled] says the
  /// user turned AI Sinhala on. Otherwise returns null without creating
  /// anything, which is the default for every user.
  static Future<MpvAiSubtitleV2?> attachIfEnabled({
    required mk.Player player,
    required Future<bool> Function() aiSinhalaEnabled,
    required String title,
    MediaItem? item,
    EpisodeItem? episode,
    V2EnginePreferences? preferences,
  }) async {
    final prefs = preferences ?? V2EnginePreferences();
    if (!await shouldAttach(
      preferences: prefs,
      aiSinhalaEnabled: aiSinhalaEnabled,
    )) {
      return null;
    }
    final clock = MediaKitClock(player);
    final controller = AiSubtitleController(preferences: prefs)
      ..attachClock(clock);
    unawaited(controller.startSession(
      mediaIdentity:
          mediaIdentityFor(title: title, item: item, episode: episode),
      metadata: metadataFor(title: title, item: item, episode: episode),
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
