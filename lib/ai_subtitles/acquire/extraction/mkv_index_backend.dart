import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/cancel_token.dart';
import '../../core/normalized_cue.dart';
import '../../parse/ass_parser.dart';
import '../../parse/cue_normalizer.dart';
import '../../parse/raw_cue.dart';
import '../http_fetch.dart';
import '../media_context.dart';
import 'extraction_backend.dart';
import 'matroska.dart';

/// Reads the text subtitles of an MKV file without its video.
///
/// The lines are strewn over the whole file, between the pictures and the
/// sound. FFmpeg therefore has to download the video a second time to get
/// them, and a television on Wi-Fi often cannot do that as fast as the film
/// plays. But the index of nearly every MKV also says where each line is.
/// With it the lines are read alone, a kilobyte or two each: all of them
/// take a few minutes, and less data than a minute of the video.
///
/// A file without such an index is left to the next backend, and so are
/// other formats, servers that cannot send a part of a file, and torrents,
/// where every line would make the engine fetch a whole piece.
class MkvIndexBackend implements ProgressiveExtractionBackend {
  MkvIndexBackend({
    AcquireClientFactory? clientFactory,
    this.pace = const Duration(milliseconds: 200),
    CancellableDelay? delay,
    Duration Function()? monotonicNow,
  })  : _clientFactory = clientFactory ?? http.Client.new,
        _delay = delay ?? cancellableDelay,
        _now = monotonicNow ?? _stopwatch();

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final AcquireClientFactory _clientFactory;

  /// The least time between two requests. The host that sends the film sees
  /// about as many of them as from a viewer who drags the seek bar.
  final Duration pace;
  final CancellableDelay _delay;
  final Duration Function() _now;

  /// What is read at the start of the file; the description of its tracks
  /// is nearly always in it.
  static const int _headBytes = 64 * 1024;

  /// More than the largest index or description of tracks.
  static const int _largestElement = 24 * 1024 * 1024;

  /// An index of this size is read on another thread.
  static const int _largeIndex = 512 * 1024;

  /// What is asked for to get one line.
  static const int _lineBytes = 2048;

  /// Lines this close to each other come with one request.
  static const int _closeBytes = 64 * 1024;
  static const int _largestRequest = 512 * 1024;

  /// A line that does not say how long it stays.
  static const Duration _unknownLength = Duration(seconds: 3);

  @override
  String get id => 'mkv-index';

  @override
  bool isSupported(MediaContext context) {
    if (context.isLocalP2p) return false;
    final uri = Uri.tryParse(context.remoteObjectUrl);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        !_isThisDevice(uri.host);
  }

  static bool _isThisDevice(String host) =>
      host == 'localhost' ||
      host == '::1' ||
      host == '0.0.0.0' ||
      host.startsWith('127.');

  _RemoteFile _open(Uri url, {Uri? place}) => _RemoteFile(
        url,
        place: place,
        clientFactory: _clientFactory,
        pace: pace,
        delay: _delay,
        monotonicNow: _now,
      );

  @override
  Future<ProbedTracks?> probeTracks(
    MediaContext context,
    CancelToken cancel,
  ) async {
    if (!isSupported(context)) return null;
    final file = _open(Uri.parse(context.remoteObjectUrl));
    try {
      return await _describe(file, cancel);
    } on ExtractionUnavailable {
      return null;
    } finally {
      file.close();
    }
  }

