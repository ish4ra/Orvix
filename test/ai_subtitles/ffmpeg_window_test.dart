// The embedded subtitle windows, run by a real FFmpeg against a real HTTP
// server. A fake runner cannot show what the arguments do: `-t` before `-i`
// looked right and was ignored, so the first "30 second" window read the
// whole film, next to the player that was streaming it.
//
// Skipped where FFmpeg is not installed. ORVIX_TEST_FFMPEG names another one.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/acquire/extraction/ffmpegkit_tail_backend.dart';
import 'package:orvix/ai_subtitles/acquire/media_context.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';

import '../support/local_ai_hosts.dart';

final String _ffmpeg = Platform.environment['ORVIX_TEST_FFMPEG'] ?? 'ffmpeg';
final String _ffprobe =
    _ffmpeg.replaceFirst(RegExp(r'ffmpeg(?=(\.exe)?$)'), 'ffprobe');

bool _installed(String program) {
  try {
    return Process.runSync(program, const ['-version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

class _RealFfmpeg implements FfmpegRunner {
  @override
  Future<String?> probe(List<String> arguments) async {
    final result = await Process.run(_ffprobe, arguments);
    return result.exitCode == 0 ? '${result.stdout}' : null;
  }

  @override
  Future<bool> run(List<String> arguments, CancelToken cancel) async {
    final process = await Process.start(_ffmpeg, arguments);
    final stopListening = cancel.onCancel((_) => process.kill());
    process.stdout.drain<void>().ignore();
    process.stderr.drain<void>().ignore();
    final code = await process.exitCode;
    stopListening();
    return code == 0;
  }
}

/// Serves [file] in ranges, as a debrid server does, and counts the bytes.
class _VideoHost {
  _VideoHost(this._server, this.file) {
    _server.listen((request) async {
      final size = await file.length();
      final range = RegExp(r'bytes=(\d+)-')
          .firstMatch(request.headers.value('range') ?? '');
      final from = int.parse(range?[1] ?? '0');
      final ends = endsAfter;
      if (ends != null && sent >= ends) {
        request.response.statusCode = 403;
        await request.response.close();
        return;
      }
      final response = request.response
        ..statusCode = range == null ? 200 : 206
        ..contentLength = size - from
        ..headers.set('accept-ranges', 'bytes')
        ..headers.set('content-range', 'bytes $from-${size - 1}/$size');
      try {
        final socket = await response.detachSocket();
        try {
          await for (final bytes in file.openRead(from)) {
            socket.add(bytes);
            await socket.flush();
            sent += bytes.length;
            if (ends != null && sent >= ends) break;
            // About 80 times as fast as the film plays.
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
        } finally {
          socket.destroy();
        }
      } on Exception {
        // FFmpeg had enough and hung up.
      }
    });
  }

  final HttpServer _server;
  final File file;
  int sent = 0;

  /// The server hangs up after this many bytes, and the link to the film
  /// has run out.
  int? endsAfter;

  MediaContext get media => MediaContext(
        mediaUrl: 'http://127.0.0.1:${_server.port}/film.mkv',
        title: 'Film',
      );
}

void main() {
  final skip = _installed(_ffmpeg) && _installed(_ffprobe)
      ? null
      : 'FFmpeg is not installed';

  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('orvix_ff'));
  tearDown(() => temp.delete(recursive: true));

  /// Ten minutes of sound with a line every three seconds.
  Future<_VideoHost> film({required int startAt}) async {
    final subtitles = File('${temp.path}/en.srt');
    await subtitles.writeAsString(englishSrt(cues: 200));
    final file = File('${temp.path}/film.mkv');
    final made = await Process.run(_ffmpeg, [
      ...['-v', 'error', '-f', 'lavfi', '-i', 'anoisesrc=d=600:r=24000'],
      ...['-i', subtitles.path, '-map', '0:a', '-map', '1:s'],
      ...['-metadata:s:s:0', 'language=eng', '-c:a', 'pcm_s16le'],
      ...['-c:s', 'srt', '-output_ts_offset', '$startAt', file.path],
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    return _VideoHost(server, file);
  }

  for (final startAt in [0, 100]) {
    test('a window reads its part of a film that starts at $startAt s',
        () async {
      final host = await film(startAt: startAt);
      final size = await host.file.length();
      final backend = FfmpegKitTailBackend(
        runner: _RealFfmpeg(),
        tempDirectory: () async => temp,
        platformSupported: () => true,
      );
      final probe = (await backend.probeTracks(host.media, CancelToken.none))!;
      expect(probe.startTime, Duration(seconds: startAt));

      for (final from in [Duration.zero, const Duration(minutes: 5)]) {
        host.sent = 0;
        final chunks = await backend
            .extractWindow(host.media, probe.tracks.single,
                from: from,
                window: const Duration(seconds: 30),
                probe: probe,
                cancel: CancelToken.none)
            .toList();
        expect(chunks.last.windowDone, isTrue);
        final cues = <NormalizedCue>[for (final c in chunks) ...c.cues];
        // On to the first line past the window, and what else FFmpeg read
        // before it was stopped.
        expect(cues.length, inInclusiveRange(11, 40), reason: 'from $from');
        expect(chunks.last.coveredTo,
            greaterThanOrEqualTo(from + const Duration(seconds: 30)));
        expect(host.sent, lessThan(size ~/ 3), reason: 'of $size bytes');
      }
    }, skip: skip);
  }

  // FFmpeg 8 calls that a success, unless it is told not to.
  test('a part of the film that never arrived does not count as silence',
      () async {
    final host = await film(startAt: 0);
    final size = await host.file.length();
    final backend = FfmpegKitTailBackend(
      runner: _RealFfmpeg(),
      tempDirectory: () async => temp,
      platformSupported: () => true,
    );
    final probe = (await backend.probeTracks(host.media, CancelToken.none))!;
    // Two of the ten minutes arrive.
    host
      ..sent = 0
      ..endsAfter = size ~/ 5;
    final chunks = await backend
        .extractWindow(host.media, probe.tracks.single,
            from: Duration.zero,
            window: const Duration(minutes: 9),
            probe: probe,
            cancel: CancelToken.none)
        .toList();
    expect(chunks.any((chunk) => chunk.windowDone), isFalse);
    for (final chunk in chunks) {
      expect(chunk.coveredTo, lessThan(const Duration(minutes: 3)));
    }
  }, skip: skip);
}
