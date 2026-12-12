/// What the transcript sources know about the video being played.
///
/// Built once per title or episode by the player and handed to every
/// [TranscriptSource]. It holds no secrets: debrid URLs carry their own
/// tokens, so sources must never log [mediaUrl] or [originalDebridUrl].
class MediaContext {
  MediaContext({
    required this.mediaUrl,
    this.originalDebridUrl,
    this.title = '',
    this.year,
    this.kind,
    this.imdbId,
    this.season,
    this.episode,
    this.releaseName,
    this.streamServerBaseUrl,
    this.infoHash,
    this.fileIndex,
    this.preferredTrackLang = 'en',
    this.initialPlayhead = Duration.zero,
    this.mediaDuration,
    List<String> siblingSubtitleUrls = const <String>[],
  }) : siblingSubtitleUrls = List<String>.unmodifiable(siblingSubtitleUrls);

  /// The URL the player opens. For local P2P this is the stream server's
  /// `/{infoHash}/{fileIdx}` URL; for debrid it may be a localhost proxy.
  final String mediaUrl;

  /// The provider's own URL when [mediaUrl] is a localhost proxy around it.
  final String? originalDebridUrl;

  final String title;
  final int? year;

  /// `movie` or `series`, as the catalogue names it.
  final String? kind;

  /// The IMDb id (`tt…`), when the catalogue knows it.
  final String? imdbId;
  final int? season;
  final int? episode;

  /// The release (file) name, used to rank online transcripts.
  final String? releaseName;

  /// The Orvix stream server, for example `http://127.0.0.1:11470`.
  final String? streamServerBaseUrl;

  /// Torrent info hash (40 hex characters) for local P2P playback.
  final String? infoHash;

  /// The selected file inside the torrent for local P2P playback.
  final int? fileIndex;

  /// The transcript language to look for. English unless the user chose
  /// otherwise.
  final String preferredTrackLang;

  /// Where playback starts (a resume point); extraction starts here.
  final Duration initialPlayhead;

  /// The video's length, when the player already knows it.
  final Duration? mediaDuration;

  /// Subtitle files found next to the video in the same release (for
  /// example TorBox or torrent sibling files). They are timed for this
  /// release, so they count as exact.
  final List<String> siblingSubtitleUrls;

  bool get isEpisode => season != null && episode != null;

  /// Whether the video is a torrent file served by the local stream server.
  bool get isLocalP2p =>
      streamServerBaseUrl != null &&
      infoHash != null &&
      fileIndex != null &&
      RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(infoHash!) &&
      fileIndex! >= 0;

  /// The URL that addresses the remote object itself: the provider URL when
  /// the player goes through a proxy, otherwise [mediaUrl].
  String get remoteObjectUrl {
    final original = originalDebridUrl?.trim();
    return original == null || original.isEmpty ? mediaUrl : original;
  }

  MediaContext copyWith({
    String? mediaUrl,
    String? originalDebridUrl,
    String? title,
    int? year,
    String? kind,
    String? imdbId,
    int? season,
    int? episode,
    String? releaseName,
    String? streamServerBaseUrl,
    String? infoHash,
    int? fileIndex,
    String? preferredTrackLang,
    Duration? initialPlayhead,
    Duration? mediaDuration,
    List<String>? siblingSubtitleUrls,
  }) =>
      MediaContext(
        mediaUrl: mediaUrl ?? this.mediaUrl,
        originalDebridUrl: originalDebridUrl ?? this.originalDebridUrl,
        title: title ?? this.title,
        year: year ?? this.year,
        kind: kind ?? this.kind,
        imdbId: imdbId ?? this.imdbId,
        season: season ?? this.season,
        episode: episode ?? this.episode,
        releaseName: releaseName ?? this.releaseName,
        streamServerBaseUrl: streamServerBaseUrl ?? this.streamServerBaseUrl,
        infoHash: infoHash ?? this.infoHash,
        fileIndex: fileIndex ?? this.fileIndex,
        preferredTrackLang: preferredTrackLang ?? this.preferredTrackLang,
        initialPlayhead: initialPlayhead ?? this.initialPlayhead,
        mediaDuration: mediaDuration ?? this.mediaDuration,
        siblingSubtitleUrls: siblingSubtitleUrls ?? this.siblingSubtitleUrls,
      );

  /// A description without URLs, safe for logs and test failures.
  @override
  String toString() => 'MediaContext(${title.isEmpty ? '?' : title}'
      '${isEpisode ? ' S${season}E$episode' : ''}'
      '${isLocalP2p ? ', p2p' : ''})';
}