  static Future<ProbedTracks?> _describe(
    _RemoteFile file,
    CancelToken cancel,
  ) async {
    final head = await file.read(0, _headBytes, cancel);
    if (head == null) return null;
    final ebml = EbmlElement.read(head, 0);
    if (ebml == null || ebml.id != MatroskaId.ebml) return null;
    final segment = EbmlElement.read(head, ebml.end ?? head.length);
    if (segment == null || segment.id != MatroskaId.segment) return null;
    final origin = segment.dataStart;

    // Where the parts of the file are: seen here, or listed at its start.
    final places = <int, int>{};
    int? moreIsListedAt;
    void note(Uint8List list) {
      for (final seek in EbmlElement.within(list, 0, list.length)) {
        if (seek.id != MatroskaId.seek) continue;
        int? part;
        int? position;
        for (final e
            in EbmlElement.within(list, seek.dataStart, seek.end ?? 0)) {
          if (e.id == MatroskaId.seekId) part = e.unsigned(list);
          if (e.id == MatroskaId.seekPosition) position = e.unsigned(list);
        }
        if (part == null || position == null) continue;
        if (part == MatroskaId.seekHead) {
          moreIsListedAt = origin + position;
        } else {
          places.putIfAbsent(part, () => origin + position!);
        }
      }
    }

    for (final part in EbmlElement.within(head, origin, head.length)) {
      if (part.id == MatroskaId.cluster) break;
      if (part.id == MatroskaId.seekHead) {
        note(part.data(head));
      } else {
        places[part.id] = part.start;
      }
    }

    Future<Uint8List?> dataOf(int id, int? at) async {
      if (at == null) return null;
      var bytes =
          at < head.length ? Uint8List.sublistView(head, at) : Uint8List(0);
      var element = EbmlElement.read(bytes, 0);
      if (element == null) {
        final more = await file.read(at, _headBytes, cancel);
        if (more == null) return null;
        bytes = more;
        element = EbmlElement.read(bytes, 0);
      }
      final size = element?.size;
      if (element == null || element.id != id) return null;
      if (size == null || size > _largestElement) return null;
      if (!element.isWithin(bytes)) {
        final rest = await file.read(
            at + bytes.length, element.end! - bytes.length, cancel);
        if (rest == null) return null;
        bytes = _joined(bytes, rest);
        if (!element.isWithin(bytes)) return null;
      }
      return element.data(bytes);
    }

    final described =
        await dataOf(MatroskaId.tracks, places[MatroskaId.tracks]);
    if (described == null) return null;
    final subtitles = MatroskaSubtitleTrack.parseAll(described)
        .where((track) => track.codec != null && track.isReadable)
        .toList(growable: false);
    List<EmbeddedSubtitleTrack> tracks([MatroskaIndex? index]) =>
        <EmbeddedSubtitleTrack>[
          for (final track in subtitles)
            EmbeddedSubtitleTrack(
              trackIndex: track.number,
              language: track.language,
              codec: track.codec!,
              title: track.name,
              isForced: track.isForced,
              isSdh: track.isSdh,
              lines: index?.lines[track.number]?.length,
            ),
        ];
    // Nothing to read, and no other backend would find more.
    if (!subtitles.any((track) => track.isText)) {
      return ProbedTracks(tracks: tracks());
    }

    var unit = 1000000;
    double? length;
    final info = await dataOf(MatroskaId.info, places[MatroskaId.info]);
    if (info != null) {
      for (final e in EbmlElement.within(info, 0, info.length)) {
        if (e.id == MatroskaId.timestampScale) unit = e.unsigned(info);
        if (e.id == MatroskaId.duration) length = e.number(info);
      }
    }
    if (unit <= 0) return null;

    if (!places.containsKey(MatroskaId.cues) && moreIsListedAt != null) {
      final more = await dataOf(MatroskaId.seekHead, moreIsListedAt);
      if (more != null) note(more);
    }
    final cues = await dataOf(MatroskaId.cues, places[MatroskaId.cues]);
    if (cues == null) return null;
    final index = await _parseIndex(
        cues, <int>{for (final track in subtitles) track.number});
    if (!subtitles.any(
        (track) => track.isText && index.lines.containsKey(track.number))) {
      return null;
    }

    Duration time(num ticks) =>
        Duration(microseconds: (ticks * unit / 1000).round());
    // A recording that was cut out of a longer one. The player counts from
    // its first picture, not from the times in the file.
    var startTime = time(index.firstPicture ?? 0);
    if (startTime < const Duration(milliseconds: 500)) {
      startTime = Duration.zero;
    }
    var duration = time(length ?? 0) - startTime;
    for (final lines in index.lines.values) {
      final last = time(lines.last.time + (lines.last.duration ?? 0));
      if (last - startTime > duration) duration = last - startTime;
    }
    return _IndexedFile(
      tracks: tracks(index),
      startTime: startTime,
      duration: duration,
      subtitles: <int, MatroskaSubtitleTrack>{
        for (final track in subtitles) track.number: track,
      },
      index: index,
      origin: origin,
      unit: unit,
      place: file.place,
    );
  }

  static Future<MatroskaIndex> _parseIndex(Uint8List cues, Set<int> tracks) =>
      cues.length < _largeIndex
          ? Future<MatroskaIndex>.value(MatroskaIndex.parse(cues, tracks))
          : Isolate.run(() => MatroskaIndex.parse(cues, tracks));

  static Uint8List _joined(Uint8List a, Uint8List b) =>
      (BytesBuilder(copy: false)
            ..add(a)
            ..add(b))
          .takeBytes();

