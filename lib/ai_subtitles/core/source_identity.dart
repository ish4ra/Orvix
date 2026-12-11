import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'normalized_cue.dart';

/// How far a transcript's timing can be trusted against the video.
enum TimingTrust {
  /// Timed for this exact file: an embedded track, or a subtitle matched by
  /// the video file's hash.
  exact,

  /// An external transcript shifted onto the video by anchor alignment.
  aligned,

  /// An online transcript that could not be verified; the user may need to
  /// sync it by hand.
  unverified,
}

/// Where an English transcript came from.
class SourceIdentity {
  const SourceIdentity({
    required this.kind,
    required this.locator,
    this.language = 'en',
    this.timingTrust = TimingTrust.unverified,
    this.contentHash,
    this.label,
  });

  /// Source type, for example `embedded`, `file`, `opensubtitles`, `online`.
  final String kind;

  /// Identifies the transcript within [kind]: a track id, file id or URL.
  final String locator;

  /// Language code of the transcript.
  final String language;

  final TimingTrust timingTrust;

  /// Optional hash tying the source to one video file (for example the
  /// OpenSubtitles movie hash).
  final String? contentHash;

  /// Human-readable name for diagnostics. Not part of the identity.
  final String? label;

  /// A deterministic SHA-256 (hex) id for the transcript [cues] from this
  /// source.
  ///
  /// It covers [kind], [locator], [language], [contentHash] and the ordered
  /// [NormalizedCue.textKey]s. It does not cover timing, [timingTrust] or
  /// [label], so re-aligning or shifting a transcript keeps its id (and any
  /// translations cached under it), while any change to the words or the
  /// source gives a new id.
  String transcriptId(Iterable<NormalizedCue> cues) {
    final canonical = jsonEncode(<Object>[
      'orvix-transcript-v1',
      kind,
      locator,
      language,
      contentHash ?? '',
      <String>[for (final cue in cues) cue.textKey],
    ]);
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  SourceIdentity copyWith({
    String? kind,
    String? locator,
    String? language,
    TimingTrust? timingTrust,
    String? contentHash,
    String? label,
  }) =>
      SourceIdentity(
        kind: kind ?? this.kind,
        locator: locator ?? this.locator,
        language: language ?? this.language,
        timingTrust: timingTrust ?? this.timingTrust,
        contentHash: contentHash ?? this.contentHash,
        label: label ?? this.label,
      );

  @override
  bool operator ==(Object other) =>
      other is SourceIdentity &&
      other.kind == kind &&
      other.locator == locator &&
      other.language == language &&
      other.timingTrust == timingTrust &&
      other.contentHash == contentHash &&
      other.label == label;

  @override
  int get hashCode =>
      Object.hash(kind, locator, language, timingTrust, contentHash, label);

  @override
  String toString() =>
      'SourceIdentity($kind:$locator, $language, ${timingTrust.name})';
}
