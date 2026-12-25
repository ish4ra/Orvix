import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/media_item.dart';
import '../../services/online_subtitle_service.dart';
import '../../services/orvix_backend_config.dart';
import '../ai_subtitle_controller.dart';
import '../core/cancel_token.dart';
import '../translate/app_managed_auth.dart';
import 'extraction/ffmpegkit_tail_backend.dart';
import 'extraction/mkv_index_backend.dart';
import 'extraction/stream_server_backend.dart';
import 'media_context.dart';
import 'sources/addon_source.dart';
import 'sources/cache_source.dart';
import 'sources/embedded_progressive_source.dart';
import 'sources/exact_hash_source.dart';
import 'sources/torbox_sibling_source.dart';
import 'sources/transcript_source.dart';

/// The transcript sources the app races for one V2 session, wired to the
/// app's services. Nothing here runs unless the V2 engine was created,
/// which only happens behind the `orvix_ai_sub_engine_v2_v1` kill switch.
class AppTranscriptSources {
  AppTranscriptSources._();

  /// A [TranscriptSourcesFactory] for [item] (and [episode]).
  static TranscriptSourcesFactory factory({
    MediaItem? item,
    EpisodeItem? episode,
  }) =>
      (request) => <TranscriptSource>[
            if (request.storeRoot != null)
              CacheSource(root: request.storeRoot!, titleKey: request.titleKey),
            // Guests skip it: no movie-hash reads for a lookup they can't make.
            if (exactLookupAvailable())
              ExactHashSource(fetcher: exactClient().fetch),
            TorboxSiblingSource(),
            EmbeddedProgressiveSource(
              backends: [
                MkvIndexBackend(),
                StreamServerBackend(),
                FfmpegKitTailBackend(),
              ],
              playhead: request.playhead,
              wantsWholeTrack: request.wantsWholeTrack,
            ),
            if (item != null) onlineSource(item: item, episode: episode),
          ];

  /// Whether a user is signed in (and this is not a test build), which the
  /// exact-hash lookup needs.
  static bool exactLookupAvailable() {
    if (OrvixBackendConfig.isTestBuild) return false;
    try {
      return Supabase.instance.client.auth.currentSession != null;
    } catch (_) {
      return false;
    }
  }

  /// The Orvix `opensubtitles-exact` function, for signed-in users only:
  /// guests get no exact-hash lookup from the V2 engine.
  static OpenSubtitlesExactClient exactClient() {
    Uri? endpoint;
    try {
      final backend = OrvixBackendConfig.current;
      endpoint = Uri.parse('${backend.url}/functions/v1/opensubtitles-exact');
    } catch (_) {
      endpoint = null;
    }
    return OpenSubtitlesExactClient(
      endpoint: endpoint ?? Uri(),
      headers: () async {
        // Test builds must not reach the production project.
        if (endpoint == null || OrvixBackendConfig.isTestBuild) return null;
        try {
          final token = await AppManagedAuth.accessToken();
          if (token == null) return null;
          return <String, String>{
            'Authorization': 'Bearer $token',
            'apikey': OrvixBackendConfig.current.publishableKey,
          };
        } catch (_) {
          return null;
        }
      },
    );
  }

  /// Online English transcripts (OpenSubtitles v3 with the SubDL transcript
  /// fallback), through the app's [OnlineSubtitleService].
  static AddonSource onlineSource({
    required MediaItem item,
    EpisodeItem? episode,
  }) {
    final results = <String, OnlineSubtitleResult>{};
    return AddonSource(
      search: (MediaContext context, CancelToken cancel) async {
        final found = await OnlineSubtitleService.search(
          item: item,
          episode: episode,
          releaseHint: context.releaseName,
          includeTranscriptFallbacks: true,
        );
        final candidates = <AddonCandidate>[];
        for (final result in found) {
          if (!isEnglish(result.language)) continue;
          final key = '${result.provider}:${result.id}';
          results[key] = result;
          candidates.add(AddonCandidate(
            id: result.id,
            provider: result.provider,
            label: result.label,
            score: result.score,
          ));
        }
        return candidates;
      },
      download: (AddonCandidate candidate, CancelToken cancel) async {
        final result = results['${candidate.provider}:${candidate.id}'];
        if (result == null || cancel.isCancelled) return null;
        final file = await OnlineSubtitleService.materialize(result);
        return file.readAsBytes();
      },
    );
  }

  static bool isEnglish(String language) {
    final value = language.trim().toLowerCase();
    return value == 'en' ||
        value == 'eng' ||
        value == 'english' ||
        value.startsWith('en-') ||
        value.startsWith('en_');
  }
}
