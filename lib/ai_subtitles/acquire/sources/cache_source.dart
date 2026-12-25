import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../core/cancel_token.dart';
import '../../core/source_identity.dart';
import '../../store/source_cache.dart';
import '../../store/store_files.dart';
import '../media_context.dart';
import 'transcript_source.dart';

/// Tier 0: a transcript this title already resolved, read from the
/// [SourceCache] before anything touches the network.
///
/// Cached entries are per title, not per file, so `exact` and `aligned`
/// timing is only kept when the entry was saved for the same file (see
/// [fileTag]); an entry from another release of the title comes back as
/// `unverified`, to be aligned again.
class CacheSource implements TranscriptSource {
  CacheSource({
    required this.root,
    required this.titleKey,
    this.minCues = 8,
  });

  final Directory root;
  final String titleKey;
  final int minCues;

  @override
  String get id => 'cache';

  @override
  TimingTrust get trust => TimingTrust.unverified;

  @override
  SourceTier get tier => SourceTier.cache;

  @override
  bool appliesTo(MediaContext context) => true;

  /// What identifies the played file inside a title, as stored in
  /// [SourceCacheEntry.sourceLocator]: a short digest of the torrent file
  /// or release name, never a URL. Null when nothing identifies the file.
  static String? fileTag(MediaContext context) {
    final String raw;
    if (context.isLocalP2p) {
      raw = 'p2p:${context.infoHash!.toLowerCase()}:${context.fileIndex}';
    } else {
      final release = context.releaseName?.trim().toLowerCase();
      if (release == null || release.isEmpty) return null;
      raw = 'release:$release';
    }
    final digest = sha1.convert(utf8.encode(raw)).toString().substring(0, 16);
    return 'f:$digest';
  }

  @override
  Stream<TranscriptUpdate> open(
    MediaContext context,
    CancelToken cancel,
  ) async* {
    final SourceCacheEntry? best;
    try {
      best = await _best(context);
    } catch (_) {
      yield SourceFailed(id, reason: 'cache unreadable', notFound: true);
      return;
    }
    if (cancel.isCancelled) return;
    if (best == null) {
      yield SourceFailed(id, reason: 'no cached transcript', notFound: true);
      return;
    }
    final sameFile =
        best.sourceLocator != null && best.sourceLocator == fileTag(context);
    final trust = sameFile ? best.timingTrust : TimingTrust.unverified;
    yield FullTranscript(
      id,
      cues: best.cues,
      identity: SourceIdentity(
        kind: best.sourceKind ?? 'cache',
        locator: best.transcriptId,
        language: best.language,
        timingTrust: trust,
        label: 'cached',
      ),
      alignment: sameFile ? best.alignment : null,
      wasUsedForThisFile: sameFile,
    );
  }

  Future<SourceCacheEntry?> _best(MediaContext context) async {
    requireSafePathSegment(titleKey, 'titleKey');
    final dir = Directory('${root.path}/$titleKey/sources');
    if (!await dir.exists()) return null;
    final cache = SourceCache(root);
    final tag = fileTag(context);
    SourceCacheEntry? best;
    var bestRank = -1;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      final name = entity.uri.pathSegments.last;
      final id = name.substring(0, name.length - '.json'.length);
      final SourceCacheEntry? entry;
      try {
        entry = await cache.load(titleKey, id);
      } on ArgumentError {
        continue;
      }
      if (entry == null || entry.cues.length < minCues) continue;
      if (entry.sourceKind == 'embedded' && !entry.isWhole) continue;
      if (_language(entry.language) != _language(context.preferredTrackLang)) {
        continue;
      }
      final sameFile = tag != null && entry.sourceLocator == tag;
      final rank = _rank(sameFile ? entry.timingTrust : TimingTrust.unverified,
          sameFile, entry.cues.length);
      if (rank > bestRank) {
        best = entry;
        bestRank = rank;
      }
    }
    return best;
  }

  static String _language(String code) {
    final lower = code.trim().toLowerCase();
    return lower == 'eng' || lower == 'english' || lower.startsWith('en-')
        ? 'en'
        : lower;
  }

  static int _rank(TimingTrust trust, bool sameFile, int cues) {
    final trustRank = switch (trust) {
      TimingTrust.exact => 3,
      TimingTrust.aligned => 2,
      TimingTrust.unverified => 1,
    };
    // Trust first, then same file, then more cues (capped so a huge
    // transcript cannot outrank better trust).
    return trustRank * 1000000 +
        (sameFile ? 100000 : 0) +
        (cues.clamp(0, 99999));
  }
}
