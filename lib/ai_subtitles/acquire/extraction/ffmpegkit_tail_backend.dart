import 'dart:async';
import 'dart:convert';
import 'dart:io';

// Legacy iOS compiles this file against a Dart-only stand-in
// (tools/ios_legacy/packages/...), which has to know every symbol used here.
import 'package:ffmpeg_kit_flutter_new_https/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_https/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_https/ffmpeg_session.dart';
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

  /// Runs FFmpeg until it ends by itself or [cancel] fires. Returns true
  /// when it did all it was asked to.
  Future<bool> run(List<String> arguments, CancelToken cancel);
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
  Future<bool> run(List<String> arguments, CancelToken cancel) async {
    final session = await FFmpegSession.create(arguments);
    if (cancel.isCancelled) return false;
    var running = true;
    final unlink = cancel.onCancel((_) async {
      // FFmpeg forgets a cancel that comes before it has started.
      while (running) {
        await FFmpegKit.cancel(session.getSessionId())
            .catchError((Object _) {});
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    });
    try {
      await FFmpegKitConfig.ffmpegExecute(session);
    } finally {
      running = false;
      unlink();
    }
    return ReturnCode.isSuccess(await session.getReturnCode());
  }
}

/// Where a run writes; tests pass a temporary directory.
typedef TempDirectoryProvider = Future<Directory> Function();

/// Extracts embedded text subtitles with FFmpegKit on Android and macOS.
///
/// FFmpeg writes the lines from the window's start on into a temporary SRT
/// file. Dart tails that file, parses complete cues as they appear, and stops
/// FFmpeg at the first line past the window's end. A silence at the end is
/// read through to that line, which is then known as well: a run that stopped
/// before would leave the same video to be downloaded again by the next one.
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

  /// How far past its window a run goes on by itself while nobody speaks.
  static const Duration _longestSilence = Duration(minutes: 5);

  /// More than there is between two keyframes, from where FFmpeg reads on.
  static const Duration _seekSlack = Duration(minutes: 2);

  static int _runs = 0;

  /// Ends a run after 15 seconds without data. FFmpeg could also connect
  /// again by itself (`-reconnect`), but when the link to the film has run
  /// out by then, version 8.1.2 calls the missing rest of the film a success.
  static const List<String> _networkOptions = <String>[
    '-rw_timeout',
    '15000000',
  ];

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
        ..._networkOptions,
        '-probesize',
        '12000000',
        '-analyzeduration',
        '12000000',
        '-show_entries',
        'format=start_time,duration:stream=index,codec_type,codec_name'
            ':stream_tags=language,title,${_lineCounts.join(',')}'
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

  /// How many blocks a track has, as MKVToolNix writes it into the file.
  static const List<String> _lineCounts = <String>[
    'NUMBER_OF_FRAMES',
    'NUMBER_OF_FRAMES-eng',
  ];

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
          lines: _lineCounts
              .map((name) => int.tryParse(tags[name]?.toString() ?? ''))
              .nonNulls
              .firstOrNull,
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

  /// The FFmpeg arguments for the lines between [from] and [to]. With
  /// `-copyts` they keep the container's times, which begin at [startTime];
  /// `-ss` counts from there by itself, `-to` does not.
  ///
  /// `-to` has to be an output option: FFmpeg ignores `-t` before `-i` for a
  /// subtitle that is converted, and reads the whole file.
  static List<String> windowArguments({
    required String url,
    required int streamIndex,
    required Duration from,
    required Duration to,
    required Duration startTime,
    required String outputPath,
  }) =>
      <String>[
        '-hide_banner',
        '-loglevel',
        'error',
        '-nostdin',
        '-y',
        // Without it FFmpeg reports success after a connection it lost, and
        // the lines it never read would count as silence.
        '-xerror',
        ..._networkOptions,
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
        _seconds(startTime + to),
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
    final dir = Directory('${directory.path}/orvix-ai-v2-embedded');
    await dir.create(recursive: true);
    // Every run has its own file: one that was stopped deletes it late.
    final file = File('${dir.path}/w_${pid}_${_runs++}.srt');
    await _delete(file);

    final end = from + window;
    final bound = end + _longestSilence;
    final stop = CancelTokenSource(parent: cancel);
    var finished = false;
    var succeeded = false;
    final run = _runner
        .run(
          windowArguments(
            url: context.remoteObjectUrl,
            streamIndex: track.trackIndex,
            from: from,
            to: bound,
            startTime: probe.startTime,
            outputPath: file.path,
          ),
          stop.token,
        )
        .then((ok) => succeeded = ok, onError: (Object _) => succeeded = false)
        .whenComplete(() {
      finished = true;
      // A stopped run may still have written after the tail ended.
      if (stop.isCancelled) unawaited(_delete(file));
    });

    final parser = SrtStreamParser(rebase: probe.startTime);
    var offset = 0;
    // Lines come in the order they start, so everything before the last one
    // is known.
    var coveredTo = from;
    ExtractedChunk chunkOf(List<NormalizedCue> cues, {bool done = false}) {
      for (final cue in cues) {
        if (cue.start > coveredTo) coveredTo = cue.start;
      }
      if (done && coveredTo < bound) coveredTo = bound;
      return ExtractedChunk(
        cues: cues,
        coveredFrom: from,
        coveredTo: coveredTo,
        windowDone: done || coveredTo >= end,
        mediaDuration: probe.duration,
      );
    }

    try {
      while (true) {
        if (cancel.isCancelled) return;
        final done = finished;
        final bytes = await _readFrom(file, offset);
        if (bytes.isNotEmpty) {
          offset += bytes.length;
          final cues = parser.addBytes(bytes);
          if (cues.isNotEmpty) {
            // The seek failed, and it reads the video from the start.
            if (cues.first.start < from - _seekSlack) return;
            yield chunkOf(cues);
            if (coveredTo >= end) return;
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
      if (succeeded) {
        yield chunkOf(rest, done: true);
      } else if (rest.isNotEmpty) {
        yield chunkOf(rest);
      }
    } finally {
      stop.cancel('read');
      await _delete(file);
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
}
