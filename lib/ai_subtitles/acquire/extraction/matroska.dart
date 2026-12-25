import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:math' as math;
import 'dart:typed_data';

import 'extraction_backend.dart';

/// The element ids this app reads
/// (https://www.matroska.org/technical/elements.html).
abstract final class MatroskaId {
  static const int ebml = 0x1A45DFA3;
  static const int segment = 0x18538067;
  static const int seekHead = 0x114D9B74;
  static const int seek = 0x4DBB;
  static const int seekId = 0x53AB;
  static const int seekPosition = 0x53AC;
  static const int info = 0x1549A966;
  static const int timestampScale = 0x2AD7B1;
  static const int duration = 0x4489;
  static const int tracks = 0x1654AE6B;
  static const int trackEntry = 0xAE;
  static const int trackNumber = 0xD7;
  static const int trackType = 0x83;
  static const int codecId = 0x86;
  static const int codecPrivate = 0x63A2;
  static const int name = 0x536E;
  static const int language = 0x22B59C;
  static const int languageBcp47 = 0x22B59D;
  static const int flagForced = 0x55AA;
  static const int flagHearingImpaired = 0x55AB;
  static const int contentEncodings = 0x6D80;
  static const int contentEncoding = 0x6240;
  static const int contentCompression = 0x5034;
  static const int contentCompAlgo = 0x4254;
  static const int contentCompSettings = 0x4255;
  static const int cues = 0x1C53BB6B;
  static const int cuePoint = 0xBB;
  static const int cueTime = 0xB3;
  static const int cueTrackPositions = 0xB7;
  static const int cueTrack = 0xF7;
  static const int cueClusterPosition = 0xF1;
  static const int cueRelativePosition = 0xF0;
  static const int cueDuration = 0xB2;
  static const int cluster = 0x1F43B675;
  static const int blockGroup = 0xA0;
  static const int block = 0xA1;
  static const int blockDuration = 0x9B;
  static const int simpleBlock = 0xA3;
}

/// One element: its id and where it is in the bytes it was read from.
class EbmlElement {
  const EbmlElement(this.id, this.start, this.dataStart, this.size);

  final int id;
  final int start;
  final int dataStart;

  /// Null when it was written without one, as in a live recording.
  final int? size;

  int? get end => size == null ? null : dataStart + size!;

  /// The element at [at], or null when there is none or its header is cut
  /// off.
  static EbmlElement? read(Uint8List bytes, int at) {
    if (at < 0 || at >= bytes.length) return null;
    final first = bytes[at];
    final idLength = _lengthOf(first);
    if (idLength > 4 || at + idLength >= bytes.length) return null;
    var id = 0;
    for (var i = 0; i < idLength; i++) {
      id = (id << 8) | bytes[at + i];
    }
    final sizeAt = at + idLength;
    final sizeLength = _lengthOf(bytes[sizeAt]);
    if (sizeLength > 8 || sizeAt + sizeLength > bytes.length) return null;
    final size = _number(bytes, sizeAt, sizeLength);
    return EbmlElement(id, at, sizeAt + sizeLength,
        size == (1 << (7 * sizeLength)) - 1 ? null : size);
  }

  /// How many bytes the variable-length number starting with [first] takes.
  static int _lengthOf(int first) {
    for (var length = 1; length <= 8; length++) {
      if (first & (0x80 >> (length - 1)) != 0) return length;
    }
    return 9;
  }

  static int _number(Uint8List bytes, int at, int length) {
    var value = bytes[at] & (0xFF >> length);
    for (var i = 1; i < length; i++) {
      value = (value << 8) | bytes[at + i];
    }
    return value;
  }

  /// The elements between [from] and [to], up to the first damaged one. The
  /// last one may go on beyond the end of [bytes].
  static Iterable<EbmlElement> within(Uint8List bytes, int from, int to) sync* {
    final end = math.min(to, bytes.length);
    var at = from;
    while (at < end) {
      final element = read(bytes, at);
      if (element == null) return;
      yield element;
      final next = element.end;
      if (next == null) return;
      at = next;
    }
  }

