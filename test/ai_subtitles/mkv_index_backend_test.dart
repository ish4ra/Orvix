// Most films have no subtitles but the ones inside the video file. To get
// those, FFmpeg downloads the whole video a second time; on a television
// that was the main reason why AI Sinhala fell behind and went away in the
// middle of a film. The index of an MKV says where each line is, so the
// lines can be read alone.
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:orvix/ai_subtitles/acquire/extraction/extraction_backend.dart';
import 'package:orvix/ai_subtitles/acquire/extraction/mkv_index_backend.dart';
import 'package:orvix/ai_subtitles/acquire/media_context.dart';
import 'package:orvix/ai_subtitles/acquire/sources/embedded_progressive_source.dart';
import 'package:orvix/ai_subtitles/acquire/sources/transcript_source.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';

import 'fakes/mkv_file.dart';

/// Every five seconds one line of two seconds.
List<MkvLine> _talk(int count, {int every = 5000, String text = 'Line'}) =>
    <MkvLine>[
      for (var i = 0; i < count; i++)
        MkvLine(1000 + i * every, 3000 + i * every, '$text ${i + 1}'),
    ];

const Duration _film = Duration(minutes: 5);

MediaContext _context([String url = 'https://cdn.example.invalid/film.mkv']) =>
    MediaContext(mediaUrl: url, title: 'Film');

MkvIndexBackend _backend(RangeHost host) =>
    MkvIndexBackend(clientFactory: host.client, pace: Duration.zero);

Future<ProbedTracks?> _probe(RangeHost host) =>
    _backend(host).probeTracks(_context(), CancelToken.none);

Future<List<ExtractedChunk>> _read(
  RangeHost host, {
  int track = 3,
  Duration from = Duration.zero,
  Duration window = _film,
}) async {
  final backend = _backend(host);
  final probe = await backend.probeTracks(_context(), CancelToken.none);
  final chosen =
      probe!.tracks.singleWhere((candidate) => candidate.trackIndex == track);
  return backend
      .extractWindow(_context(), chosen,
          from: from, window: window, probe: probe, cancel: CancelToken.none)
      .toList();
}

List<NormalizedCue> _cues(List<ExtractedChunk> chunks) =>
    <NormalizedCue>[for (final chunk in chunks) ...chunk.cues];

