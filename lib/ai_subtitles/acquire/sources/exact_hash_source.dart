import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/cancel_token.dart';
import '../../core/source_identity.dart';
import '../../parse/cue_normalizer.dart';
import '../http_fetch.dart';
import '../media_context.dart';
import 'transcript_source.dart';

/// The OpenSubtitles movie hash of one video file and its exact size.
class MovieHash {
  const MovieHash(this.hash, this.byteSize);

  /// 16 lower-case hex digits.
  final String hash;
  final int byteSize;

  @override
  bool operator ==(Object other) =>
      other is MovieHash && other.hash == hash && other.byteSize == byteSize;

  @override
  int get hashCode => Object.hash(hash, byteSize);

  @override
  String toString() => 'MovieHash($hash, $byteSize)';
}

/// Computes the OpenSubtitles movie hash: the file size plus the 64-bit
/// little-endian words of the first and last 64 KiB, modulo 2^64.
String openSubtitlesHash(int size, List<int> head, List<int> tail) {
  const block = 65536;
  if (head.length < block || tail.length < block) {
    throw ArgumentError('head and tail must hold 64 KiB each');
  }
  // Dart VM integers are 64-bit two's complement, so addition wraps
  // modulo 2^64 by itself; only the hex rendering needs to be unsigned.
  var hash = size;
  for (var offset = 0; offset < block; offset += 8) {
    hash += _littleEndian64(head, offset);
    hash += _littleEndian64(tail, offset);
  }
  return BigInt.from(hash).toUnsigned(64).toRadixString(16).padLeft(16, '0');
}

int _littleEndian64(List<int> bytes, int offset) {
  var value = 0;
  for (var i = 0; i < 8; i++) {
    value |= (bytes[offset + i] & 0xff) << (8 * i);
  }
  return value;
}

/// Finds the [MovieHash] of the played file: from the stream server's
/// `/opensubHash` route for local P2P (it reads the exact torrent file), or
/// from two 64 KiB range requests on the remote object otherwise.
class MovieHashProbe {
  MovieHashProbe({AcquireClientFactory? clientFactory})
      : _clientFactory = clientFactory ?? http.Client.new;

  final AcquireClientFactory _clientFactory;

  static final RegExp _hex16 = RegExp(r'^[0-9a-f]{16}$');

  Future<MovieHash?> probe(MediaContext context, CancelToken cancel) async {
    if (context.isLocalP2p) return _probeLocal(context, cancel);
    return _probeRanges(context.remoteObjectUrl, cancel);
  }

  Future<MovieHash?> _probeLocal(
    MediaContext context,
    CancelToken cancel,
  ) async {
    final base = Uri.tryParse(context.streamServerBaseUrl!);
    if (base == null) return null;
    final uri = base.replace(
      path: '/opensubHash',
      queryParameters: <String, String>{'videoUrl': context.mediaUrl},
    );
    final body = await fetchBody(
      _clientFactory,
      http.Request('GET', uri),
      cancel,
      timeout: const Duration(seconds: 45),
      maxBytes: 64 * 1024,
    );
    if (body == null || !body.ok) return null;
    try {
      final decoded = jsonDecode(utf8.decode(body.bytes, allowMalformed: true));
      final result = decoded is Map ? decoded['result'] : null;
      if (result is! Map) return null;
      final hash = result['hash']?.toString().trim().toLowerCase() ?? '';
      final rawSize = result['size'];
      final size = rawSize is num
          ? rawSize.toInt()
          : int.tryParse(rawSize?.toString() ?? '');
      if (!_hex16.hasMatch(hash) || size == null || size <= 0) return null;
      return MovieHash(hash, size);
    } catch (_) {
      return null;
    }
  }

  Future<MovieHash?> _probeRanges(String url, CancelToken cancel) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return null;
    }
    const block = 65536;
    final head = await _range(uri, 0, block - 1, cancel);
    if (head == null || head.statusCode != 206 || head.bytes.length < block) {
      return null;
    }
    final size = _totalSize(head.headers);
    if (size == null || size < block * 2) return null;
    final tail = await _range(uri, size - block, size - 1, cancel);
    if (tail == null || tail.statusCode != 206 || tail.bytes.length < block) {
      return null;
    }
    return MovieHash(
      openSubtitlesHash(
        size,
        head.bytes.sublist(0, block),
        tail.bytes.sublist(0, block),
      ),
      size,
    );
  }

  Future<FetchedBody?> _range(
    Uri uri,
    int start,
    int end,
    CancelToken cancel,
  ) {
    final request = http.Request('GET', uri)
      ..headers['Range'] = 'bytes=$start-$end'
      ..headers['Accept-Encoding'] = 'identity';
    return fetchBody(
      _clientFactory,
      request,
      cancel,
      timeout: const Duration(seconds: 15),
      maxBytes: (end - start + 1) + 1024,
    );
  }

  static int? _totalSize(Map<String, String> headers) {
    final range = headers['content-range'];
    if (range == null) return null;
    final slash = range.lastIndexOf('/');
    if (slash < 0) return null;
    return int.tryParse(range.substring(slash + 1).trim());
  }
}

