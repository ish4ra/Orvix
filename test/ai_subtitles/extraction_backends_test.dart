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

import 'fakes/film_night.dart';
import 'fakes/manual_time_source.dart';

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
            'tags': <String, String>{
              'language': 'eng',
              'title': 'Forced',
              'NUMBER_OF_FRAMES': '14',
            },
            'disposition': <String, int>{'forced': 1},
          },
        ],
      }))!;
      expect(probe.startTime, const Duration(milliseconds: 1400));
      expect(probe.duration, const Duration(seconds: 5400, milliseconds: 500));
      expect(probe.tracks.first.isBitmap, isTrue);
      expect(probe.tracks.first.lines, isNull);
      expect(probe.tracks.last.isForced, isTrue);
      expect(probe.tracks.last.lines, 14);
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
        to: const Duration(seconds: 120),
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
      expect(int.parse(after('-rw_timeout')), lessThanOrEqualTo(15000000));
      expect(args.indexOf('-rw_timeout'), lessThan(args.indexOf('-i')));
      // FFmpeg 8.1.2 ends with success after a connection it lost. Up to half
      // a minute of lines would count as read and never appear. See
      // ffmpeg_window_test.dart, which runs a real one.
      expect(args, contains('-xerror'));
      expect(args, isNot(contains('-reconnect')));
    });

    /// Starts a window of 30 seconds from 1:00 on; the container starts at
    /// one second.
    (List<ExtractedChunk>, Future<void>) window(
      _SteppedRunner runner, {
      CancelToken? cancel,
    }) {
      final backend = FfmpegKitTailBackend(
        runner: runner,
        tempDirectory: () async => temp,
        platformSupported: () => true,
        pollInterval: const Duration(milliseconds: 5),
      );
      final got = <ExtractedChunk>[];
      final done = backend
          .extractWindow(_remote, const EmbeddedSubtitleTrack(trackIndex: 4),
              from: const Duration(seconds: 60),
              window: const Duration(seconds: 30),
              probe: const ProbedTracks(
                  tracks: <EmbeddedSubtitleTrack>[],
                  startTime: Duration(seconds: 1)),
              cancel: cancel ?? CancelToken.none)
          .listen(got.add)
          .asFuture<void>();
      return (got, done);
    }

    test('tails the growing output file and deletes it afterwards', () async {
      final runner = _SteppedRunner();
      final (got, done) = window(runner);
      final text = _srt(_lines(4, start: const Duration(seconds: 61)));
      final cut = text.indexOf('3\r\n');
      await runner.started;
      expect(runner.arguments,
          contains('https://debrid.example.invalid/f/video.mkv?t=secret'));
      await runner.write(text.substring(0, cut));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(got.expand((c) => c.cues), hasLength(2),
          reason: 'cues appear while FFmpeg is still running');
      expect(got.first.cues.first.start, const Duration(seconds: 60),
          reason: 'rebased by the 1 s container start');
      expect(got.last.coveredTo, const Duration(seconds: 64),
          reason: 'what comes after the last line is not known yet');
      await runner.write(text.substring(cut));
      runner.finish(true);
      await done;
      expect(got.expand((c) => c.cues), hasLength(4));
      expect(got.last.windowDone, isTrue);
      // It was read as far as FFmpeg was told to go, or to the end.
      expect(got.last.coveredTo, const Duration(minutes: 6, seconds: 30));
      expect(File(runner.outputPath!).existsSync(), isFalse);
    });

    test('FFmpeg is stopped at the first line past the window', () async {
      final runner = _SteppedRunner();
      final (got, done) = window(runner);
      await runner.started;
      // Nobody speaks from 1:04 to 2:20. To stop at the end of the window
      // would leave the same minute of video to the next run.
      await runner.write(_srt(<(Duration, Duration, String)>[
        ..._lines(2, start: const Duration(seconds: 61)),
        ..._lines(1, start: const Duration(seconds: 141)),
      ]));
      await done;
      expect(runner.cancel!.isCancelled, isTrue);
      expect(got.expand((c) => c.cues), hasLength(3));
      expect(got.last.windowDone, isTrue);
      expect(got.last.coveredTo, const Duration(seconds: 140));
      runner.finish(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(File(runner.outputPath!).existsSync(), isFalse);
    });

    test('a run that broke off covers only what it read', () async {
      final runner = _SteppedRunner();
      final (got, done) = window(runner);
      await runner.started;
      await runner.write(_srt(_lines(2, start: const Duration(seconds: 61))));
      runner.finish(false);
      await done;
      expect(got.expand((c) => c.cues), hasLength(2));
      expect(got.any((chunk) => chunk.windowDone), isFalse);
      expect(got.last.coveredTo, const Duration(seconds: 64));
    });

    test('a server that starts over at the beginning is not used', () async {
      final backend = FfmpegKitTailBackend(
        runner: _WritingRunner(_srt(_lines(3))),
        tempDirectory: () async => temp,
        platformSupported: () => true,
        pollInterval: const Duration(milliseconds: 5),
      );
      final got = await backend
          .extractWindow(_remote, const EmbeddedSubtitleTrack(trackIndex: 4),
              from: const Duration(minutes: 30),
              window: const Duration(seconds: 30),
              probe: const ProbedTracks(tracks: <EmbeddedSubtitleTrack>[]),
              cancel: CancelToken.none)
          .toList();
      expect(got, isEmpty);
    });

    test('cancelling stops FFmpeg and deletes the temp file', () async {
      final runner = _SteppedRunner();
      final cancel = CancelTokenSource();
      final (_, done) = window(runner, cancel: cancel.token);
      await runner.started;
      await runner.write(_srt(_lines(1, start: const Duration(seconds: 61))));
      cancel.cancel('aligned');
      await done;
      expect(runner.cancel!.isCancelled, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(File(runner.outputPath!).existsSync(), isFalse);
      // It needs a moment to stop and writes more: deleted again.
      await runner.write(_srt(_lines(3)));
      runner.finish(false);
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

    test('never takes a few lines, or other lines, for the whole film', () {
      EmbeddedSubtitleTrack english(int index,
              {String title = 'English', int? lines, bool isForced = false}) =>
          EmbeddedSubtitleTrack(
              trackIndex: index,
              language: 'eng',
              codec: 'subrip',
              title: title,
              isForced: isForced,
              lines: lines);
      const pictures = EmbeddedSubtitleTrack(
          trackIndex: 9,
          language: 'eng',
          codec: 'hdmv_pgs_subtitle',
          lines: 2400);
      int? choose(List<EmbeddedSubtitleTrack> tracks) =>
          EmbeddedProgressiveSource.chooseTrack(tracks,
                  duration: const Duration(minutes: 120))
              ?.trackIndex;

      for (final title in <String>[
        'English (Forced)',
        'English Commentary',
        'English - Signs & Songs',
        'English for foreign parts',
      ]) {
        expect(choose([english(1, title: title), pictures]), isNull,
            reason: '$title: online subtitles have all of the lines');
      }
      expect(choose([english(1, title: 'English Full + Signs')]), 1);

      // Nothing but the number of lines tells these from a whole track.
      expect(choose([english(1, lines: 14), pictures]), isNull);
      expect(choose([english(1, lines: 14)]), isNull);
      expect(
        choose([
          english(1, lines: 14),
          english(2, title: 'English SDH', lines: 1350),
        ]),
        2,
      );
      // And these are whole, whatever they are called.
      expect(choose([english(1, lines: 1200, isForced: true)]), 1);
      expect(choose([english(1, title: 'Forced', lines: 1200)]), 1);
      const songs = EmbeddedSubtitleTrack(
          trackIndex: 3, language: 'jpn', codec: 'ass', lines: 9000);
      expect(choose([songs, english(1, lines: 900)]), 1);
      // A quiet film.
      expect(choose([english(1, lines: 200)]), 1);
    });

    test('streams exact cue chunks and stays within the lookahead', () async {
      final backend = _FakeBackend(cuesEvery: const Duration(seconds: 5));
      final watch = _Watching(backend);
      await watch.pass(const Duration(seconds: 30));
      final chunks = watch.updates.cast<CueChunk>();
      expect(chunks.first.identity.timingTrust, TimingTrust.exact);
      expect(backend.windows, <(int, int)>[(0, 30), (30, 60), (60, 90)]);
      expect(watch.source.coverage.ranges.single,
          (Duration.zero, const Duration(seconds: 90)));
      expect(watch.lines.every((cue) => cue.start.inSeconds < 90), isTrue);
      await watch.stop();
    });

    test('goes on as the playhead advances and starts over after a seek',
        () async {
      final backend = _FakeBackend();
      final watch = _Watching(backend, isPlaying: true);
      await watch.pass(const Duration(seconds: 61));
      expect(backend.windows.first, (0, 30));
      expect(watch.source.coverage.ranges, hasLength(1));
      expect(
          watch.source.coverage.ranges.single.$2, greaterThan(watch.playhead));
      backend.windows.clear();
      watch.playhead = const Duration(minutes: 30);
      await watch.pass(const Duration(seconds: 2));
      // Three seconds before the new playhead, for the line on screen.
      expect(backend.windows.first.$1, inInclusiveRange(1797, 1798));
      expect(watch.source.coverage.covers(const Duration(minutes: 30)), isTrue);
      await watch.stop();
    });

    test('playing on reads whole windows, not one a second', () async {
      final backend = _FakeBackend();
      final watch = _Watching(backend, isPlaying: true);
      await watch.pass(const Duration(minutes: 10));
      expect(backend.windows.length, lessThanOrEqualTo(900 ~/ 30));
      expect(backend.windows.every((w) => w.$2 - w.$1 >= 30), isTrue);
      // The longer the title is watched, the more is in hand.
      expect(watch.source.coverage.covers(const Duration(minutes: 13)), isTrue);
      expect(
          watch.source.coverage.covers(const Duration(minutes: 16)), isFalse);
      await watch.stop();
    });

    test('a video that is read slower than it plays: the lines after next',
        () async {
      // 30 s of film take 60 s.
      final backend = _FakeBackend(speed: 0.5);
      final watch = _Watching(backend, isPlaying: true);
      await watch.pass(const Duration(minutes: 10));
      // It does not run after the film; each run ends before it is needed.
      for (final (from, _) in backend.windows.skip(2)) {
        final started = backend.startedAt[from]!;
        expect(from, greaterThan(started.inSeconds + 30));
      }
      await watch.stop();
    });

    test('a jump ends a run that would not get there', () async {
      final backend = _FakeBackend(speed: 2);
      final watch = _Watching(backend, isPlaying: true);
      await watch.pass(const Duration(seconds: 10));
      expect(backend.windows, <(int, int)>[(0, 30)]);
      watch.playhead = const Duration(minutes: 30);
      await watch.pass(const Duration(seconds: 3));
      expect(backend.windows.last.$1, inInclusiveRange(1797, 1799));
      expect(backend.cancelled, 1);
      // What was read before the jump is not lost.
      expect(watch.source.coverage.covers(const Duration(seconds: 5)), isTrue);
      await watch.stop();
    });

    test('a run that is merely overtaken goes on', () async {
      final backend = _FakeBackend(speed: 0.5);
      final watch = _Watching(backend, isPlaying: true);
      await watch.pass(const Duration(seconds: 59));
      expect(backend.windows, <(int, int)>[(0, 30)]);
      expect(backend.cancelled, 0);
      await watch.stop();
    });

    test('reads on after the connection was lost', () async {
      final backend = _FakeBackend();
      final watch = _Watching(backend, isPlaying: true);
      await watch.pass(const Duration(seconds: 10));
      final known = watch.source.coverage.ranges.single.$2;
      backend
        ..windows.clear()
        ..breaksOff = true;
      await watch.pass(const Duration(minutes: 3));
      // Nothing that was not read counts as read.
      expect(watch.source.coverage.ranges.single.$2, known);
      expect(watch.updates.whereType<SourceFailed>(), isNotEmpty);
      // The pauses grow: this is not a hundred requests.
      expect(backend.windows.length, inInclusiveRange(5, 15));
      backend.breaksOff = false;
      await watch.pass(const Duration(seconds: 20));
      expect(watch.source.coverage.covers(watch.playhead), isTrue);
      await watch.stop();
    });

    test('a place that cannot be read does not hold up the rest', () async {
      final backend = _FakeBackend(damagedAt: const Duration(seconds: 40));
      final watch = _Watching(backend, isPlaying: true);
      await watch.pass(const Duration(seconds: 40));
      final coverage = watch.source.coverage;
      expect(coverage.covers(const Duration(seconds: 34)), isTrue);
      expect(coverage.covers(const Duration(seconds: 41)), isFalse);
      expect(coverage.covers(const Duration(seconds: 75)), isTrue);
      await watch.stop();
    });

    test('a backend that reads the lines alone gets the whole track at once',
        () async {
      final backend = _FakeBackend(
          duration: const Duration(hours: 1), readsOnlySubtitles: true);
      final watch = _Watching(backend, from: const Duration(minutes: 40));
      await watch.pass(const Duration(seconds: 5));
      // First to the end, then the part before the playhead.
      expect(backend.windows.first.$1, 40 * 60 - 3);
      final last = watch.updates.last as CueChunk;
      expect(last.isFinal, isTrue);
      expect(last.coveredTo, const Duration(hours: 1));
      expect(
          watch.updates
              .cast<CueChunk>()
              .every((chunk) => chunk.wholeTrackIsComing),
          isTrue);
      expect(watch.isDone, isTrue);
    });

    test('the end of a film that was resumed is not the whole track', () async {
      final backend = _FakeBackend(duration: const Duration(minutes: 10));
      final watch =
          _Watching(backend, from: const Duration(minutes: 9), isPlaying: true);
      await watch.pass(const Duration(minutes: 2));
      expect(
          watch.source.coverage.covers(const Duration(seconds: 599)), isTrue);
      expect(watch.updates.cast<CueChunk>().any((chunk) => chunk.isFinal),
          isFalse);
      expect(watch.isDone, isFalse, reason: 'the viewer may go back');
      await watch.stop();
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
      final silent = _FakeBackend()..breaksOff = true;
      final working = _FakeBackend(duration: const Duration(seconds: 40));
      final watch = _Watching(missing,
          others: <ProgressiveExtractionBackend>[unavailable, silent, working]);
      await watch.pass(const Duration(seconds: 20));
      expect(watch.source.activeBackend, same(working));
      expect(silent.windows, hasLength(3), reason: 'three tries, then no more');
      expect((watch.updates.last as CueChunk).isFinal, isTrue);
      expect(watch.isDone, isTrue);
    });

    test('goes to the next backend in the middle of a film', () async {
      final first = _FakeBackend(
          duration: const Duration(hours: 1), readsOnlySubtitles: true)
        ..speed = 60;
      final second = _FakeBackend(duration: const Duration(hours: 1));
      final watch = _Watching(first,
          others: <ProgressiveExtractionBackend>[second], isPlaying: true);
      await watch.pass(const Duration(seconds: 10));
      expect(second.probes, 0);
      final known = watch.source.coverage.ranges.single.$2;
      first.unavailable = true;
      await watch.pass(const Duration(minutes: 20));
      expect(watch.source.activeBackend, same(second));
      expect(watch.source.coverage.ranges.single.$2, greaterThan(known));
      await watch.stop();
    });

    test('asks again when no backend could open the video', () async {
      final backend = _FakeBackend(probeResult: false);
      final watch = _Watching(backend);
      await watch.pass(const Duration(seconds: 5));
      expect(backend.probes, 1);
      expect(watch.updates, isEmpty);
      await watch.pass(const Duration(seconds: 6));
      expect(backend.probes, 2);
      expect((watch.updates.single as SourceFailed).notFound, isTrue);
      expect(watch.isDone, isFalse, reason: 'nobody waits for it, but');
      await watch.pass(const Duration(minutes: 1));
      expect(backend.probes, 3);
      await watch.pass(const Duration(minutes: 5));
      expect(backend.probes, 4);
      expect(watch.updates, hasLength(1));
      expect(watch.isDone, isTrue);
    });

    test('a server that was too busy at the start still gives the lines',
        () async {
      final backend = _FakeBackend(probeResult: false);
      final watch = _Watching(backend);
      await watch.pass(const Duration(seconds: 30));
      expect(watch.updates.single, isA<SourceFailed>());
      backend.probeResult = true;
      await watch.pass(const Duration(minutes: 1));
      expect(watch.updates.last, isA<CueChunk>());
      expect(watch.lines, isNotEmpty);
      await watch.stop();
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

  /// Fires when the backend wants FFmpeg to stop.
  CancelToken? cancel;

  @override
  Future<String?> probe(List<String> arguments) async => null;

  @override
  Future<bool> run(List<String> arguments, CancelToken cancel) {
    this.arguments = arguments;
    this.cancel = cancel;
    outputPath = arguments.last;
    _started.complete();
    return _result.future;
  }
}

/// An FFmpeg run that writes [text] at once and is done.
class _WritingRunner implements FfmpegRunner {
  _WritingRunner(this.text);

  final String text;

  @override
  Future<String?> probe(List<String> arguments) async => null;

  @override
  Future<bool> run(List<String> arguments, CancelToken cancel) async {
    await File(arguments.last).writeAsString(text, flush: true);
    return true;
  }
}

/// The embedded source in simulated time, with a playhead the test moves.
class _Watching {
  _Watching(
    ProgressiveExtractionBackend backend, {
    List<ProgressiveExtractionBackend> others =
        const <ProgressiveExtractionBackend>[],
    Duration from = Duration.zero,
    this.isPlaying = false,
  }) : playhead = from {
    for (final candidate in <ProgressiveExtractionBackend>[
      backend,
      ...others
    ]) {
      if (candidate is _FakeBackend) candidate.time = _time;
    }
    source = EmbeddedProgressiveSource(
      backends: <ProgressiveExtractionBackend>[backend, ...others],
      playhead: () => playhead,
      delay: (delay, cancel) => simulatedWait(_time, delay, cancel),
      monotonicNow: () => _time.now,
      isIos: () => false,
    );
    source.open(_remote, _cancel.token).listen(updates.add, onDone: () {
      isDone = true;
    });
  }

  final ManualTimeSource _time = ManualTimeSource();
  final CancelTokenSource _cancel = CancelTokenSource();
  final bool isPlaying;
  late final EmbeddedProgressiveSource source;
  final List<TranscriptUpdate> updates = <TranscriptUpdate>[];
  Duration playhead;
  bool isDone = false;

  Iterable<NormalizedCue> get lines =>
      updates.whereType<CueChunk>().expand((chunk) => chunk.cues);

  Future<void> pass(Duration length) async {
    const step = Duration(milliseconds: 250);
    await pumpEventQueue();
    for (var passed = Duration.zero; passed < length; passed += step) {
      _time.advance(step);
      if (isPlaying) playhead += step;
      await pumpEventQueue(times: 10);
    }
  }

  Future<void> stop() async {
    _cancel.cancel('test over');
    await pumpEventQueue();
    expect(isDone, isTrue);
    expect(_time.pendingTimers, 0);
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
    this.speed = double.infinity,
    this.damagedAt,
    this.readsOnlySubtitles = false,
  });

  final List<EmbeddedSubtitleTrack> tracks;
  final Duration cuesEvery;
  bool probeResult;
  bool unavailable;
  final Duration? duration;
  final bool readsOnlySubtitles;

  /// How much faster than it plays the video is read.
  double speed;

  /// Runs give nothing at all.
  bool breaksOff = false;

  /// Runs break off here.
  final Duration? damagedAt;

  /// What was asked for, in seconds: from where to where.
  final List<(int, int)> windows = <(int, int)>[];

  /// When the window that starts at a second was asked for.
  final Map<int, Duration> startedAt = <int, Duration>{};
  int probes = 0;
  int cancelled = 0;
  ManualTimeSource? time;

  @override
  String get id => 'fake';

  @override
  bool isSupported(MediaContext context) => true;

  @override
  Future<ProbedTracks?> probeTracks(
      MediaContext context, CancelToken cancel) async {
    probes++;
    return probeResult
        ? ProbedTracks(
            tracks: tracks,
            duration: duration,
            readsOnlySubtitles: readsOnlySubtitles)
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
    windows.add((from.inSeconds, (from + window).inSeconds));
    startedAt[from.inSeconds] = time?.now ?? Duration.zero;
    if (unavailable) throw const ExtractionUnavailable('gone');
    if (breaksOff) return;
    var at = from;
    var t = Duration(
        microseconds: (from.inMicroseconds / cuesEvery.inMicroseconds).ceil() *
            cuesEvery.inMicroseconds);
    Future<bool> readTo(Duration to) async {
      if (speed.isFinite && to > at) {
        await simulatedWait(time!, (to - at) * (1 / speed), cancel);
      }
      at = to;
      if (!cancel.isCancelled) return true;
      cancelled++;
      return false;
    }

    while (t < from + window) {
      final damaged = damagedAt;
      if (damaged != null && from <= damaged && t >= damaged) return;
      if (!await readTo(t)) return;
      yield ExtractedChunk(
        cues: <NormalizedCue>[
          NormalizedCue(
            start: t,
            end: t + const Duration(seconds: 2),
            lines: <CueLine>[CueLine('Fake cue at ${t.inSeconds} seconds')],
          ),
        ],
        coveredFrom: from,
        coveredTo: t,
      );
      t += cuesEvery;
    }
    if (!await readTo(from + window)) return;
    yield ExtractedChunk(
      cues: const <NormalizedCue>[],
      coveredFrom: from,
      coveredTo: from + window,
      windowDone: true,
      mediaDuration: duration,
    );
  }
}