void main() {
  test('reads every line of the film without the film', () async {
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[MkvTrack(number: 3, lines: _talk(60))],
      duration: _film,
    ));
    final probe = await _probe(host);
    expect(probe!.readsOnlySubtitles, isTrue);
    expect(probe.duration, _film);
    expect(probe.startTime, Duration.zero);
    expect(probe.tracks.single.language, 'eng');
    expect(probe.tracks.single.codec, 'subrip');

    final chunks = await _read(host);
    final cues = _cues(chunks);
    expect(cues.map((cue) => cue.text),
        <String>[for (var i = 1; i <= 60; i++) 'Line $i']);
    expect(cues[7].start, const Duration(seconds: 36));
    expect(cues[7].end, const Duration(seconds: 38));
    expect(chunks.last.windowDone, isTrue);
    expect(chunks.last.coveredTo, _film);
    // 15 MB of film, twice opened, and a small part of it read.
    expect(host.sent, lessThan(host.file.length ~/ 20));
    expect(host.openClients, 0);
  });

  test('every way to write the length of a cluster', () async {
    for (final length in <int>[4, 5, 6, 7, 8]) {
      final host = RangeHost(mkvFile(
        tracks: <MkvTrack>[MkvTrack(number: 3, lines: _talk(20))],
        duration: const Duration(minutes: 2),
        clusterSizeLength: length,
      ));
      expect(_cues(await _read(host)), hasLength(20), reason: '$length bytes');
    }
  });

  test('compressed lines, and lines without their common start', () async {
    for (final track in <MkvTrack>[
      MkvTrack(number: 3, lines: _talk(5), isZlib: true),
      MkvTrack(number: 3, lines: _talk(5), stripped: 'Line '.codeUnits),
    ]) {
      final host = RangeHost(mkvFile(
          tracks: <MkvTrack>[track], duration: const Duration(minutes: 1)));
      final cues = _cues(await _read(host));
      expect(cues.first.text, 'Line 1');
      expect(cues, hasLength(5));
    }
  });

  test('ASS lines keep their styles, and signs stay out of the talk', () async {
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[
        const MkvTrack(
          number: 3,
          codec: 'S_TEXT/ASS',
          header: '[Script Info]\nScriptType: v4.00+\n\n'
              '[V4+ Styles]\nFormat: Name, Fontname, Italic, Alignment\n'
              'Style: Default,Arial,0,2\nStyle: Thoughts,Arial,1,8\n\n'
              '[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, '
              'MarginR, MarginV, Effect, Text\n',
          lines: <MkvLine>[
            MkvLine(1000, 3000, r'0,Default,,0,0,0,,Well,{\i1}you{\i0}\Nknow'),
            MkvLine(4050, 6000, '0,Thoughts,,0,0,0,,Not again'),
          ],
        ),
      ],
      duration: const Duration(seconds: 20),
    ));
    final cues = _cues(await _read(host));
    expect(
        cues.map((cue) => cue.text), <String>['Well,you\nknow', 'Not again']);
    expect(cues.last.start, const Duration(milliseconds: 4050));
    expect(cues.last.end, const Duration(seconds: 6));
    expect(cues.last.flags.italicAll, isTrue);
    expect(cues.last.flags.top, isTrue);
  });

  test('a line longer than usual comes whole', () async {
    final long = List<String>.filled(900, 'word').join(' ');
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[
        MkvTrack(number: 3, lines: <MkvLine>[MkvLine(1000, 3000, long)]),
      ],
      duration: const Duration(seconds: 20),
      videoBytes: 300 * 1024,
    ));
    expect(_cues(await _read(host)).single.text, long);
  });

  test('starts anywhere, with the line that is on screen there', () async {
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[
        MkvTrack(number: 3, lines: _talk(60), durationIsInIndexOnly: true),
      ],
      duration: _film,
    ));
    final chunks = await _read(host,
        from: const Duration(seconds: 62), window: const Duration(seconds: 30));
    final cues = _cues(chunks);
    // It is on screen from 1:01 to 1:03.
    expect(cues.first.text, 'Line 13');
    expect(cues.last.text, 'Line 19');
    expect(chunks.first.coveredFrom, const Duration(seconds: 62));
    expect(chunks.last.windowDone, isTrue);
    // Nothing is said until the next line starts.
    expect(chunks.last.coveredTo, const Duration(seconds: 96));
  });

  test('a scene without a word costs nothing', () async {
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[
        const MkvTrack(number: 3, lines: <MkvLine>[
          MkvLine(1000, 3000, 'Before'),
          MkvLine(250000, 252000, 'After'),
        ]),
      ],
      duration: _film,
    ));
    await _probe(host);
    final opening = host.requests.length;
    host.requests.clear();
    final chunks = await _read(host,
        from: const Duration(seconds: 10), window: const Duration(seconds: 30));
    expect(chunks.single.cues, isEmpty);
    expect(chunks.single.windowDone, isTrue);
    expect(chunks.single.coveredTo, const Duration(seconds: 250));
    expect(host.requests, hasLength(opening));
  });

  test('a file cut out of a longer recording starts at zero', () async {
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[MkvTrack(number: 3, lines: _talk(4))],
      duration: const Duration(seconds: 30),
      startsAt: const Duration(hours: 1),
    ));
    final cues = _cues(await _read(host));
    expect(cues.first.start, const Duration(seconds: 1));
  });

  group('is left to the next backend', () {
    Future<void> expectLeft(RangeHost host) async {
      expect(await _probe(host), isNull);
      expect(host.openClients, 0);
      expect(host.sent, lessThan(200 * 1024));
    }

    final track = MkvTrack(number: 3, lines: _talk(12));
    const minute = Duration(minutes: 1);

    test('a file without an index', () async {
      await expectLeft(RangeHost(mkvFile(
          tracks: <MkvTrack>[track], duration: minute, hasIndex: false)));
    });

    test('an index that is only about the pictures', () async {
      await expectLeft(RangeHost(mkvFile(
        tracks: <MkvTrack>[
          MkvTrack(number: 3, lines: _talk(12), isIndexed: false),
        ],
        duration: minute,
      )));
    });

    test('another format', () async {
      final mp4 = mkvFile(tracks: <MkvTrack>[track], duration: minute)
        ..setAll(0, <int>[0, 0, 0, 32, ...'ftypisom'.codeUnits]);
      await expectLeft(RangeHost(mp4));
    });

    test('a server that sends whole files only', () async {
      final host =
          RangeHost(mkvFile(tracks: <MkvTrack>[track], duration: minute))
            ..ignoresRanges = true;
      await expectLeft(host);
      expect(host.requests, hasLength(1));
    });

    test('a server that does not have the file', () async {
      final host =
          RangeHost(mkvFile(tracks: <MkvTrack>[track], duration: minute))
            ..instead = (_) => RangeHost.reply(404);
      await expectLeft(host);
    });

    test('the one track that is not in the index', () async {
      final host = RangeHost(mkvFile(
        tracks: <MkvTrack>[
          MkvTrack(number: 3, lines: _talk(12), isIndexed: false),
          MkvTrack(number: 4, lines: _talk(12), language: 'fre'),
        ],
        duration: minute,
      ));
      await expectLater(_read(host), throwsA(isA<ExtractionUnavailable>()));
    });

    test('an index that points nowhere', () async {
      final file = mkvFile(tracks: <MkvTrack>[track], duration: minute);
      final host = RangeHost(file)
        ..instead = (request) =>
            request.from < 64 * 1024 || request.from > file.length - 8192
                ? null
                : http.StreamedResponse(
                    Stream<List<int>>.value(List<int>.filled(2048, 0x55)), 206);
      await expectLater(_read(host), throwsA(isA<ExtractionUnavailable>()));
    });

    test('torrents and files that come from this device', () {
      final backend = MkvIndexBackend();
      expect(backend.isSupported(_context()), isTrue);
      expect(
        backend.isSupported(MediaContext(
          mediaUrl: 'http://127.0.0.1:11470/${'a' * 40}/0',
          streamServerBaseUrl: 'http://127.0.0.1:11470',
          infoHash: 'a' * 40,
          fileIndex: 0,
        )),
        isFalse,
      );
      expect(backend.isSupported(_context('http://localhost:80/f')), isFalse);
      expect(backend.isSupported(_context('file:///f.mkv')), isFalse);
      // The provider's own address is asked, not the proxy around it.
      expect(
        backend.isSupported(MediaContext(
          mediaUrl: 'http://127.0.0.1:11470/proxy/',
          originalDebridUrl: 'https://cdn.example.invalid/film.mkv',
        )),
        isTrue,
      );
    });
  });

  test('pictures instead of text are named without reading the index',
      () async {
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[
        MkvTrack(number: 3, lines: _talk(4), codec: 'S_HDMV/PGS'),
      ],
      duration: const Duration(minutes: 1),
    ));
    final probe = await _probe(host);
    expect(probe!.tracks.single.isBitmap, isTrue);
    expect(host.requests, hasLength(1));
  });

  test('tells the tracks apart like FFmpeg does', () async {
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[
        MkvTrack(
            number: 3, lines: _talk(2), isForced: true, name: 'English forced'),
        MkvTrack(number: 4, lines: _talk(2), newLanguage: 'en-US'),
        MkvTrack(number: 5, lines: _talk(2), newLanguage: 'pt-BR'),
        MkvTrack(number: 6, lines: _talk(2), codec: 'S_TEXT/USF'),
      ],
      duration: const Duration(minutes: 1),
    ));
    final tracks = (await _probe(host))!.tracks;
    expect(tracks.map((track) => track.language), <String>[
      'eng',
      'eng',
      'pt-br',
    ]);
    expect(tracks.first.isForced, isTrue);
    expect(EmbeddedProgressiveSource.chooseTrack(tracks)!.trackIndex, 4);
  });

  test('the index says how many lines a track has', () async {
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[
        MkvTrack(number: 3, lines: _talk(5)),
        MkvTrack(number: 4, lines: _talk(300)),
        MkvTrack(number: 5, lines: _talk(7), codec: 'S_HDMV/PGS'),
        MkvTrack(number: 6, lines: _talk(3), isIndexed: false),
      ],
      duration: const Duration(minutes: 60),
    ));
    final probe = (await _probe(host))!;
    expect(probe.tracks.map((track) => track.lines), <int?>[5, 300, 7, null]);
    // The first one is the usual choice: English, and nothing against it.
    expect(
      EmbeddedProgressiveSource.chooseTrack(probe.tracks,
              duration: probe.duration!)!
          .trackIndex,
      4,
    );
  });

  group('a link that leads to the file', () {
    final file = mkvFile(
      tracks: <MkvTrack>[MkvTrack(number: 3, lines: _talk(24))],
      duration: const Duration(minutes: 2),
    );

    http.StreamedResponse? Function(RangeRequest) linkTo(
            String Function() place) =>
        (request) => request.url.path == '/film.mkv'
            ? RangeHost.reply(302,
                headers: <String, String>{'location': place()})
            : null;

    test('is followed once, not for every line', () async {
      final host = RangeHost(file)..instead = linkTo(() => '/store/1?token=a');
      expect(_cues(await _read(host)), hasLength(24));
      final asked = host.requests.where((r) => r.url.path == '/film.mkv');
      expect(asked, hasLength(1));
      expect(host.requests.last.url.toString(),
          'https://cdn.example.invalid/store/1?token=a');
    });

    test('is asked again when the address has run out', () async {
      final host = RangeHost(file);
      var token = 'a';
      final redirect = linkTo(() => '/store/1?token=$token');
      host.instead = (request) {
        if (host.requests.length == 12) token = 'b';
        final reply = redirect(request);
        if (reply != null) return reply;
        return request.url.queryParameters['token'] == token
            ? null
            : RangeHost.reply(403);
      };
      expect(_cues(await _read(host)), hasLength(24));
      final asked = host.requests.where((r) => r.url.path == '/film.mkv');
      expect(asked, hasLength(2));
    });
  });

  test('a lost connection ends the window where it was', () async {
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[MkvTrack(number: 3, lines: _talk(24))],
      duration: const Duration(minutes: 2),
    ));
    host.instead = (request) => host.requests.length > 13
        ? throw http.ClientException('connection lost')
        : null;
    final chunks = await _read(host);
    expect(chunks.any((chunk) => chunk.windowDone), isFalse);
    final last = _cues(chunks).last;
    // All before the first line that is missing is known, and no more.
    expect(chunks.last.coveredTo, last.start + const Duration(seconds: 5));
    expect(host.openClients, 0);
  });

  test('stops at once when it is cancelled', () async {
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[MkvTrack(number: 3, lines: _talk(24))],
      duration: const Duration(minutes: 2),
    ));
    final backend = _backend(host);
    final probe = await backend.probeTracks(_context(), CancelToken.none);
    final cancel = CancelTokenSource();
    final cues = <NormalizedCue>[];
    await for (final chunk in backend.extractWindow(
        _context(), probe!.tracks.single,
        from: Duration.zero,
        window: _film,
        probe: probe,
        cancel: cancel.token)) {
      cues.addAll(chunk.cues);
      if (cues.length == 5) cancel.cancel();
    }
    expect(cues, hasLength(5));
    expect(host.openClients, 0);
  });

  test('does not ask faster than its pace', () async {
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[MkvTrack(number: 3, lines: _talk(12))],
      duration: const Duration(minutes: 1),
    ));
    var now = Duration.zero;
    final waits = <Duration>[];
    final backend = MkvIndexBackend(
      clientFactory: host.client,
      pace: const Duration(milliseconds: 200),
      monotonicNow: () => now,
      delay: (delay, cancel) async {
        waits.add(delay);
        now += delay;
      },
    );
    final probe = await backend.probeTracks(_context(), CancelToken.none);
    waits.clear();
    host.requests.clear();
    await backend
        .extractWindow(_context(), probe!.tracks.single,
            from: Duration.zero,
            window: _film,
            probe: probe,
            cancel: CancelToken.none)
        .drain<void>();
    expect(host.requests, hasLength(12));
    expect(waits, List<Duration>.filled(11, const Duration(milliseconds: 200)));
  });

  test('the source delivers the whole track from the playhead on', () async {
    final host = RangeHost(mkvFile(
      tracks: <MkvTrack>[MkvTrack(number: 3, lines: _talk(60))],
      duration: _film,
    ));
    final source = EmbeddedProgressiveSource(
      backends: <ProgressiveExtractionBackend>[_backend(host)],
      playhead: () => const Duration(minutes: 3),
      isIos: () => false,
    );
    final updates = await source
        .open(_context(), CancelToken.none)
        .cast<CueChunk>()
        .toList();
    final lines = <String>[
      for (final update in updates)
        for (final cue in update.cues) cue.text,
    ];
    // Line 36 ended two seconds ago; the player may still be a bit behind.
    expect(lines.take(2), <String>['Line 36', 'Line 37']);
    expect(lines.toSet(), hasLength(60));
    expect(updates.every((update) => update.wholeTrackIsComing), isTrue);
    expect(updates.where((update) => update.isFinal).single, updates.last);
  });
}