  bool isWithin(Uint8List bytes) => size != null && end! <= bytes.length;

  /// What the element holds, as far as [bytes] goes.
  Uint8List data(Uint8List bytes) => Uint8List.sublistView(
      bytes, dataStart, math.min(end ?? bytes.length, bytes.length));

  int unsigned(Uint8List bytes) {
    var value = 0;
    for (final byte in data(bytes)) {
      value = (value << 8) | byte;
    }
    return value;
  }

  double number(Uint8List bytes) {
    final view = ByteData.sublistView(data(bytes));
    return switch (view.lengthInBytes) {
      4 => view.getFloat32(0),
      8 => view.getFloat64(0),
      _ => 0,
    };
  }

  String text(Uint8List bytes) =>
      utf8.decode(data(bytes), allowMalformed: true).replaceAll('\u0000', '');
}

/// A subtitle track as the file describes it.
class MatroskaSubtitleTrack {
  const MatroskaSubtitleTrack({
    required this.number,
    required this.codecId,
    this.name = '',
    this.language = 'eng',
    this.isForced = false,
    this.isSdh = false,
    this.header = '',
    this.isZlib = false,
    this.strippedBytes,
    this.isReadable = true,
  });

  final int number;
  final String codecId;
  final String name;
  final String language;
  final bool isForced;
  final bool isSdh;

  /// The styles of an ASS track.
  final String header;

  /// How its lines were made smaller: with zlib, or by leaving out the
  /// bytes that all of them start with.
  final bool isZlib;
  final Uint8List? strippedBytes;

  /// False when they are encrypted or packed in a way nobody uses.
  final bool isReadable;

  static const Map<String, String> _codecs = <String, String>{
    'S_TEXT/UTF8': 'subrip',
    'S_TEXT/ASCII': 'subrip',
    'S_TEXT/WEBVTT': 'webvtt',
    'S_TEXT/ASS': 'ass',
    'S_TEXT/SSA': 'ssa',
    'S_ASS': 'ass',
    'S_SSA': 'ssa',
    'S_HDMV/PGS': 'hdmv_pgs_subtitle',
    'S_VOBSUB': 'dvd_subtitle',
    'S_DVBSUB': 'dvb_subtitle',
  };

  /// FFmpeg's name for the format, or null when nothing here reads it.
  String? get codec => _codecs[codecId];

  bool get isAss => codec == 'ass' || codec == 'ssa';

  bool get isText =>
      codec != null && !EmbeddedSubtitleTrack.bitmapCodecs.contains(codec);

  /// One line as it was before it was packed. Throws when it is damaged.
  Uint8List unpack(Uint8List payload) {
    if (isZlib) return Uint8List.fromList(zlib.decode(payload));
    final stripped = strippedBytes;
    if (stripped == null || stripped.isEmpty) return payload;
    return Uint8List.fromList(<int>[...stripped, ...payload]);
  }

  static List<MatroskaSubtitleTrack> parseAll(Uint8List tracks) =>
      <MatroskaSubtitleTrack>[
        for (final entry in EbmlElement.within(tracks, 0, tracks.length).where(
            (element) =>
                element.id == MatroskaId.trackEntry &&
                element.isWithin(tracks)))
          ..._parse(entry.data(tracks)),
      ];

  static final RegExp _english = RegExp(r'^en(-|$)');

