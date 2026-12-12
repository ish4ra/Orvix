import '../../core/cancel_token.dart';
import '../../core/normalized_cue.dart';
import '../../core/source_identity.dart';
import '../../parse/cue_normalizer.dart';
import '../media_context.dart';
import 'transcript_source.dart';

/// One online subtitle the addons offer.
class AddonCandidate {
  const AddonCandidate({
    required this.id,
    required this.provider,
    required this.label,
    required this.score,
  });

  /// Provider-specific id (not a URL).
  final String id;

  /// `OpenSubtitles v3`, `SubDL`, ...
  final String provider;
  final String label;

  /// Higher is better (release-name matches, downloads, ...).
  final int score;
}

/// Lists candidates for [MediaContext]. Must return an empty list, not
/// throw, when nothing is found.
typedef AddonSearch = Future<List<AddonCandidate>> Function(
  MediaContext context,
  CancelToken cancel,
);

/// Downloads one candidate's subtitle file bytes; null on failure.
typedef AddonDownload = Future<List<int>?> Function(
  AddonCandidate candidate,
  CancelToken cancel,
);

/// Online English transcripts (OpenSubtitles v3 with the SubDL transcript
/// fallback). They were made for some release of the title, not
/// necessarily this file, so they are `unverified` until the resolver
/// aligns them against embedded anchors.
///
/// Up to [maxTranscripts] of the best candidates are delivered, best first,
/// so the resolver can keep the one that aligns.
class AddonSource implements TranscriptSource {
  AddonSource({
    required this.search,
    required this.download,
    this.maxTranscripts = 3,
    this.maxDownloads = 6,
    this.minCues = 20,
  });

  final AddonSearch search;
  final AddonDownload download;
  final int maxTranscripts;
  final int maxDownloads;
  final int minCues;

  @override
  String get id => 'addon';

  @override
  TimingTrust get trust => TimingTrust.unverified;

  @override
  SourceTier get tier => SourceTier.fallback;

  @override
  bool appliesTo(MediaContext context) =>
      RegExp(r'^tt\d+$').hasMatch(context.imdbId?.trim() ?? '');

  @override
  Stream<TranscriptUpdate> open(
    MediaContext context,
    CancelToken cancel,
  ) async* {
    final List<AddonCandidate> candidates;
    try {
      candidates = List<AddonCandidate>.of(await search(context, cancel))
        ..sort((a, b) => b.score.compareTo(a.score));
    } catch (_) {
      if (!cancel.isCancelled) {
        yield SourceFailed(id, reason: 'online search failed');
      }
      return;
    }
    if (cancel.isCancelled) return;
    var delivered = 0;
    var downloads = 0;
    final seenTexts = <String>{};
    for (final candidate in candidates) {
      if (cancel.isCancelled) return;
      if (delivered >= maxTranscripts || downloads >= maxDownloads) break;
      downloads++;
      List<int>? bytes;
      try {
        bytes = await download(candidate, cancel);
      } catch (_) {
        bytes = null;
      }
      if (cancel.isCancelled) return;
      if (bytes == null) continue;
      final List<NormalizedCue> cues;
      try {
        cues = CueNormalizer.fromBytes(bytes);
      } catch (_) {
        continue;
      }
      if (cues.length < minCues) continue;
      // The same file is often listed by several providers.
      final fingerprint = cues.take(40).map((cue) => cue.textKey).join();
      if (!seenTexts.add(fingerprint)) continue;
      delivered++;
      yield FullTranscript(
        id,
        cues: cues,
        identity: SourceIdentity(
          kind: 'addon',
          locator: '${candidate.provider}:${candidate.id}',
          language: 'en',
          timingTrust: TimingTrust.unverified,
          label: candidate.label,
        ),
      );
    }
    if (delivered == 0) {
      yield SourceFailed(id, reason: 'no online transcript', notFound: true);
    }
  }
}
