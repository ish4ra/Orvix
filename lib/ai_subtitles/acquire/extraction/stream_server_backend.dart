import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/cancel_token.dart';
import '../../core/normalized_cue.dart';
import '../http_fetch.dart';
import '../media_context.dart';
import 'extraction_backend.dart';
import 'srt_stream_parser.dart';

/// Extracts embedded subtitles through the Orvix stream server's additive
/// progressive route (D8):
///
/// - local P2P: `/{infoHash}/{fileIdx}/embedded/{trackId}/progressive.srt`
/// - debrid/remote: `/orvix/remote/embedded/{trackId}/progressive.srt`
///   with `videoUrl`
///
/// both with `from` and `durationMs` (milliseconds). The server runs FFmpeg
/// with `-ss`, `-t` and `-copyts` and streams SRT as it is written; it
/// reports the container start in `X-Orvix-Start-Time-Ms`. A server
/// without the route (404/405) makes this backend unavailable for the
/// session, and the next backend is used.
class StreamServerBackend implements ProgressiveExtractionBackend {
  StreamServerBackend({AcquireClientFactory? clientFactory})
      : _clientFactory = clientFactory ?? http.Client.new;

  final AcquireClientFactory _clientFactory;
  bool _routeMissing = false;

  @override
  String get id => 'stream-server';

  @override
  bool isSupported(MediaContext context) {
    if (_routeMissing) return false;
    final base = _base(context);
    if (base == null) return false;
    return context.isLocalP2p || _isHttp(context.remoteObjectUrl);
  }

  static Uri? _base(MediaContext context) {
    final raw = context.streamServerBaseUrl?.trim();
    if (raw == null || raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return null;
    }
    return uri;
  }

  static bool _isHttp(String url) {
    final uri = Uri.tryParse(url);
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
  }

