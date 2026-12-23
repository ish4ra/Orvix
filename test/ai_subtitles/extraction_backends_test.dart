// AI Sinhala V2 Phase 4: progressive embedded subtitle extraction. The
// stream server is a MockClient and FFmpeg is a fake runner that writes the
// output file in steps; no native code or network is used.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orvix/ai_subtitles/acquire/extraction/extraction_backend.dart';
import 'package:orvix/ai_subtitles/acquire/extraction/ffmpegkit_tail_backend.dart';
import 'package:orvix/ai_subtitles/acquire/extraction/srt_stream_parser.dart';
import 'package:orvix/ai_subtitles/acquire/extraction/stream_server_backend.dart';
import 'package:orvix/ai_subtitles/acquire/media_context.dart';
import 'package:orvix/ai_subtitles/acquire/sources/embedded_progressive_source.dart';
import 'package:orvix/ai_subtitles/acquire/sources/transcript_source.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';

const String _hash = '0123456789abcdef0123456789abcdef01234567';

final MediaContext _p2p = MediaContext(
  mediaUrl: 'http://127.0.0.1:11470/$_hash/2',
  streamServerBaseUrl: 'http://127.0.0.1:11470',
  infoHash: _hash,
  fileIndex: 2,
  title: 'P2P',
);

final MediaContext _remote = MediaContext(
  mediaUrl: 'http://127.0.0.1:11470/proxy/?d=x',
  originalDebridUrl: 'https://debrid.example.invalid/f/video.mkv?t=secret',
  streamServerBaseUrl: 'http://127.0.0.1:11470',
  title: 'Remote',
);

String _ts(Duration d) {
  String two(int v) => v.toString().padLeft(2, '0');
  final ms = (d.inMilliseconds % 1000).toString().padLeft(3, '0');
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:'
      '${two(d.inSeconds % 60)},$ms';
}

String _srt(List<(Duration, Duration, String)> cues) {
  final out = StringBuffer();
  for (var i = 0; i < cues.length; i++) {
    out
      ..write('${i + 1}\r\n')
      ..write('${_ts(cues[i].$1)} --> ${_ts(cues[i].$2)}\r\n')
      ..write('${cues[i].$3}\r\n\r\n');
  }
  return out.toString();
}

List<(Duration, Duration, String)> _lines(int count,
        {Duration start = Duration.zero,
        Duration every = const Duration(seconds: 4)}) =>
    <(Duration, Duration, String)>[
      for (var i = 0; i < count; i++)
        (
          start + every * i,
          start + every * i + const Duration(seconds: 2),
          'Embedded line number $i — café'
        ),
    ];