  static Iterable<MatroskaSubtitleTrack> _parse(Uint8List entry) {
    int? number;
    var type = 0;
    var codecId = '';
    var name = '';
    var header = '';
    var language = 'eng';
    String? newLanguage;
    var forced = false;
    var sdh = false;
    var zlib = false;
    Uint8List? stripped;
    var readable = true;
    for (final e in EbmlElement.within(entry, 0, entry.length)) {
      if (!e.isWithin(entry)) break;
      switch (e.id) {
        case MatroskaId.trackNumber:
          number = e.unsigned(entry);
        case MatroskaId.trackType:
          type = e.unsigned(entry);
        case MatroskaId.codecId:
          codecId = e.text(entry).trim();
        case MatroskaId.codecPrivate:
          header = e.text(entry);
        case MatroskaId.name:
          name = e.text(entry).trim();
        case MatroskaId.language:
          language = e.text(entry).trim().toLowerCase();
        case MatroskaId.languageBcp47:
          newLanguage = e.text(entry).trim().toLowerCase();
        case MatroskaId.flagForced:
          forced = e.unsigned(entry) != 0;
        case MatroskaId.flagHearingImpaired:
          sdh = e.unsigned(entry) != 0;
        case MatroskaId.contentEncodings:
          final encodings = e.data(entry);
          final all = EbmlElement.within(encodings, 0, encodings.length)
              .where((element) => element.id == MatroskaId.contentEncoding)
              .toList();
          if (all.length != 1 || !all.single.isWithin(encodings)) {
            readable = false;
            continue;
          }
          final encoding = all.single.data(encodings);
          EbmlElement? compression;
          for (final part in EbmlElement.within(encoding, 0, encoding.length)) {
            if (part.id == MatroskaId.contentCompression) compression = part;
          }
          if (compression == null || !compression.isWithin(encoding)) {
            readable = false;
            continue;
          }
          final how = compression.data(encoding);
          var algorithm = 0;
          for (final part in EbmlElement.within(how, 0, how.length)) {
            if (part.id == MatroskaId.contentCompAlgo) {
              algorithm = part.unsigned(how);
            } else if (part.id == MatroskaId.contentCompSettings) {
              stripped = part.data(how);
            }
          }
          zlib = algorithm == 0;
          readable = algorithm == 0 || algorithm == 3;
      }
    }
    if (number == null || type != 17) return const <MatroskaSubtitleTrack>[];
    return <MatroskaSubtitleTrack>[
      MatroskaSubtitleTrack(
        number: number,
        codecId: codecId,
        name: name,
        // The newer field wins. For English it is written the older way,
        // which is what the choice of a track knows best.
        language: newLanguage == null
            ? language
            : (_english.hasMatch(newLanguage) ? 'eng' : newLanguage),
        isForced: forced,
        isSdh: sdh,
        header: header,
        isZlib: zlib,
        strippedBytes: zlib ? null : stripped,
        isReadable: readable,
      ),
    ];
  }
}

/// Where a file says one line is.
class MatroskaIndexEntry {
  const MatroskaIndexEntry({
    required this.time,
    required this.cluster,
    required this.inCluster,
    this.duration,
  });

  /// When it starts, and how long it stays, in the file's own unit.
  final int time;
  final int? duration;

  /// Where its cluster starts, counted from the start of the segment's
  /// data, and where in the cluster's data the line starts.
  final int cluster;
  final int inCluster;
}

/// The part of a file's index (`Cues`) that is about its subtitle lines.
class MatroskaIndex {
  const MatroskaIndex(this.lines, this.firstPicture);

  /// By track number, in the order they start.
  final Map<int, List<MatroskaIndexEntry>> lines;

  /// When the other tracks begin, or null when they are not in the index.
  final int? firstPicture;

