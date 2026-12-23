import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
// Only symbols that exist both in ffmpeg_kit_flutter_new_https 2.6.2 and in
// the Legacy iOS Dart-only stand-in (tools/ios_legacy/packages/...):
// FFmpegKit.executeWithArguments, FFprobeKit.executeWithArguments,
// Session.getReturnCode / getOutput and ReturnCode.isSuccess. The stand-in
// has no executeAsync and no FFmpegKit.cancel, so a run cannot be killed;
// instead every run is bounded by `-to <end>` and its output is tailed
// while it runs.
import 'package:ffmpeg_kit_flutter_new_https/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_https/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_https/return_code.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/cancel_token.dart';
import '../../core/normalized_cue.dart';
import '../media_context.dart';
import 'extraction_backend.dart';
import 'srt_stream_parser.dart';

/// Runs FFmpeg and FFprobe. Injectable so tests need no native code.
abstract class FfmpegRunner {
  /// Runs FFprobe; returns its standard output, or null on failure.
  Future<String?> probe(List<String> arguments);

  /// Runs FFmpeg to completion; returns true on success.
  Future<bool> run(List<String> arguments);
}

/// [FfmpegRunner] over `ffmpeg_kit_flutter_new_https`.
class FfmpegKitRunner implements FfmpegRunner {
  const FfmpegKitRunner();

  @override
  Future<String?> probe(List<String> arguments) async {
    final session = await FFprobeKit.executeWithArguments(arguments);
    if (!ReturnCode.isSuccess(await session.getReturnCode())) return null;
    return session.getOutput();
  }

  @override
  Future<bool> run(List<String> arguments) async {
    final session = await FFmpegKit.executeWithArguments(arguments);
    return ReturnCode.isSuccess(await session.getReturnCode());
  }
}

/// Where a run writes; tests pass a temporary directory.
typedef TempDirectoryProvider = Future<Directory> Function();

/// Extracts embedded text subtitles with FFmpegKit on Android and macOS.
///
/// Each window runs
/// `ffmpeg -ss <from> -copyts -i <url> -map 0:<track> -vn -an -dn -c:s srt
/// -to <end> -flush_packets 1 <temp>.srt` while Dart tails the temp file and
/// parses complete cues as they appear. Cancelling stops the tailing and
/// deletes the temp file at once; the bounded FFmpeg run ends on its own
/// (or after `-rw_timeout`), and its late output is deleted again when it
/// finishes.
///
/// The bound has to be an output option: FFmpeg ignores `-t` before `-i`
/// for a subtitle that is converted, and reads the whole file. It stops at
/// the first line past `<end>`, so it does read on through a long silence.
///
/// Never used on iOS (including Legacy iOS, where FFmpegKit is a stub): D8
/// limits iOS to external text subtitles.
class FfmpegKitTailBackend implements ProgressiveExtractionBackend {
  FfmpegKitTailBackend({
    FfmpegRunner runner = const FfmpegKitRunner(),
    TempDirectoryProvider? tempDirectory,
    bool Function()? platformSupported,
    this.pollInterval = const Duration(milliseconds: 250),
  })  : _runner = runner,
        _tempDirectory = tempDirectory ?? getTemporaryDirectory,
        _platformSupported = platformSupported ?? _defaultPlatform;

  final FfmpegRunner _runner;
  final TempDirectoryProvider _tempDirectory;
  final bool Function() _platformSupported;

  /// How often the growing output file is read.
  final Duration pollInterval;

  static const String _networkTimeoutMicros = '30000000';

  static bool _defaultPlatform() => Platform.isAndroid || Platform.isMacOS;

  @override
  String get id => 'ffmpegkit';

  @override
  bool isSupported(MediaContext context) {
    if (!_platformSupported()) return false;
    final uri = Uri.tryParse(context.remoteObjectUrl);
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
  }

  @override
  Future<ProbedTracks?> probeTracks(
    MediaContext context,
    CancelToken cancel,
  ) async {
    if (!isSupported(context)) return null;
    final String? output;
    try {
      output = await _runner.probe(<String>[
        '-v',
        'error',
        '-rw_timeout',
        _networkTimeoutMicros,
        '-probesize',
        '12000000',
        '-analyzeduration',
        '12000000',
        '-show_entries',
        'format=start_time,duration:stream=index,codec_type,codec_name'
            ':stream_tags=language,title'
            ':stream_disposition=forced,hearing_impaired',
        '-of',
        'json',
        context.remoteObjectUrl,
      ]).timeout(const Duration(seconds: 40));
    } catch (_) {
      return null;
    }
    if (cancel.isCancelled || output == null || output.trim().isEmpty) {
      return null;
    }
    return parseProbe(output);
  }

  /// Every line of FFprobe's JSON begins with one of these.
  static final RegExp _jsonLine = RegExp(r'^\s*["{}\]]');