void main() {
  group('SrtStreamParser', () {
    test('cues split across chunks, CRLF and UTF-8 split mid-character', () {
      final bytes = utf8.encode(_srt(_lines(5)));
      final parser = SrtStreamParser();
      final out = <NormalizedCue>[];
      // Feed in 7-byte pieces: splits timing lines, CRLF pairs and the
      // two-byte "é" and three-byte "—".
      for (var i = 0; i < bytes.length; i += 7) {
        out.addAll(parser.addBytes(
            bytes.sublist(i, i + 7 > bytes.length ? bytes.length : i + 7)));
      }
      out.addAll(parser.close());
      expect(out, hasLength(5));
      expect(out[3].text, 'Embedded line number 3 — café');
      expect(out[3].start, const Duration(seconds: 12));
    });

    test('a cue is held until its blank line arrives', () {
      final parser = SrtStreamParser();
      expect(parser.addText('1\n00:00:01,000 --> 00:00:02,000\nHello there\n'),
          isEmpty);
      final done = parser.addText('\n2\n00:00:03,000 --> 00:00:04,000\n');
      expect(done.single.text, 'Hello there');
      expect(parser.close(), isEmpty, reason: 'the second cue has no text');
    });

    test('rebases -copyts times by the container start', () {
      final parser =
          SrtStreamParser(rebase: const Duration(milliseconds: 1400));
      final cues =
          parser.addText('1\n00:00:11,400 --> 00:00:12,400\nRebased line\n\n');
      expect(cues.single.start, const Duration(seconds: 10));
      expect(cues.single.end, const Duration(seconds: 11));
    });
  });

  group('StreamServerBackend', () {
    test('probes the exact-file listing and builds the P2P route', () async {
      final backend = StreamServerBackend(
        clientFactory: () => MockClient((request) async {
          expect(request.url.path, '/subtitlesTracks');
          expect(request.url.queryParameters['subsUrl'], _p2p.mediaUrl);
          return http.Response(
              jsonEncode(<String, Object?>{
                'orvixExactFile': true,
                'result': <Object>[
                  <String, Object>{
                    'id': 5,
                    'label': 'Movie.en.srt',
                    'embedded': false,
                  },
                  <String, Object>{
                    'id': 1001,
                    'label': 'English SDH (eng)',
                    'embedded': true,
                  },
                  <String, Object>{
                    'id': 1000,
                    'label': 'Track 0 (fre)',
                    'embedded': true,
                  },
                ],
              }),
              200);
        }),
      );
      final probe = await backend.probeTracks(_p2p, CancelToken.none);
      expect(probe!.tracks.map((t) => t.trackIndex), <int>[1001, 1000]);
      expect(probe.tracks.first.language, 'eng');
      expect(probe.tracks.first.isSdh, isTrue);
      expect(probe.tracks.last.language, 'fre');
      final uri = backend.progressiveUri(_p2p, probe.tracks.first,
          from: const Duration(seconds: 61, milliseconds: 500),
          window: const Duration(seconds: 30));
      expect(uri.path, '/$_hash/2/embedded/1001/progressive.srt');
      expect(uri.queryParameters, <String, String>{
        'from': '61500',
        'durationMs': '30000',
      });
    });

    test('remote route carries the provider URL, not the proxy URL', () {
      final uri = StreamServerBackend().progressiveUri(
          _remote, const EmbeddedSubtitleTrack(trackIndex: 1002),
          from: Duration.zero, window: const Duration(seconds: 30));
      expect(uri.path, '/orvix/remote/embedded/1002/progressive.srt');
      expect(uri.queryParameters['videoUrl'], _remote.originalDebridUrl);
    });

    test('streams chunked SRT incrementally and rebases by the header',
        () async {
      final body = utf8.encode(_srt(
          _lines(6, start: const Duration(seconds: 101, milliseconds: 400))));
      final chunks = <List<int>>[
        body.sublist(0, 70),
        body.sublist(70, 160),
        body.sublist(160),
      ];
      final requested = <Uri>[];
      final backend = StreamServerBackend(
        clientFactory: () => MockClient.streaming((request, _) async {
          requested.add(request.url);
          return http.StreamedResponse(
            Stream<List<int>>.fromIterable(chunks),
            200,
            headers: <String, String>{
              'x-orvix-start-time-ms': '1400',
              'x-orvix-duration-ms': '5400000',
            },
          );
        }),
      );
      final out = await backend
          .extractWindow(_p2p, const EmbeddedSubtitleTrack(trackIndex: 1001),
              from: const Duration(seconds: 100),
              window: const Duration(seconds: 30),
              probe: const ProbedTracks(tracks: <EmbeddedSubtitleTrack>[]),
              cancel: CancelToken.none)
          .toList();
      expect(out.length, greaterThanOrEqualTo(2),
          reason: 'cues are delivered as chunks arrive');
      final cues = <NormalizedCue>[for (final c in out) ...c.cues];
      expect(cues, hasLength(6));
      expect(cues.first.start, const Duration(seconds: 100));
      expect(out.last.windowDone, isTrue);
      expect(out.last.coveredTo, const Duration(seconds: 130));
      expect(out.last.mediaDuration, const Duration(minutes: 90));
      expect(requested.single.queryParameters['from'], '100000');
    });

    test('a server without the route makes the backend unavailable', () async {
      final backend = StreamServerBackend(
        clientFactory: () =>
            MockClient((request) async => http.Response('nope', 404)),
      );
      expect(backend.isSupported(_p2p), isTrue);
      await expectLater(
        backend
            .extractWindow(_p2p, const EmbeddedSubtitleTrack(trackIndex: 1001),
                from: Duration.zero,
                window: const Duration(seconds: 30),
                probe: const ProbedTracks(tracks: <EmbeddedSubtitleTrack>[]),
                cancel: CancelToken.none)
            .toList(),
        throwsA(isA<ExtractionUnavailable>()),
      );
      expect(backend.isSupported(_p2p), isFalse);
    });

    test('cancelling closes the request and ends the stream', () async {
      final cancel = CancelTokenSource();
      final controller = StreamController<List<int>>();
      var closed = false;
      final backend = StreamServerBackend(
        clientFactory: () => _ClosingClient(
          MockClient.streaming((request, _) async =>
              http.StreamedResponse(controller.stream, 200)),
          onClose: () {
            closed = true;
            unawaited(controller.close());
          },
        ),
      );
      final got = <ExtractedChunk>[];
      final done = backend
          .extractWindow(_p2p, const EmbeddedSubtitleTrack(trackIndex: 1001),
              from: Duration.zero,
              window: const Duration(seconds: 30),
              probe: const ProbedTracks(tracks: <EmbeddedSubtitleTrack>[]),
              cancel: cancel.token)
          .listen(got.add)
          .asFuture<void>();
      controller.add(utf8.encode(_srt(_lines(2))));
      await Future<void>.delayed(Duration.zero);
      cancel.cancel('aligned');
      await done;
      expect(closed, isTrue);
      expect(got.every((c) => !c.windowDone), isTrue);
    });
  });

  group('FfmpegKitTailBackend', () {
    late Directory temp;
    setUp(() async {
      temp = await Directory.systemTemp.createTemp('orvix-ffmpeg-tail');
    });
    tearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    test('parses FFprobe JSON with start time, bitmap and forced tracks', () {
      final probe = FfmpegKitTailBackend.parseProbe(jsonEncode(<String, Object>{
        'format': <String, Object>{
          'start_time': '1.400000',
          'duration': '5400.5',
        },
        'streams': <Object>[
          <String, Object>{
            'index': 3,
            'codec_type': 'subtitle',
            'codec_name': 'hdmv_pgs_subtitle',
            'tags': <String, String>{'language': 'eng'},
          },
          <String, Object>{
            'index': 4,
            'codec_type': 'subtitle',
            'codec_name': 'subrip',
            'tags': <String, String>{'language': 'eng', 'title': 'Forced'},
            'disposition': <String, int>{'forced': 1},
          },
        ],
      }))!;
      expect(probe.startTime, const Duration(milliseconds: 1400));
      expect(probe.duration, const Duration(seconds: 5400, milliseconds: 500));
      expect(probe.tracks.first.isBitmap, isTrue);
      expect(probe.tracks.last.isForced, isTrue);
    });

    test('finds the tracks when FFmpeg complains about a damaged frame', () {
      // FFprobe 8.1.2 on a film with a damaged audio frame. FFmpegKit returns
      // the session's log, so the messages stand inside the JSON.
      final probe = FfmpegKitTailBackend.parseProbe('''
{
[ac3 @ 0x560fa0612b80] expacc 126 is out-of-range
[ac3 @ 0x560fa0612b80] error decoding the audio block
    "programs": [

    ],
    "stream_groups": [

    ],
    "streams": [
        {
            "index": 0,
            "codec_name": "ac3",
            "codec_type": "audio",
            "disposition": {
                "forced": 0,
                "hearing_impaired": 0
            },
            "tags": {

            }
        },
        {
            "index": 1,
            "codec_name": "subrip",
            "codec_type": "subtitle",
            "disposition": {
                "forced": 0,
                "hearing_impaired": 0
            },
            "tags": {
                "language": "eng",
                "title": "English [full]"
            }
        }
    ],
    "format": {
        "start_time": "0.000000",
        "duration": "60.000000"
    }
}
''');
      final track = probe!.tracks.single;
      expect((track.trackIndex, track.language, track.title),
          (1, 'eng', 'English [full]'));
      expect(probe.duration, const Duration(minutes: 1));
    });

    test('window arguments seek, bound, keep timestamps and flush', () {
      final args = FfmpegKitTailBackend.windowArguments(
        url: 'https://x.invalid/v.mkv',
        streamIndex: 4,
        from: const Duration(seconds: 90),
        window: const Duration(seconds: 30),
        startTime: const Duration(milliseconds: 1400),
        outputPath: '/tmp/o.srt',
      );
      String after(String flag) => args[args.indexOf(flag) + 1];
      expect(after('-ss'), '90.000');
      expect(args.indexOf('-ss'), lessThan(args.indexOf('-i')),
          reason: 'input seeking');
      expect(after('-to'), '121.400', reason: 'on the container clock');
      expect(args.indexOf('-to'), greaterThan(args.indexOf('-i')),
          reason: 'only an output option bounds a converted subtitle');
      expect(args, contains('-copyts'));
      expect(after('-map'), '0:4');
      expect(after('-c:s'), 'srt');
      expect(after('-flush_packets'), '1');
      expect(args.last, '/tmp/o.srt');
    });

    test('tails the growing output file and deletes it afterwards', () async {
      final runner = _SteppedRunner();
      final backend = FfmpegKitTailBackend(
        runner: runner,
        tempDirectory: () async => temp,
        platformSupported: () => true,
        pollInterval: const Duration(milliseconds: 5),
      );
      final text = _srt(_lines(4, start: const Duration(seconds: 61)));
      final cut = text.indexOf('3\r\n');
      final got = <ExtractedChunk>[];
      final done = backend
          .extractWindow(_remote, const EmbeddedSubtitleTrack(trackIndex: 4),
              from: const Duration(seconds: 60),
              window: const Duration(seconds: 30),
              probe: const ProbedTracks(
                  tracks: <EmbeddedSubtitleTrack>[],
                  startTime: Duration(seconds: 1)),
              cancel: CancelToken.none)
          .listen(got.add)
          .asFuture<void>();
      await runner.started;
      expect(runner.arguments,
          contains('https://debrid.example.invalid/f/video.mkv?t=secret'));
      await runner.write(text.substring(0, cut));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(got.expand((c) => c.cues), hasLength(2),
          reason: 'cues appear while FFmpeg is still running');
      expect(got.first.cues.first.start, const Duration(seconds: 60),
          reason: 'rebased by the 1 s container start');
      await runner.write(text.substring(cut));
      runner.finish(true);
      await done;
      expect(got.expand((c) => c.cues), hasLength(4));
      expect(got.last.windowDone, isTrue);
      expect(got.last.coveredTo, const Duration(seconds: 90));
      expect(File(runner.outputPath!).existsSync(), isFalse);
    });

    test('cancelling stops tailing and deletes the temp file', () async {
      final runner = _SteppedRunner();
      final backend = FfmpegKitTailBackend(
        runner: runner,
        tempDirectory: () async => temp,
        platformSupported: () => true,
        pollInterval: const Duration(milliseconds: 5),
      );
      final cancel = CancelTokenSource();
      final done = backend
          .extractWindow(_remote, const EmbeddedSubtitleTrack(trackIndex: 4),
              from: Duration.zero,
              window: const Duration(seconds: 30),
              probe: const ProbedTracks(tracks: <EmbeddedSubtitleTrack>[]),
              cancel: cancel.token)
          .toList();
      await runner.started;
      await runner.write(_srt(_lines(1)));
      cancel.cancel('aligned');
      await done;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(File(runner.outputPath!).existsSync(), isFalse);
      // The bounded run ends later and writes more: deleted again.
      await runner.write(_srt(_lines(3)));
      runner.finish(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(File(runner.outputPath!).existsSync(), isFalse);
    });

    test('not supported on iOS or other unsupported platforms', () {
      final backend = FfmpegKitTailBackend(platformSupported: () => false);
      expect(backend.isSupported(_remote), isFalse);
    });
  });

  group('EmbeddedProgressiveSource', () {
    test('chooses the plain English text track over forced and others', () {
      const tracks = <EmbeddedSubtitleTrack>[
        EmbeddedSubtitleTrack(trackIndex: 2, language: 'fre', codec: 'subrip'),
        EmbeddedSubtitleTrack(
            trackIndex: 3, language: 'eng', codec: 'subrip', isForced: true),
        EmbeddedSubtitleTrack(
            trackIndex: 4, language: 'eng', codec: 'hdmv_pgs_subtitle'),
        EmbeddedSubtitleTrack(
            trackIndex: 5, language: 'eng', codec: 'ass', isSdh: true),
        EmbeddedSubtitleTrack(trackIndex: 6, language: 'eng', codec: 'subrip'),
      ];
      expect(EmbeddedProgressiveSource.chooseTrack(tracks)!.trackIndex, 6);
      expect(
          EmbeddedProgressiveSource.chooseTrack(const <EmbeddedSubtitleTrack>[
            EmbeddedSubtitleTrack(trackIndex: 1, language: 'und', codec: 'ass'),
          ])!
              .trackIndex,
          1,
          reason: 'an unlabeled generic track is the last resort');
      expect(
          EmbeddedProgressiveSource.chooseTrack(const <EmbeddedSubtitleTrack>[
            EmbeddedSubtitleTrack(trackIndex: 1, language: 'spa', codec: 'ass'),
          ]),
          isNull);
    });

    test('streams exact cue chunks and stops at the 90 s lookahead cap',
        () async {
      var playhead = Duration.zero;
      final backend = _FakeBackend(cuesEvery: const Duration(seconds: 5));
      final waits = <Duration>[];
      final cancel = CancelTokenSource();
      final source = EmbeddedProgressiveSource(
        backends: <ProgressiveExtractionBackend>[backend],
        playhead: () => playhead,
        delay: (d, token) async {
          waits.add(d);
          if (waits.length >= 3) cancel.cancel('test over');
        },
        isIos: () => false,
      );
      final updates = await source.open(_remote, cancel.token).toList();
      final chunks = updates.whereType<CueChunk>().toList();
      expect(chunks, isNotEmpty);
      expect(chunks.first.identity.timingTrust, TimingTrust.exact);
      expect(backend.windows.map((w) => (w.$1.inSeconds, w.$2.inSeconds)),
          <(int, int)>[(0, 30), (30, 30), (60, 30)]);
      expect(source.coverage.ranges.single,
          (Duration.zero, const Duration(seconds: 90)));
      expect(waits, isNotEmpty, reason: 'idle while 90 s ahead');
      final allCues = chunks.expand((c) => c.cues).toList();
      expect(
          allCues.every((c) => c.start < const Duration(seconds: 90)), isTrue);
    });

    test('resumes as the playhead advances and restarts after a seek',
        () async {
      var playhead = Duration.zero;
      final backend = _FakeBackend(cuesEvery: const Duration(seconds: 5));
      final cancel = CancelTokenSource();
      var polls = 0;
      final source = EmbeddedProgressiveSource(
        backends: <ProgressiveExtractionBackend>[backend],
        playhead: () => playhead,
        delay: (d, token) async {
          polls++;
          if (polls == 1) playhead = const Duration(seconds: 30);
          if (polls == 2) playhead = const Duration(minutes: 30);
          if (polls >= 3) cancel.cancel('test over');
        },
        isIos: () => false,
      );
      await source.open(_remote, cancel.token).toList();
      final starts = backend.windows.map((w) => w.$1).toList();
      expect(starts.take(4).toList(), <Duration>[
        Duration.zero,
        const Duration(seconds: 30),
        const Duration(seconds: 60),
        const Duration(seconds: 90),
      ]);
      expect(starts[4], const Duration(minutes: 29, seconds: 57),
          reason: 'restart 3 s before the new, uncovered playhead');
      expect(source.coverage.covers(const Duration(minutes: 30)), isTrue);
    });

    test('playing on reads whole windows, not one a second', () async {
      var seconds = 0;
      final backend = _FakeBackend();
      final cancel = CancelTokenSource();
      final source = EmbeddedProgressiveSource(
        backends: <ProgressiveExtractionBackend>[backend],
        playhead: () => Duration(seconds: seconds),
        delay: (d, token) async {
          // Every idle poll is a second of playback; stop after ten minutes.
          if (++seconds == 600) cancel.cancel('test over');
        },
        isIos: () => false,
      );
      await source.open(_remote, cancel.token).toList();
      expect(backend.windows.length, lessThanOrEqualTo(690 ~/ 30));
      expect(backend.windows.map((w) => w.$2).toSet(),
          {const Duration(seconds: 30)});
      // It never falls behind by more than one window.
      expect(source.coverage.covers(const Duration(seconds: 600 + 59)), isTrue);
    });

    test('a bitmap-only English track is reported, not extracted', () async {
      final backend = _FakeBackend(tracks: const <EmbeddedSubtitleTrack>[
        EmbeddedSubtitleTrack(
            trackIndex: 3, language: 'eng', codec: 'hdmv_pgs_subtitle'),
      ]);
      final source = EmbeddedProgressiveSource(
        backends: <ProgressiveExtractionBackend>[backend],
        playhead: () => Duration.zero,
        isIos: () => false,
      );
      final updates = await source.open(_remote, CancelToken.none).toList();
      final bitmap = updates.single as BitmapTrackDetected;
      expect(bitmap.codec, 'hdmv_pgs_subtitle');
      expect(backend.windows, isEmpty);
    });

    test('falls through to the next backend', () async {
      final missing = _FakeBackend(probeResult: false);
      final unavailable = _FakeBackend(unavailable: true);
      final working = _FakeBackend(
          cuesEvery: const Duration(seconds: 5),
          duration: const Duration(seconds: 40));
      final source = EmbeddedProgressiveSource(
        backends: <ProgressiveExtractionBackend>[missing, unavailable, working],
        playhead: () => const Duration(seconds: 20),
        isIos: () => false,
      );
      final updates = await source.open(_remote, CancelToken.none).toList();
      expect(source.activeBackend, same(working));
      expect(updates.whereType<CueChunk>().last.isFinal, isTrue);
    });

    test('iOS (including Legacy iOS) uses external text subtitles only',
        () async {
      final backend = _FakeBackend();
      final source = EmbeddedProgressiveSource(
        backends: <ProgressiveExtractionBackend>[backend],
        playhead: () => Duration.zero,
        isIos: () => true,
      );
      expect(source.appliesTo(_remote), isFalse);
      final update =
          (await source.open(_remote, CancelToken.none).toList()).single;
      expect((update as SourceFailed).notFound, isTrue);
      expect(backend.probes, 0);
    });
  });
}

class _ClosingClient extends http.BaseClient {
  _ClosingClient(this._inner, {required this.onClose});

  final http.Client _inner;
  final void Function() onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() {
    onClose();
    _inner.close();
  }
}

/// An FFmpeg run the test drives: it writes the output file when told.
class _SteppedRunner implements FfmpegRunner {
  final Completer<void> _started = Completer<void>();
  final Completer<bool> _result = Completer<bool>();
  List<String>? arguments;
  String? outputPath;

  Future<void> get started => _started.future;

  Future<void> write(String text) =>
      File(outputPath!).writeAsString(text, mode: FileMode.append, flush: true);

  void finish(bool ok) => _result.complete(ok);

  @override
  Future<String?> probe(List<String> arguments) async => null;

  @override
  Future<bool> run(List<String> arguments) {
    this.arguments = arguments;
    outputPath = arguments.last;
    _started.complete();
    return _result.future;
  }
}

/// A backend that serves synthetic cues for whatever window is asked.
class _FakeBackend implements ProgressiveExtractionBackend {
  _FakeBackend({
    this.tracks = const <EmbeddedSubtitleTrack>[
      EmbeddedSubtitleTrack(trackIndex: 7, language: 'eng', codec: 'subrip'),
    ],
    this.cuesEvery = const Duration(seconds: 5),
    this.probeResult = true,
    this.unavailable = false,
    this.duration,
  });

  final List<EmbeddedSubtitleTrack> tracks;
  final Duration cuesEvery;
  final bool probeResult;
  final bool unavailable;
  final Duration? duration;
  final List<(Duration, Duration)> windows = <(Duration, Duration)>[];
  int probes = 0;

  @override
  String get id => 'fake';

  @override
  bool isSupported(MediaContext context) => true;

  @override
  Future<ProbedTracks?> probeTracks(
      MediaContext context, CancelToken cancel) async {
    probes++;
    return probeResult
        ? ProbedTracks(tracks: tracks, duration: duration)
        : null;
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
    windows.add((from, window));
    if (unavailable) throw const ExtractionUnavailable('gone');
    final cues = <NormalizedCue>[];
    var t = Duration(
        microseconds: (from.inMicroseconds / cuesEvery.inMicroseconds).ceil() *
            cuesEvery.inMicroseconds);
    while (t < from + window) {
      cues.add(NormalizedCue(
        start: t,
        end: t + const Duration(seconds: 2),
        lines: <CueLine>[CueLine('Fake cue at ${t.inSeconds} seconds')],
      ));
      t += cuesEvery;
    }
    yield ExtractedChunk(
      cues: cues,
      coveredFrom: from,
      coveredTo: from + window,
      windowDone: true,
      mediaDuration: duration,
    );
  }
}
