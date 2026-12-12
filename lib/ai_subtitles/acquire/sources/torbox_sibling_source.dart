import 'package:http/http.dart' as http;

import '../../core/cancel_token.dart';
import '../../core/normalized_cue.dart';
import '../../core/source_identity.dart';
import '../../parse/cue_normalizer.dart';
import '../http_fetch.dart';
import '../media_context.dart';
import 'transcript_source.dart';

/// Subtitle files shipped next to the video in the same release (TorBox,
/// debrid folders, torrent packs). They were made for this release, so
/// their timing is `exact`.
class TorboxSiblingSource implements TranscriptSource {
  TorboxSiblingSource({
    AcquireClientFactory? clientFactory,
    this.minCues = 8,
    this.maxAttempts = 3,
  }) : _clientFactory = clientFactory ?? http.Client.new;

  final AcquireClientFactory _clientFactory;
  final int minCues;
  final int maxAttempts;

  @override
  String get id => 'sibling';

  @override
  TimingTrust get trust => TimingTrust.exact;

  @override
  SourceTier get tier => SourceTier.exact;

  @override
  bool appliesTo(MediaContext context) =>
      rank(context.siblingSubtitleUrls, context).isNotEmpty;

  /// Text subtitle siblings worth trying, best first. Files named for
  /// another language, forced-only or commentary tracks are left out;
  /// SDH files come after plain ones.
  static List<String> rank(List<String> urls, MediaContext context) {
    final scored = <(String, int)>[];
    for (final url in urls) {
      final uri = Uri.tryParse(url);
      if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
        continue;
      }
      final name =
          (uri.pathSegments.isEmpty ? '' : uri.pathSegments.last).toLowerCase();
      if (!RegExp(r'\.(srt|vtt|ass|ssa)$').hasMatch(name)) continue;
      final tokens = name
          .replaceAll(RegExp(r'\.(srt|vtt|ass|ssa)$'), '')
          .split(RegExp(r'[^a-z0-9]+'))
          .where((token) => token.isNotEmpty)
          .toSet();
      if (tokens.contains('forced') ||
          tokens.contains('commentary') ||
          tokens.contains('signs')) {
        continue;
      }
      final english = tokens.contains('en') ||
          tokens.contains('eng') ||
          tokens.contains('english');
      final otherLanguage = tokens.any(_otherLanguageTokens.contains);
      if (otherLanguage && !english) continue;
      var score = english ? 100 : 10;
      if (tokens.contains('sdh') ||
          tokens.contains('hi') ||
          tokens.contains('cc')) {
        score -= 5;
      }
      final episodeKey = _episodeKey(context);
      if (episodeKey != null) {
        final hasAnyEpisode = RegExp(r's\d{1,2}e\d{1,3}').hasMatch(name);
        if (name.contains(episodeKey)) {
          score += 50;
        } else if (hasAnyEpisode) {
          continue;
        }
      }
      scored.add((url, score));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return <String>[for (final entry in scored) entry.$1];
  }

  static String? _episodeKey(MediaContext context) {
    if (!context.isEpisode) return null;
    final s = context.season!.toString().padLeft(2, '0');
    final e = context.episode!.toString().padLeft(2, '0');
    return 's${s}e$e';
  }

  static const Set<String> _otherLanguageTokens = <String>{
    'fr',
    'fre',
    'fra',
    'french',
    'es',
    'spa',
    'spanish',
    'de',
    'ger',
    'deu',
    'german',
    'it',
    'ita',
    'italian',
    'pt',
    'por',
    'portuguese',
    'ru',
    'rus',
    'russian',
    'ar',
    'ara',
    'arabic',
    'zh',
    'chi',
    'zho',
    'chinese',
    'ja',
    'jpn',
    'japanese',
    'ko',
    'kor',
    'korean',
    'nl',
    'dut',
    'dutch',
    'pl',
    'pol',
    'polish',
    'tr',
    'tur',
    'turkish',
    'hin',
    'hindi',
    'si',
    'sin',
    'sinhala',
    'ta',
    'tam',
    'tamil',
    'sv',
    'swe',
    'swedish',
  };

  @override
  Stream<TranscriptUpdate> open(
    MediaContext context,
    CancelToken cancel,
  ) async* {
    final candidates = rank(context.siblingSubtitleUrls, context);
    var tried = 0;
    for (final url in candidates) {
      if (cancel.isCancelled) return;
      if (tried++ >= maxAttempts) break;
      final body = await fetchBody(
        _clientFactory,
        http.Request('GET', Uri.parse(url)),
        cancel,
        timeout: const Duration(seconds: 20),
        maxBytes: 4 * 1024 * 1024,
      );
      if (cancel.isCancelled) return;
      if (body == null || !body.ok) continue;
      final List<NormalizedCue> cues;
      try {
        cues = CueNormalizer.fromBytes(body.bytes);
      } catch (_) {
        continue;
      }
      if (cues.length < minCues) continue;
      yield FullTranscript(
        id,
        cues: cues,
        identity: SourceIdentity(
          kind: 'sibling',
          // The file name only: sibling URLs may carry debrid tokens.
          locator: Uri.parse(url).pathSegments.last,
          language: 'en',
          timingTrust: TimingTrust.exact,
          label: 'release subtitle',
        ),
      );
      return;
    }
    yield SourceFailed(id,
        reason: 'no usable sibling subtitle', notFound: true);
  }
}
