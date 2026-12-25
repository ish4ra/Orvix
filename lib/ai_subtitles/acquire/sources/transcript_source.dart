import '../../core/cancel_token.dart';
import '../../core/normalized_cue.dart';
import '../../core/source_identity.dart';
import '../../store/source_cache.dart';
import '../media_context.dart';

/// When the [SourceResolver] starts a source.
enum SourceTier {
  /// Read first and alone: the local cache.
  cache,

  /// Started together right after the cache: sources timed for this exact
  /// file (movie hash, sibling files, embedded extraction).
  exact,

  /// Started after a short grace period, or at once when no exact source
  /// applies: online transcripts that need alignment.
  fallback,
}

/// Something that can produce an English transcript for a [MediaContext].
abstract class TranscriptSource {
  /// Short, stable id for diagnostics and tests (no URLs).
  String get id;

  /// The trust a transcript from this source has before any alignment.
  TimingTrust get trust;

  SourceTier get tier;

  /// Whether this source can do anything for [context]. A source that does
  /// not apply is never opened.
  bool appliesTo(MediaContext context);

  /// Starts looking. The stream ends when the source has nothing more to
  /// say, and must end promptly (without an error) once [cancel] fires.
  /// Failures are reported as [SourceFailed], not as stream errors.
  Stream<TranscriptUpdate> open(MediaContext context, CancelToken cancel);
}

/// What a [TranscriptSource] reports.
sealed class TranscriptUpdate {
  const TranscriptUpdate(this.sourceId);

  final String sourceId;
}

/// A complete transcript.
final class FullTranscript extends TranscriptUpdate {
  FullTranscript(
    super.sourceId, {
    required List<NormalizedCue> cues,
    required this.identity,
    this.alignment,
    this.wasUsedForThisFile = false,
  }) : cues = List<NormalizedCue>.unmodifiable(cues);

  final List<NormalizedCue> cues;
  final SourceIdentity identity;

  /// Alignment already applied to [cues] (for example from the cache).
  final AlignmentParams? alignment;

  /// The transcript an earlier session settled on for this very file.
  final bool wasUsedForThisFile;

  @override
  String toString() => 'FullTranscript($sourceId, ${cues.length} cues, '
      '${identity.timingTrust.name})';
}

/// More cues from a progressive (embedded) extraction, exactly timed.
///
/// [coveredFrom]..[coveredTo] is the media time the extractor has read:
/// every line that starts in it is known. Chunks may arrive for several
/// windows after a seek; they never overlap within one window.
final class CueChunk extends TranscriptUpdate {
  CueChunk(
    super.sourceId, {
    required List<NormalizedCue> cues,
    required this.identity,
    required this.coveredFrom,
    required this.coveredTo,
    this.isFinal = false,
    this.wholeTrackIsComing = false,
    this.mediaDuration,
  }) : cues = List<NormalizedCue>.unmodifiable(cues);

  final List<NormalizedCue> cues;
  final SourceIdentity identity;
  final Duration coveredFrom;
  final Duration coveredTo;

  /// The whole track has been read, not just its end.
  final bool isFinal;

  /// The rest of the track follows soon, however long the title is.
  final bool wholeTrackIsComing;

  /// How long the title is, when the extractor knows it.
  final Duration? mediaDuration;

  @override
  String toString() => 'CueChunk($sourceId, ${cues.length} cues, '
      '${coveredFrom.inMilliseconds}-${coveredTo.inMilliseconds} ms'
      '${isFinal ? ', final' : ''})';
}

/// The video's only suitable subtitle track is a picture format (PGS,
/// VobSub, DVB). It cannot be read as text, so an online transcript is
/// needed. Audio speech-to-text is not used.
final class BitmapTrackDetected extends TranscriptUpdate {
  const BitmapTrackDetected(
    super.sourceId, {
    required this.codec,
    this.trackIndex,
    this.language,
  });

  final String codec;
  final int? trackIndex;
  final String? language;

  @override
  String toString() => 'BitmapTrackDetected($sourceId, $codec)';
}

/// The source gave up, or cannot go on for now. [reason] is fixed text
/// without URLs or keys.
final class SourceFailed extends TranscriptUpdate {
  const SourceFailed(
    super.sourceId, {
    required this.reason,
    this.notFound = false,
  });

  final String reason;

  /// Nothing was found (as opposed to an error while looking).
  final bool notFound;

  @override
  String toString() => 'SourceFailed($sourceId, $reason)';
}
