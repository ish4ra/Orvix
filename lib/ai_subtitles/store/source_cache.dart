import 'dart:convert';
import 'dart:io';

import '../core/normalized_cue.dart';
import '../core/source_identity.dart';
import 'store_files.dart';

/// How a transcript was mapped onto the video. Filled in by alignment
/// (Phase 3); a transcript timed for the file uses [AlignmentParams.identity].
class AlignmentParams {
  const AlignmentParams({
    this.offset = Duration.zero,
    this.scale = 1.0,
    this.medianResidual,
    this.anchorCount = 0,
  });

  static const AlignmentParams identity = AlignmentParams();

  /// Added to every cue time after [scale] is applied.
  final Duration offset;

  /// Frame-rate drift factor; 1.0 means none.
  final double scale;

  /// Median distance between matched anchors after alignment, if measured.
  final Duration? medianResidual;

  /// How many anchors the alignment used.
  final int anchorCount;

  Map<String, Object?> toJson() => <String, Object?>{
        'offsetUs': offset.inMicroseconds,
        'scale': scale,
        'medianResidualUs': medianResidual?.inMicroseconds,
        'anchors': anchorCount,
      };

  static AlignmentParams fromJson(Map<String, dynamic> json) {
    final residual = json['medianResidualUs'];
    final scale = json['scale'];
    return AlignmentParams(
      offset: Duration(microseconds: _int(json['offsetUs'])),
      scale: scale is num ? scale.toDouble() : 1.0,
      medianResidual: residual is int ? Duration(microseconds: residual) : null,
      anchorCount: _int(json['anchors']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AlignmentParams &&
      other.offset == offset &&
      other.scale == scale &&
      other.medianResidual == medianResidual &&
      other.anchorCount == anchorCount;

  @override
  int get hashCode => Object.hash(offset, scale, medianResidual, anchorCount);
}

/// A normalized English transcript as cached on disk.
class SourceCacheEntry {
  SourceCacheEntry({
    required this.transcriptId,
    required List<NormalizedCue> cues,
    this.timingTrust = TimingTrust.unverified,
    this.alignment = AlignmentParams.identity,
    this.sourceKind,
    this.sourceLocator,
    this.language = 'en',
    this.isWhole = true,
  }) : cues = List<NormalizedCue>.unmodifiable(cues);

  /// [SourceIdentity.transcriptId] of the transcript.
  final String transcriptId;
  final List<NormalizedCue> cues;
  final TimingTrust timingTrust;
  final AlignmentParams alignment;

  /// [SourceIdentity.kind] and [SourceIdentity.locator], for diagnostics.
  final String? sourceKind;
  final String? sourceLocator;
  final String language;

  /// Whether it is known to have the lines of the whole title. Not so for
  /// entries of earlier versions: when a title had been resumed, its
  /// embedded lines were saved without the ones before that point.
  final bool isWhole;

  static const int formatVersion = 1;

  Map<String, Object?> toJson() => <String, Object?>{
        'v': formatVersion,
        'transcriptId': transcriptId,
        'language': language,
        'timingTrust': timingTrust.name,
        'alignment': alignment.toJson(),
        'sourceKind': sourceKind,
        'sourceLocator': sourceLocator,
        'whole': isWhole,
        'cues': <Object>[for (final cue in cues) encodeCue(cue)],
      };

  static SourceCacheEntry fromJson(Map<String, dynamic> json) {
    if (json['v'] != formatVersion) {
      throw const FormatException('unsupported source cache version');
    }
    final id = json['transcriptId'];
    final rawCues = json['cues'];
    if (id is! String || rawCues is! List) {
      throw const FormatException('source cache entry is incomplete');
    }
    final trustName = json['timingTrust'];
    final alignment = json['alignment'];
    final kind = json['sourceKind'];
    final locator = json['sourceLocator'];
    final language = json['language'];
    return SourceCacheEntry(
      transcriptId: id,
      cues: <NormalizedCue>[
        for (final raw in rawCues) decodeCue(raw),
      ],
      timingTrust: TimingTrust.values.firstWhere(
        (value) => value.name == trustName,
        orElse: () => TimingTrust.unverified,
      ),
      alignment: alignment is Map<String, dynamic>
          ? AlignmentParams.fromJson(alignment)
          : AlignmentParams.identity,
      sourceKind: kind is String ? kind : null,
      sourceLocator: locator is String ? locator : null,
      language: language is String ? language : 'en',
      isWhole: json['whole'] == true,
    );
  }

  static const List<String> _flagNames = <String>[
    'italicAll',
    'sdhOnly',
    'lyrics',
    'top',
    'sign',
  ];

  /// Compact JSON for one cue: times in microseconds, lines with their
  /// speaker dash, and the names of the set flags.
  static Map<String, Object> encodeCue(NormalizedCue cue) {
    final flags = cue.flags;
    final set = <String>[
      if (flags.italicAll) 'italicAll',
      if (flags.sdhOnly) 'sdhOnly',
      if (flags.lyrics) 'lyrics',
      if (flags.top) 'top',
      if (flags.sign) 'sign',
    ];
    return <String, Object>{
      's': cue.start.inMicroseconds,
      'e': cue.end.inMicroseconds,
      'l': <Object>[
        for (final line in cue.lines)
          line.speakerDash
              ? <String, Object>{'t': line.text, 'd': true}
              : <String, Object>{'t': line.text},
      ],
      if (set.isNotEmpty) 'f': set,
    };
  }

  static NormalizedCue decodeCue(Object? raw) {
    if (raw is! Map) throw const FormatException('cue is not an object');
    final lines = raw['l'];
    if (lines is! List) throw const FormatException('cue has no lines');
    final flagList = raw['f'];
    final flags = flagList is List
        ? flagList.whereType<String>().toSet()
        : const <String>{};
    for (final name in flags) {
      if (!_flagNames.contains(name)) {
        throw FormatException('unknown cue flag $name');
      }
    }
    return NormalizedCue(
      start: Duration(microseconds: _int(raw['s'])),
      end: Duration(microseconds: _int(raw['e'])),
      lines: <CueLine>[
        for (final line in lines)
          if (line is Map && line['t'] is String)
            CueLine(line['t'] as String, speakerDash: line['d'] == true)
          else
            throw const FormatException('cue line is malformed'),
      ],
      flags: CueFlags(
        italicAll: flags.contains('italicAll'),
        sdhOnly: flags.contains('sdhOnly'),
        lyrics: flags.contains('lyrics'),
        top: flags.contains('top'),
        sign: flags.contains('sign'),
      ),
    );
  }
}

int _int(Object? value) {
  if (value is int) return value;
  throw const FormatException('expected an integer');
}

/// Normalized English transcripts cached per title, one file per transcript
/// at `<root>/<titleKey>/sources/<transcriptId>.json`, written atomically.
class SourceCache {
  SourceCache(this.root);

  final Directory root;

  File fileFor(String titleKey, String transcriptId) {
    requireSafePathSegment(titleKey, 'titleKey');
    requireSafePathSegment(transcriptId, 'transcriptId');
    return File('${root.path}/$titleKey/sources/$transcriptId.json');
  }

  /// Saves [entry] for [titleKey], replacing any earlier copy.
  Future<void> save(String titleKey, SourceCacheEntry entry) =>
      writeFileAtomically(
        fileFor(titleKey, entry.transcriptId),
        jsonEncode(entry.toJson()),
      );

  /// The cached transcript, or null when it is missing or unreadable.
  Future<SourceCacheEntry?> load(String titleKey, String transcriptId) async {
    final file = fileFor(titleKey, transcriptId);
    try {
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      final entry = SourceCacheEntry.fromJson(decoded);
      return entry.transcriptId == transcriptId ? entry : null;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    } on ArgumentError {
      // A cue with end before start: treat the file as corrupt.
      return null;
    }
  }

  /// Removes one cached transcript. Missing files are ignored.
  Future<void> delete(String titleKey, String transcriptId) async {
    final file = fileFor(titleKey, transcriptId);
    if (await file.exists()) await file.delete();
  }
}