  /// Parses FFprobe's JSON (`-show_entries ... -of json`).
  ///
  /// FFmpegKit returns the session's whole log, so messages such as
  /// `[ac3 @ 0x7f...] error decoding the audio block` stand between the
  /// lines of the JSON; one damaged frame is enough for that.
  static ProbedTracks? parseProbe(String output) {
    final Object? decoded;
    try {
      decoded = jsonDecode(
          LineSplitter.split(output).where(_jsonLine.hasMatch).join('\n'));
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final format = decoded['format'];
    Duration? seconds(Object? raw) {
      final value = double.tryParse(raw?.toString() ?? '');
      if (value == null || !value.isFinite || value < 0) return null;
      return Duration(microseconds: (value * 1e6).round());
    }

    final startTime = format is Map
        ? seconds(format['start_time']) ?? Duration.zero
        : Duration.zero;
    final duration = format is Map ? seconds(format['duration']) : null;
    final streams = decoded['streams'];
    final tracks = <EmbeddedSubtitleTrack>[];
    if (streams is List) {
      for (final raw in streams) {
        if (raw is! Map) continue;
        final type = raw['codec_type']?.toString();
        if (type != null && type != 'subtitle') continue;
        final index = raw['index'] is num
            ? (raw['index'] as num).toInt()
            : int.tryParse(raw['index']?.toString() ?? '');
        if (index == null || index < 0) continue;
        final tags = raw['tags'] is Map ? raw['tags'] as Map : const {};
        final disposition =
            raw['disposition'] is Map ? raw['disposition'] as Map : const {};
        tracks.add(EmbeddedSubtitleTrack(
          trackIndex: index,
          codec: (raw['codec_name']?.toString() ?? '').trim().toLowerCase(),
          language: (tags['language']?.toString() ?? '').trim().toLowerCase(),
          title: (tags['title']?.toString() ?? '').trim(),
          isForced: _truthy(disposition['forced']),
          isSdh: _truthy(disposition['hearing_impaired']),
        ));
      }
    }
    return ProbedTracks(
      tracks: tracks,
      startTime: startTime,
      duration: duration,
    );
  }

  static bool _truthy(Object? value) =>
      value == true || value == 1 || value?.toString() == '1';

  /// The FFmpeg arguments for one window. With `-copyts` the lines keep the
  /// container's times, which begin at [startTime]; `-ss` counts from there
  /// by itself, `-to` does not.
  static List<String> windowArguments({
    required String url,
    required int streamIndex,
    required Duration from,
    required Duration window,
    required Duration startTime,
    required String outputPath,
  }) =>
      <String>[
        '-hide_banner',
        '-loglevel',
        'error',
        '-nostdin',
        '-y',
        '-rw_timeout',
        _networkTimeoutMicros,
        if (from > Duration.zero) ...<String>['-ss', _seconds(from)],
        '-copyts',
        '-i',
        url,
        '-map',
        '0:$streamIndex',
        '-vn',
        '-an',
        '-dn',
        '-c:s',
        'srt',
        '-to',
        _seconds(startTime + from + window),
        '-flush_packets',
        '1',
        '-f',
        'srt',
        outputPath,
      ];

  static String _seconds(Duration value) =>
      (value.inMicroseconds / 1e6).toStringAsFixed(3);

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
    if (!isSupported(context)) {
      throw const ExtractionUnavailable('FFmpegKit not available here');
    }
    final directory = await _tempDirectory();
    final digest = sha1
        .convert(utf8.encode(
            '${context.remoteObjectUrl}|${track.trackIndex}|${from.inMilliseconds}'))
        .toString()
        .substring(0, 20);
    final dir = Directory('${directory.path}/orvix-ai-v2-embedded');
    await dir.create(recursive: true);
    final file = File('${dir.path}/w_$digest.srt');
    await _delete(file);

    var finished = false;
    var succeeded = false;
    final run = _runner
        .run(windowArguments(
          url: context.remoteObjectUrl,
          streamIndex: track.trackIndex,
          from: from,
          window: window,
          startTime: probe.startTime,
          outputPath: file.path,
        ))
        .then((ok) => succeeded = ok, onError: (Object _) => succeeded = false)
        .whenComplete(() {
      finished = true;
      // A cancelled run may still have written after the tail stopped.
      if (cancel.isCancelled) unawaited(_delete(file));
    });
    final deleteOnCancel = cancel.onCancel((_) => unawaited(_delete(file)));

    final parser = SrtStreamParser(rebase: probe.startTime);
    var offset = 0;
    var coveredTo = from;
    try {
      while (true) {
        if (cancel.isCancelled) return;
        final done = finished;
        final bytes = await _readFrom(file, offset);
        if (bytes.isNotEmpty) {
          offset += bytes.length;
          final cues = parser.addBytes(bytes);
          if (cues.isNotEmpty) {
            coveredTo = _maxEnd(cues, coveredTo);
            yield ExtractedChunk(
              cues: cues,
              coveredFrom: from,
              coveredTo: coveredTo,
              mediaDuration: probe.duration,
            );
          }
        }
        if (done) break;
        await Future.any(<Future<void>>[
          Future<void>.delayed(pollInterval),
          run.then((_) {}),
          cancel.whenCancelled,
        ]);
      }
      if (cancel.isCancelled) return;
      final rest = parser.close();
      if (!succeeded) {
        if (rest.isNotEmpty) {
          yield ExtractedChunk(
            cues: rest,
            coveredFrom: from,
            coveredTo: _maxEnd(rest, coveredTo),
            mediaDuration: probe.duration,
          );
        }
        return;
      }
      yield ExtractedChunk(
        cues: rest,
        coveredFrom: from,
        coveredTo: from + window,
        windowDone: true,
        mediaDuration: probe.duration,
      );
    } finally {
      deleteOnCancel();
      if (finished) {
        await _delete(file);
      } else {
        unawaited(_delete(file));
      }
    }
  }

  static Future<List<int>> _readFrom(File file, int offset) async {
    try {
      if (!await file.exists()) return const <int>[];
      final length = await file.length();
      if (length <= offset) return const <int>[];
      final handle = await file.open();
      try {
        await handle.setPosition(offset);
        return await handle.read(length - offset);
      } finally {
        await handle.close();
      }
    } on FileSystemException {
      return const <int>[];
    }
  }

  static Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Already gone, or still held open on Windows; nothing to do.
    }
  }

  static Duration _maxEnd(List<NormalizedCue> cues, Duration atLeast) {
    var end = atLeast;
    for (final cue in cues) {
      if (cue.end > end) end = cue.end;
    }
    return end;
  }
}