  /// Reads the data of the `Cues` element. Lines whose place in the cluster
  /// is not given are left out: finding them would take the whole cluster.
  static MatroskaIndex parse(Uint8List cues, Set<int> subtitleTracks) {
    final lines = <int, List<MatroskaIndexEntry>>{};
    int? firstPicture;
    for (final point in EbmlElement.within(cues, 0, cues.length)) {
      if (point.id != MatroskaId.cuePoint || !point.isWithin(cues)) continue;
      int? time;
      for (final e in EbmlElement.within(cues, point.dataStart, point.end!)) {
        if (e.id == MatroskaId.cueTime) {
          time = e.unsigned(cues);
          continue;
        }
        if (e.id != MatroskaId.cueTrackPositions || time == null) continue;
        int? track;
        int? cluster;
        int? inCluster;
        int? duration;
        final parts =
            EbmlElement.within(cues, e.dataStart, e.end ?? point.end!);
        for (final part in parts) {
          switch (part.id) {
            case MatroskaId.cueTrack:
              track = part.unsigned(cues);
            case MatroskaId.cueClusterPosition:
              cluster = part.unsigned(cues);
            case MatroskaId.cueRelativePosition:
              inCluster = part.unsigned(cues);
            case MatroskaId.cueDuration:
              duration = part.unsigned(cues);
          }
        }
        if (track == null || cluster == null) continue;
        if (!subtitleTracks.contains(track)) {
          if (firstPicture == null || time < firstPicture) firstPicture = time;
        } else if (inCluster != null) {
          (lines[track] ??= <MatroskaIndexEntry>[]).add(MatroskaIndexEntry(
            time: time,
            cluster: cluster,
            inCluster: inCluster,
            duration: duration,
          ));
        }
      }
    }
    for (final track in lines.values) {
      _sort(track);
    }
    return MatroskaIndex(lines, firstPicture);
  }

  /// Nearly every index is in order already.
  static void _sort(List<MatroskaIndexEntry> entries) {
    for (var i = 1; i < entries.length; i++) {
      if (entries[i].time < entries[i - 1].time) {
        entries.sort((a, b) => a.time != b.time
            ? a.time.compareTo(b.time)
            : (a.cluster + a.inCluster).compareTo(b.cluster + b.inCluster));
        return;
      }
    }
  }
}

/// A block of one subtitle line.
class MatroskaBlock {
  const MatroskaBlock({
    required this.payload,
    required this.duration,
    required this.missing,
  });

  /// The line as it is in the file, or what was read of it.
  final Uint8List payload;

  /// How long it stays, in the file's own unit; null when it does not say.
  final int? duration;

  /// How many more bytes have to be read for all of it.
  final int missing;

  /// More than any line of text needs.
  static const int longest = 1 << 20;

  /// The block of [track] at [at], or null when there is something else.
  static MatroskaBlock? read(Uint8List bytes, int at, int track) {
    final element = EbmlElement.read(bytes, at);
    final size = element?.size;
    if (element == null || size == null || size > longest) return null;
    final missing = math.max(0, element.end! - bytes.length);
    if (element.id == MatroskaId.simpleBlock) {
      final payload = _payload(bytes, element, track);
      return payload == null
          ? null
          : MatroskaBlock(payload: payload, duration: null, missing: missing);
    }
    if (element.id != MatroskaId.blockGroup) return null;
    Uint8List? payload;
    int? duration;
    for (final part
        in EbmlElement.within(bytes, element.dataStart, element.end!)) {
      if (part.size == null || part.end! > element.end!) return null;
      if (part.id == MatroskaId.block) {
        payload = _payload(bytes, part, track);
        if (payload == null) return null;
      } else if (part.id == MatroskaId.blockDuration && part.isWithin(bytes)) {
        duration = part.unsigned(bytes);
      }
    }
    return payload == null
        ? null
        : MatroskaBlock(payload: payload, duration: duration, missing: missing);
  }

  /// What a block of [track] holds, without its header: the track number,
  /// two bytes of time and the flags.
  static Uint8List? _payload(Uint8List bytes, EbmlElement block, int track) {
    final at = block.dataStart;
    if (at >= bytes.length) return null;
    final length = EbmlElement._lengthOf(bytes[at]);
    final from = at + length + 3;
    if (length > 8 || from > block.end! || from > bytes.length) return null;
    if (EbmlElement._number(bytes, at, length) != track) return null;
    // Several frames in one block; no subtitle is stored like that.
    if (bytes[from - 1] & 0x06 != 0) return null;
    return Uint8List.sublistView(
        bytes, from, math.min(block.end!, bytes.length));
  }
}
