// Small MKV files, made byte by byte, and a server that sends parts of them.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

List<int> _bytesOf(int value) {
  final bytes = <int>[];
  do {
    bytes.insert(0, value & 0xFF);
    value >>= 8;
  } while (value > 0);
  return bytes;
}

/// An element: its id, the size of [data] (written with [sizeLength] bytes)
/// and [data].
Uint8List mkvElement(int id, List<int> data, {int sizeLength = 8}) {
  final size = List<int>.filled(sizeLength, 0);
  var left = data.length;
  for (var i = sizeLength - 1; i >= 0; i--) {
    size[i] = left & 0xFF;
    left >>= 8;
  }
  size[0] |= 0x80 >> (sizeLength - 1);
  return _joined(<List<int>>[_bytesOf(id), size, data]);
}

/// [mkvElement]s are megabytes long; a list literal of them takes seconds.
Uint8List _joined(List<List<int>> parts) {
  final bytes = BytesBuilder(copy: false);
  parts.forEach(bytes.add);
  return bytes.takeBytes();
}

Uint8List _number(int id, int value) => mkvElement(id, _bytesOf(value));
Uint8List _text(int id, String value) => mkvElement(id, utf8.encode(value));

class MkvLine {
  const MkvLine(this.start, this.end, this.text);

  /// Milliseconds.
  final int start;
  final int end;
  final String text;
}

/// A subtitle track of an [mkvFile].
class MkvTrack {
  const MkvTrack({
    required this.number,
    required this.lines,
    this.codec = 'S_TEXT/UTF8',
    this.language = 'eng',
    this.newLanguage,
    this.name = '',
    this.header = '',
    this.isForced = false,
    this.isZlib = false,
    this.stripped = const <int>[],
    this.isIndexed = true,
    this.durationIsInIndexOnly = false,
  });

  final int number;
  final List<MkvLine> lines;
  final String codec;
  final String language;
  final String? newLanguage;
  final String name;
  final String header;
  final bool isForced;
  final bool isZlib;

  /// Bytes all lines start with, which are left out of the file.
  final List<int> stripped;
  final bool isIndexed;
  final bool durationIsInIndexOnly;
}