  @override
  Stream<ExtractedChunk> extractWindow(
    MediaContext context,
    EmbeddedSubtitleTrack track, {
    required Duration from,
    required Duration window,
    required ProbedTracks probe,
    required CancelToken cancel,
  }) async* {
    if (probe is! _IndexedFile) {
      throw const ExtractionUnavailable('opened by another backend');
    }
    final format = probe.subtitles[track.trackIndex];
    final lines = probe.index.lines[track.trackIndex];
    if (format == null || lines == null) {
      throw const ExtractionUnavailable('not in the index');
    }
    final end = from + window;
    var next = lines.indexWhere((line) => probe.startOf(line) >= from);
    if (next < 0) next = lines.length;
    // The line that is on screen already.
    while (next > 0 && probe.endOf(lines[next - 1]) > from) {
      next--;
    }

    final file = _open(Uri.parse(context.remoteObjectUrl), place: probe.place);
    try {
      while (true) {
        final coveredTo =
            next < lines.length ? probe.startOf(lines[next]) : probe.duration!;
        final done = coveredTo >= end || next >= lines.length;
        if (done) {
          yield ExtractedChunk(
            cues: const <NormalizedCue>[],
            coveredFrom: from,
            coveredTo: coveredTo,
            windowDone: true,
          );
          return;
        }

        final first = next;
        final at = probe.placeOf(lines[first]);
        var last = first;
        while (last + 1 < lines.length) {
          final further = probe.placeOf(lines[last + 1]);
          final gap = further - probe.placeOf(lines[last]);
          if (gap < 0 ||
              gap > _closeBytes ||
              further - at > _largestRequest ||
              probe.startOf(lines[last + 1]) >= end) {
            break;
          }
          last++;
        }
        final bytes = await file.read(
            at, probe.placeOf(lines[last]) - at + _lineBytes, cancel);
        if (cancel.isCancelled || bytes == null) return;

        final cues = <NormalizedCue>[];
        for (; next <= last; next++) {
          final line = lines[next];
          final offset = probe.placeOf(line) - at;
          var block = probe.blockAt(bytes, offset, format.number);
          if (block != null && block.missing > 0) {
            final rest =
                await file.read(at + bytes.length, block.missing, cancel);
            if (cancel.isCancelled || rest == null) return;
            block = probe.blockAt(_joined(bytes, rest), offset, format.number);
          }
          if (block == null || block.missing > 0) {
            if (probe.fits) continue;
            throw const ExtractionUnavailable('the index is wrong');
          }
          probe.fits = true;
          final following = next + 1 < lines.length ? lines[next + 1] : null;
          cues.addAll(_cuesOf(probe, format, line, block, following));
        }
        probe.place = file.place;
        yield ExtractedChunk(
          cues: cues,
          coveredFrom: from,
          coveredTo: next < lines.length
              ? probe.startOf(lines[next])
              : probe.duration!,
        );
      }
    } finally {
      file.close();
    }
  }

  static List<NormalizedCue> _cuesOf(
    _IndexedFile file,
    MatroskaSubtitleTrack track,
    MatroskaIndexEntry line,
    MatroskaBlock block,
    MatroskaIndexEntry? following,
  ) {
    final start = file.startOf(line);
    final ticks = block.duration ?? line.duration;
    var end = start + (ticks == null ? _unknownLength : file.time(ticks));
    if (ticks == null && following != null) {
      final next = file.startOf(following);
      if (next > start && next < end) end = next;
    }
    if (start.isNegative || end <= start) return const <NormalizedCue>[];
    final String text;
    try {
      text = utf8.decode(track.unpack(block.payload), allowMalformed: true);
    } catch (_) {
      return const <NormalizedCue>[];
    }
    if (!track.isAss) {
      return CueNormalizer.normalize(
          <RawCue>[RawCue(start: start, end: end, text: text)]);
    }
    // In the file: number, layer, style, name, margins, effect, text.
    final comma = text.indexOf(',');
    final fields = text.substring(comma + 1);
    final layer = fields.indexOf(',');
    if (comma < 0 || layer < 0) return const <NormalizedCue>[];
    return CueNormalizer.normalize(AssParser.parse('${track.header}\n'
        '[Events]\n'
        'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, '
        'Effect, Text\n'
        'Dialogue: ${fields.substring(0, layer)},${_assTime(start)},'
        '${_assTime(end)}${fields.substring(layer)}'));
  }

  static String _assTime(Duration time) {
    String two(int value) => '$value'.padLeft(2, '0');
    return '${time.inHours}:${two(time.inMinutes % 60)}:'
        '${two(time.inSeconds % 60)}.'
        '${'${time.inMilliseconds % 1000}'.padLeft(3, '0')}';
  }
}