  @override
  Future<ProbedTracks?> probeTracks(
    MediaContext context,
    CancelToken cancel,
  ) async {
    final base = _base(context);
    if (base == null) return null;
    final Uri uri;
    if (context.isLocalP2p) {
      uri = base.replace(
        path: '/subtitlesTracks',
        queryParameters: <String, String>{'subsUrl': context.mediaUrl},
      );
    } else {
      uri = base.replace(
        path: '/orvix/remote/subtitlesTracks',
        queryParameters: <String, String>{
          'videoUrl': context.remoteObjectUrl,
        },
      );
    }
    final body = await fetchBody(
      _clientFactory,
      http.Request('GET', uri),
      cancel,
      timeout: const Duration(seconds: 25),
      maxBytes: 512 * 1024,
    );
    if (body == null || !body.ok) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(body.bytes, allowMalformed: true));
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    if (context.isLocalP2p && decoded['orvixExactFile'] != true) return null;
    final raw = decoded['result'];
    if (raw is! List) return null;
    final tracks = <EmbeddedSubtitleTrack>[];
    for (final entry in raw) {
      if (entry is! Map || entry['embedded'] != true) continue;
      final id = entry['id'] is num
          ? (entry['id'] as num).toInt()
          : int.tryParse(entry['id']?.toString() ?? '');
      if (id == null || id < 1000) continue;
      final label = entry['label']?.toString().trim() ?? '';
      final lang = entry['lang']?.toString().trim().toLowerCase();
      tracks.add(EmbeddedSubtitleTrack(
        trackIndex: id,
        language: (lang == null || lang.isEmpty || lang == 'unknown')
            ? _languageFromLabel(label)
            : lang,
        codec: entry['codec']?.toString().trim().toLowerCase() ?? '',
        title: label,
        // Both listings name forced and SDH tracks in the label.
        isForced: label.toLowerCase().contains('forced'),
        isSdh: RegExp(r'\bsdh\b|hearing', caseSensitive: false).hasMatch(label),
      ));
    }
    return ProbedTracks(tracks: tracks);
  }

  /// The exact-file listing labels tracks `Title (eng)`.
  static String _languageFromLabel(String label) {
    final match =
        RegExp(r'\(([A-Za-z]{2,3}(?:-[A-Za-z]{2})?)\)\s*$').firstMatch(label);
    return match?.group(1)?.toLowerCase() ?? '';
  }

  /// The progressive route for [track] from [from].
  Uri progressiveUri(
    MediaContext context,
    EmbeddedSubtitleTrack track, {
    required Duration from,
    required Duration window,
  }) {
    final base = _base(context)!;
    final query = <String, String>{
      'from': '${from.inMilliseconds < 0 ? 0 : from.inMilliseconds}',
      'durationMs': '${window.inMilliseconds}',
    };
    if (context.isLocalP2p) {
      return base.replace(
        path: '/${context.infoHash!.toLowerCase()}/${context.fileIndex}'
            '/embedded/${track.trackIndex}/progressive.srt',
        queryParameters: query,
      );
    }
    return base.replace(
      path: '/orvix/remote/embedded/${track.trackIndex}/progressive.srt',
      queryParameters: <String, String>{
        'videoUrl': context.remoteObjectUrl,
        ...query,
      },
    );
  }

  @override
  Stream<ExtractedChunk> extractWindow(
    MediaContext context,
    EmbeddedSubtitleTrack track, {
    required Duration from,
    required Duration window,
    required ProbedTracks probe,
    required CancelToken cancel,
  }) async* {
    if (cancel.isCancelled) return;
    final uri = progressiveUri(context, track, from: from, window: window);
    final client = _clientFactory();
    final unlink = cancel.onCancel((_) => client.close());
    try {
      final http.StreamedResponse response;
      try {
        response = await client
            .send(http.Request('GET', uri))
            .timeout(const Duration(seconds: 45));
      } catch (_) {
        return;
      }
      if (response.statusCode == 404 || response.statusCode == 405) {
        _routeMissing = true;
        unawaited(response.stream.drain<void>().catchError((Object _) {}));
        throw const ExtractionUnavailable('progressive route missing');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        unawaited(response.stream.drain<void>().catchError((Object _) {}));
        return;
      }
      final start =
          _millis(response.headers['x-orvix-start-time-ms']) ?? probe.startTime;
      final duration =
          _millis(response.headers['x-orvix-duration-ms']) ?? probe.duration;
      final parser = SrtStreamParser(rebase: start);
      var coveredTo = from;
      try {
        await for (final bytes in response.stream) {
          if (cancel.isCancelled) return;
          final cues = parser.addBytes(bytes);
          if (cues.isEmpty) continue;
          coveredTo = _lastStart(cues, coveredTo);
          yield ExtractedChunk(
            cues: cues,
            coveredFrom: from,
            coveredTo: coveredTo,
            mediaDuration: duration,
          );
        }
      } catch (_) {
        // Connection closed (cancelled, or the server stopped): keep what
        // was read; the window is not complete.
        if (cancel.isCancelled) return;
        final rest = parser.close();
        if (rest.isNotEmpty) {
          yield ExtractedChunk(
            cues: rest,
            coveredFrom: from,
            coveredTo: _lastStart(rest, coveredTo),
            mediaDuration: duration,
          );
        }
        return;
      }
      if (cancel.isCancelled) return;
      final rest = parser.close();
      yield ExtractedChunk(
        cues: rest,
        coveredFrom: from,
        coveredTo: from + window,
        windowDone: true,
        mediaDuration: duration,
      );
    } finally {
      unlink();
      client.close();
    }
  }

  static Duration? _millis(String? raw) {
    final value = int.tryParse(raw?.trim() ?? '');
    return value == null || value < 0 ? null : Duration(milliseconds: value);
  }

  /// Lines come in the order they start, so all before the last is known.
  static Duration _lastStart(List<NormalizedCue> cues, Duration atLeast) =>
      cues.last.start > atLeast ? cues.last.start : atLeast;
}
