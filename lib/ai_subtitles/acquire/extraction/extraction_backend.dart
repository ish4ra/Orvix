import '../../core/cancel_token.dart';
import '../../core/normalized_cue.dart';
import '../media_context.dart';

/// One subtitle stream inside the video container.
class EmbeddedSubtitleTrack {
  const EmbeddedSubtitleTrack({
    required this.trackIndex,
    this.language = '',
    this.codec = '',
    this.title = '',
    bool? isBitmap,
    this.isForced = false,
    this.isSdh = false,
    this.lines,
  }) : _isBitmap = isBitmap;

  /// The id the backend extracts by: the stream server's `1000 + n` track
  /// id, or FFmpeg's absolute stream index.
  final int trackIndex;

  /// Lower-case language tag as the container gives it (`eng`, `und`, ...).
  final String language;

  /// Lower-case FFmpeg codec name (`subrip`, `ass`, `hdmv_pgs_subtitle`).
  final String codec;
  final String title;
  final bool? _isBitmap;
  final bool isForced;

  /// Subtitles for the deaf and hard of hearing.
  final bool isSdh;

  /// How many lines (or pictures) it has, when the file says so.
  final int? lines;

  /// Picture-based subtitle formats; they cannot be read as text.
  static const Set<String> bitmapCodecs = <String>{
    'hdmv_pgs_subtitle',
    'pgssub',
    'dvd_subtitle',
    'dvdsub',
    'vobsub',
    'dvb_subtitle',
    'dvbsub',
    'dvb_teletext',
    'xsub',
  };

  bool get isBitmap => _isBitmap ?? bitmapCodecs.contains(codec);

  @override
  String toString() => 'EmbeddedSubtitleTrack($trackIndex, $language, $codec'
      '${isBitmap ? ', bitmap' : ''}${isForced ? ', forced' : ''})';
}

/// What a probe found: the subtitle tracks plus container timing.
class ProbedTracks {
  const ProbedTracks({
    required this.tracks,
    this.startTime = Duration.zero,
    this.duration,
    this.readsOnlySubtitles = false,
  });

  final List<EmbeddedSubtitleTrack> tracks;

  /// The container's `start_time`. FFmpeg runs with `-copyts`, so cue times
  /// come out shifted by it and must be moved back.
  final Duration startTime;

  /// The media length, when known.
  final Duration? duration;

  /// The backend downloads the subtitle lines alone, not the video around
  /// them. The whole track costs less than a minute of the video then.
  final bool readsOnlySubtitles;
}

/// Cues read from one extraction window so far.
class ExtractedChunk {
  const ExtractedChunk({
    required this.cues,
    required this.coveredFrom,
    required this.coveredTo,
    this.windowDone = false,
    this.mediaDuration,
  });

  /// Complete cues, already on the player's timeline.
  final List<NormalizedCue> cues;

  /// Media time read so far in this window: every line that starts in it is
  /// known.
  final Duration coveredFrom;
  final Duration coveredTo;

  /// The window was read to its end.
  final bool windowDone;

  /// The media length, when the backend learned it while extracting.
  final Duration? mediaDuration;
}

/// The backend cannot serve this video at all (route missing, platform
/// without FFmpeg). The next backend should be tried.
class ExtractionUnavailable implements Exception {
  const ExtractionUnavailable(this.reason);

  final String reason;

  @override
  String toString() => 'ExtractionUnavailable: $reason';
}

/// Reads embedded text subtitles a window at a time, while the video plays.
abstract class ProgressiveExtractionBackend {
  /// Short id for diagnostics.
  String get id;

  /// Whether this backend can run for [context] on this platform.
  bool isSupported(MediaContext context);

  /// Lists the subtitle tracks, or returns null when this backend cannot
  /// read the video (so the next backend is tried).
  Future<ProbedTracks?> probeTracks(MediaContext context, CancelToken cancel);

  /// Extracts [track] from [from] for at most [window] of media time,
  /// streaming complete cues as they are read. The stream ends when the
  /// window is read (the last chunk has [ExtractedChunk.windowDone]) or
  /// promptly after [cancel]. Throws [ExtractionUnavailable] when the
  /// backend turns out not to support extraction.
  Stream<ExtractedChunk> extractWindow(
    MediaContext context,
    EmbeddedSubtitleTrack track, {
    required Duration from,
    required Duration window,
    required ProbedTracks probe,
    required CancelToken cancel,
  });
}