/// What the probe learned about a file.
class _IndexedFile extends ProbedTracks {
  _IndexedFile({
    required super.tracks,
    required super.startTime,
    required super.duration,
    required this.subtitles,
    required this.index,
    required this.origin,
    required this.unit,
    required this.place,
  }) : super(readsOnlySubtitles: true);

  /// By track number.
  final Map<int, MatroskaSubtitleTrack> subtitles;
  final MatroskaIndex index;

  /// Where the data of the segment starts; the index counts from there.
  final int origin;

  /// Nanoseconds in one tick of the file's clock.
  final int unit;

  /// See [_RemoteFile.place].
  Uri? place;

  /// Whether a line was where the index says it is.
  bool fits = false;

  /// How long the size of a cluster is written, less one.
  int _sizeLength = 0;

  Duration time(int ticks) => Duration(microseconds: ticks * unit ~/ 1000);

  Duration startOf(MatroskaIndexEntry line) => time(line.time) - startTime;

  Duration endOf(MatroskaIndexEntry line) =>
      startOf(line) + time(line.duration ?? 0);

  /// The first byte [line] can start at: its cluster begins with an id of
  /// four bytes and a size that takes one byte to eight.
  int placeOf(MatroskaIndexEntry line) =>
      origin + line.cluster + 5 + line.inCluster;

  MatroskaBlock? blockAt(Uint8List bytes, int offset, int track) {
    final known = MatroskaBlock.read(bytes, offset + _sizeLength, track);
    if (known != null) return known;
    for (var length = 0; length < 8; length++) {
      final block = MatroskaBlock.read(bytes, offset + length, track);
      if (block == null) continue;
      _sizeLength = length;
      return block;
    }
    return null;
  }
}

/// A file on a server, read in parts over one connection.
class _RemoteFile {
  _RemoteFile(
    this.url, {
    required this.place,
    required AcquireClientFactory clientFactory,
    required this.pace,
    required CancellableDelay delay,
    required Duration Function() monotonicNow,
  })  : _clientFactory = clientFactory,
        _delay = delay,
        _now = monotonicNow;

  final Uri url;

  /// Where [url] leads. The link of a debrid service only points to the
  /// file; following it for every line would look like as many downloads.
  Uri? place;
  final AcquireClientFactory _clientFactory;
  final Duration pace;
  final CancellableDelay _delay;
  final Duration Function() _now;

  static const Duration _patience = Duration(seconds: 15);

  http.Client? _client;
  Duration? _askedAt;

  void close() {
    _client?.close();
    _client = null;
  }

  /// Up to [length] bytes from [from] on. Null when they cannot be had now.
  /// Throws [ExtractionUnavailable] when the server only sends whole files.
  Future<Uint8List?> read(int from, int length, CancelToken cancel) async {
    final asked = _askedAt;
    if (asked != null) {
      final wait = pace - (_now() - asked);
      if (wait > Duration.zero) await _delay(wait, cancel);
    }
    if (cancel.isCancelled) return null;
    _askedAt = _now();
    final unlink = cancel.onCancel((_) => close());
    try {
      final known = place;
      if (known != null && known != url) {
        final bytes = await _ask(known, from, length);
        if (bytes != null || cancel.isCancelled) return bytes;
        // Such an address runs out; the link leads to a new one.
        place = null;
      }
      return await _ask(url, from, length);
    } finally {
      unlink();
    }
  }

  Future<Uint8List?> _ask(Uri uri, int from, int length) async {
    var at = uri;
    try {
      for (var hop = 0; hop < 6; hop++) {
        final client = _client ??= _clientFactory();
        final response = await client
            .send(http.Request('GET', at)
              ..followRedirects = false
              ..headers['Range'] = 'bytes=$from-${from + length - 1}'
              ..headers['Accept-Encoding'] = 'identity')
            .timeout(_patience);
        if (response.statusCode == 206) {
          final bytes = BytesBuilder(copy: false);
          await for (final part in response.stream.timeout(_patience)) {
            bytes.add(part);
            // Not at [length]: only a reply that was read to its end leaves
            // the connection open for the next one.
            if (bytes.length > length) break;
          }
          place = at;
          return bytes.takeBytes();
        }
        // The rest is not wanted. After a 200 it would be the whole film.
        close();
        if (response.statusCode == 200) {
          throw const ExtractionUnavailable('sends whole files only');
        }
        final next = response.headers['location'];
        if (response.statusCode ~/ 100 != 3 || next == null) return null;
        at = at.resolve(next);
      }
    } on ExtractionUnavailable {
      rethrow;
    } catch (_) {
      close();
    }
    return null;
  }
}