/// Asks a server for the English subtitle matched to an exact movie hash
/// and size. Returns the subtitle text only when the server confirms
/// `moviehash_match == true`; null otherwise.
typedef ExactSubtitleFetcher = Future<String?> Function(
  MovieHash hash,
  String language,
  CancelToken cancel,
);

/// The Orvix `opensubtitles-exact` function (OpenSubtitles REST), with
/// injectable HTTP and headers so tests run without a network.
class OpenSubtitlesExactClient {
  OpenSubtitlesExactClient({
    required this.endpoint,
    required this.headers,
    AcquireClientFactory? clientFactory,
  }) : _clientFactory = clientFactory ?? http.Client.new;

  final Uri endpoint;

  /// Request headers (authorization). Returning null skips the request, for
  /// example when nobody is signed in.
  final Future<Map<String, String>?> Function() headers;

  final AcquireClientFactory _clientFactory;

  Future<String?> fetch(
    MovieHash hash,
    String language,
    CancelToken cancel,
  ) async {
    final auth = await headers();
    if (auth == null || cancel.isCancelled) return null;
    final request = http.Request('POST', endpoint)
      ..headers.addAll(auth)
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(<String, Object>{
        'moviehash': hash.hash,
        'moviebytesize': hash.byteSize,
        'language': language,
      });
    final body = await fetchBody(
      _clientFactory,
      request,
      cancel,
      timeout: const Duration(seconds: 35),
    );
    if (body == null || !body.ok) return null;
    try {
      final decoded = jsonDecode(utf8.decode(body.bytes, allowMalformed: true));
      if (decoded is! Map || decoded['moviehash_match'] != true) return null;
      final subtitle = decoded['subtitle']?.toString().trim() ?? '';
      return subtitle.isEmpty ? null : subtitle;
    } catch (_) {
      return null;
    }
  }
}

/// A subtitle matched to the exact file by its OpenSubtitles movie hash:
/// timed for this file, so `exact`.
class ExactHashSource implements TranscriptSource {
  ExactHashSource({
    required this.fetcher,
    MovieHashProbe? probe,
    this.minCues = 8,
  }) : _probe = probe ?? MovieHashProbe();

  final ExactSubtitleFetcher fetcher;
  final MovieHashProbe _probe;
  final int minCues;

  @override
  String get id => 'opensubtitles-exact';

  @override
  TimingTrust get trust => TimingTrust.exact;

  @override
  SourceTier get tier => SourceTier.exact;

  @override
  bool appliesTo(MediaContext context) {
    if (context.isLocalP2p) return true;
    final uri = Uri.tryParse(context.remoteObjectUrl);
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
  }

  @override
  Stream<TranscriptUpdate> open(
    MediaContext context,
    CancelToken cancel,
  ) async* {
    final hash = await _probe.probe(context, cancel);
    if (cancel.isCancelled) return;
    if (hash == null) {
      yield SourceFailed(id, reason: 'movie hash unavailable', notFound: true);
      return;
    }
    final String? text;
    try {
      text = await fetcher(hash, _language(context.preferredTrackLang), cancel);
    } catch (_) {
      if (!cancel.isCancelled) {
        yield SourceFailed(id, reason: 'exact lookup failed');
      }
      return;
    }
    if (cancel.isCancelled) return;
    if (text == null) {
      yield SourceFailed(id,
          reason: 'no hash-matched subtitle', notFound: true);
      return;
    }
    final cues = CueNormalizer.fromText(text);
    if (cues.length < minCues) {
      yield SourceFailed(id, reason: 'hash-matched subtitle unreadable');
      return;
    }
    yield FullTranscript(
      id,
      cues: cues,
      identity: SourceIdentity(
        kind: 'opensubtitles-exact',
        locator: hash.hash,
        language: 'en',
        timingTrust: TimingTrust.exact,
        contentHash: '${hash.hash}:${hash.byteSize}',
        label: 'OpenSubtitles (hash match)',
      ),
    );
  }

  static String _language(String code) {
    final lower = code.trim().toLowerCase();
    return lower == 'eng' || lower == 'english' ? 'en' : lower;
  }
}