/// An MKV file with a picture track (number 1) that takes [videoBytes] every
/// two seconds, and [tracks].
Uint8List mkvFile({
  required List<MkvTrack> tracks,
  required Duration duration,
  int videoBytes = 100 * 1024,
  int clusterSizeLength = 8,
  bool hasIndex = true,
  bool hasDuration = true,
  Duration startsAt = Duration.zero,
}) {
  final body = BytesBuilder();
  final head = mkvElement(0x1A45DFA3, _text(0x4282, 'matroska'));
  // The list of parts has a fixed length, so it can be written last.
  const listLength = 200;
  final trackEntries = BytesBuilder()
    ..add(mkvElement(0xAE, <int>[
      ..._number(0xD7, 1),
      ..._number(0x83, 1),
      ..._text(0x86, 'V_MPEGH/ISO/HEVC'),
    ]));
  for (final track in tracks) {
    trackEntries.add(mkvElement(0xAE, <int>[
      ..._number(0xD7, track.number),
      ..._number(0x83, 17),
      ..._text(0x86, track.codec),
      ..._text(0x22B59C, track.language),
      if (track.newLanguage != null) ..._text(0x22B59D, track.newLanguage!),
      if (track.name.isNotEmpty) ..._text(0x536E, track.name),
      if (track.header.isNotEmpty) ..._text(0x63A2, track.header),
      if (track.isForced) ..._number(0x55AA, 1),
      if (track.isZlib || track.stripped.isNotEmpty)
        ...mkvElement(
          0x6D80,
          mkvElement(
            0x6240,
            mkvElement(0x5034, <int>[
              ..._number(0x4254, track.isZlib ? 0 : 3),
              if (!track.isZlib) ...mkvElement(0x4255, track.stripped),
            ]),
          ),
        ),
    ]));
  }
  final length = ByteData(8)..setFloat64(0, duration.inMilliseconds.toDouble());
  final info = mkvElement(0x1549A966, <int>[
    ..._number(0x2AD7B1, 1000000),
    if (hasDuration) ...mkvElement(0x4489, length.buffer.asUint8List()),
  ]);
  final described = mkvElement(0x1654AE6B, trackEntries.takeBytes());
  final parts = <int, int>{0x1549A966: listLength};
  parts[0x1654AE6B] = listLength + info.length;
  body
    ..add(info)
    ..add(described);

  final index = BytesBuilder();
  const clusterTime = 10000;
  final offset = startsAt.inMilliseconds;
  for (var at = 0; at < duration.inMilliseconds; at += clusterTime) {
    final cluster = BytesBuilder();
    final position = listLength + body.length;
    cluster.add(_number(0xE7, at + offset));
    index.add(mkvElement(0xBB, <int>[
      ..._number(0xB3, at + offset),
      ...mkvElement(
          0xB7, <int>[..._number(0xF7, 1), ..._number(0xF1, position)]),
    ]));
    for (var t = at; t < at + clusterTime; t += 2000) {
      final time = t - at;
      cluster.add(mkvElement(
          0xA3,
          Uint8List(4 + videoBytes)
            ..setAll(0, <int>[0x81, time >> 8, time & 0xFF, 0x80])));
      for (final track in tracks) {
        for (final (number, line) in track.lines.indexed) {
          if (line.start < t || line.start >= t + 2000) continue;
          final relative = line.start - at;
          var payload = utf8.encode(
              track.codec.contains('ASS') ? '$number,${line.text}' : line.text);
          if (track.isZlib) {
            payload = Uint8List.fromList(zlib.encode(payload));
          } else if (track.stripped.isNotEmpty) {
            payload = payload.sublist(track.stripped.length);
          }
          if (track.isIndexed) {
            index.add(mkvElement(0xBB, <int>[
              ..._number(0xB3, line.start + offset),
              ...mkvElement(0xB7, <int>[
                ..._number(0xF7, track.number),
                ..._number(0xF1, position),
                ..._number(0xF0, cluster.length),
                ..._number(0xB2, line.end - line.start),
              ]),
            ]));
          }
          cluster.add(mkvElement(0xA0, <int>[
            ...mkvElement(0xA1, <int>[
              0x80 | track.number, relative >> 8, relative & 0xFF, 0, //
              ...payload,
            ]),
            if (!track.durationIsInIndexOnly)
              ..._number(0x9B, line.end - line.start),
          ]));
        }
      }
    }
    body.add(mkvElement(0x1F43B675, cluster.takeBytes(),
        sizeLength: clusterSizeLength));
  }
  if (hasIndex) {
    parts[0x1C53BB6B] = listLength + body.length;
    body.add(mkvElement(0x1C53BB6B, index.takeBytes()));
  }

  final list = mkvElement(0x114D9B74, <int>[
    for (final part in parts.entries)
      ...mkvElement(0x4DBB, <int>[
        ...mkvElement(0x53AB, _bytesOf(part.key)),
        ..._number(0x53AC, part.value),
      ]),
  ]);
  return _joined(<List<int>>[
    head,
    mkvElement(
      0x18538067,
      _joined(<List<int>>[
        list,
        mkvElement(0xEC, Uint8List(listLength - list.length - 9)),
        body.takeBytes(),
      ]),
    ),
  ]);
}

/// One request to a [RangeHost].
class RangeRequest {
  const RangeRequest(this.url, this.from, this.to);

  final Uri url;
  final int from;
  final int to;
}

/// A server that sends [file], or any part of it.
class RangeHost {
  RangeHost(this.file);

  final Uint8List file;

  /// Whether it only ever sends the whole file.
  bool ignoresRanges = false;

  /// Answers a request in another way than with the bytes asked for.
  http.StreamedResponse? Function(RangeRequest request)? instead;

  final List<RangeRequest> requests = <RangeRequest>[];

  /// Bytes that went over the wire.
  int sent = 0;
  int openClients = 0;

  http.Client client() {
    openClients++;
    return _RangeClient(this);
  }

  static http.StreamedResponse reply(
    int status, {
    Map<String, String> headers = const <String, String>{},
  }) =>
      http.StreamedResponse(const Stream<List<int>>.empty(), status,
          headers: headers);
}

class _RangeClient extends http.BaseClient {
  _RangeClient(this.host);

  final RangeHost host;
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed) throw http.ClientException('closed');
    final range = RegExp(r'^bytes=(\d+)-(\d+)$')
        .firstMatch(request.headers['Range'] ?? '')!;
    final from = int.parse(range.group(1)!);
    final to = math.min(int.parse(range.group(2)!), host.file.length - 1);
    final asked = RangeRequest(request.url, from, to);
    host.requests.add(asked);
    final other = host.instead?.call(asked);
    if (other != null) return other;
    if (host.ignoresRanges) {
      return http.StreamedResponse(_send(0, host.file.length), 200);
    }
    if (from >= host.file.length) return RangeHost.reply(416);
    return http.StreamedResponse(_send(from, to + 1), 206, headers: {
      'content-range': 'bytes $from-$to/${host.file.length}',
    });
  }

  Stream<List<int>> _send(int from, int to) async* {
    for (var at = from; at < to && !_closed; at += 16384) {
      final end = math.min(at + 16384, to);
      host.sent += end - at;
      yield Uint8List.sublistView(host.file, at, end);
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    host.openClients--;
  }
}
