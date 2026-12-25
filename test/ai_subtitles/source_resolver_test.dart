// AI Sinhala V2 Phase 4: racing transcript acquisition (SourceResolver) and
// the concrete sources, with fake sources, manual time and MockClient. No
// network is used.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orvix/ai_subtitles/acquire/media_context.dart';
import 'package:orvix/ai_subtitles/acquire/source_resolver.dart';
import 'package:orvix/ai_subtitles/acquire/sources/addon_source.dart';
import 'package:orvix/ai_subtitles/acquire/sources/cache_source.dart';
import 'package:orvix/ai_subtitles/acquire/sources/exact_hash_source.dart';
import 'package:orvix/ai_subtitles/acquire/sources/torbox_sibling_source.dart';
import 'package:orvix/ai_subtitles/acquire/sources/transcript_source.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/store/source_cache.dart';

import 'fakes/alignment_fixtures.dart';
import 'fakes/fake_transcript_source.dart';
import 'fakes/manual_time_source.dart';

final MediaContext _context = MediaContext(
  mediaUrl: 'https://cdn.example.invalid/video.mkv?token=secret',
  title: 'Test Movie',
  imdbId: 'tt0000001',
  releaseName: 'Test.Movie.2020.1080p.WEB-DL.x264-GRP',
);

const SourceIdentity _embeddedId = SourceIdentity(
  kind: 'embedded',
  locator: 'track:2',
  timingTrust: TimingTrust.exact,
);

Future<void> _flush() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _Rig {
  _Rig(List<TranscriptSource> sources,
      {SourceResolverConfig config = const SourceResolverConfig()})
      : time = ManualTimeSource() {
    resolver = SourceResolver(
      sources: sources,
      config: config,
      playhead: () => playhead,
      timerFactory: (delay, callback) => time.schedule(delay, callback).cancel,
      monotonicNow: () => time.now,
    );
    resolver.events.listen(events.add);
  }

  final ManualTimeSource time;
  late final SourceResolver resolver;
  Duration playhead = Duration.zero;
  final List<ResolverEvent> events = <ResolverEvent>[];

  List<TranscriptResolved> get resolved =>
      events.whereType<TranscriptResolved>().toList(growable: false);
}

FullTranscript _full(String sourceId, List<NormalizedCue> cues,
        {TimingTrust trust = TimingTrust.exact, String? locator}) =>
    FullTranscript(
      sourceId,
      cues: cues,
      identity: SourceIdentity(
        kind: sourceId,
        locator: locator ?? sourceId,
        timingTrust: trust,
      ),
    );

CueChunk _chunk(List<NormalizedCue> cues,
        {bool isFinal = false, Duration? to, bool wholeIsComing = false}) =>
    CueChunk(
      'embedded',
      cues: cues,
      identity: _embeddedId,
      coveredFrom: cues.isEmpty ? Duration.zero : cues.first.start,
      coveredTo: to ?? (cues.isEmpty ? Duration.zero : cues.last.end),
      isFinal: isFinal,
      wholeTrackIsComing: wholeIsComing,
    );

void main() {
  group('SourceResolver racing', () {
    test('cache first, then exact sources together, addon after 600 ms',
        () async {
      final cache = FakeTranscriptSource('cache', tier: SourceTier.cache);
      final hash = FakeTranscriptSource('hash', tier: SourceTier.exact);
      final sibling = FakeTranscriptSource('sibling', tier: SourceTier.exact);
      final embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
      final addon = FakeTranscriptSource('addon',
          tier: SourceTier.fallback, trust: TimingTrust.unverified);
      final rig =
          _Rig(<TranscriptSource>[addon, embedded, sibling, hash, cache]);

      rig.resolver.start(_context);
      await _flush();
      expect(rig.resolver.startedSourceIds, <String>['cache'],
          reason: 'nothing else starts before the cache answered');

      cache.emit(const SourceFailed('cache', reason: 'miss', notFound: true));
      await cache.finish();
      await _flush();
      expect(rig.resolver.startedSourceIds,
          <String>['cache', 'embedded', 'sibling', 'hash']);
      expect(addon.opened, isFalse);

      rig.time.advance(const Duration(milliseconds: 599));
      await _flush();
      expect(addon.opened, isFalse);
      rig.time.advance(const Duration(milliseconds: 1));
      await _flush();
      expect(addon.opened, isTrue);
      await rig.resolver.dispose();
    });

    test('addon starts at once when no exact source applies', () async {
      final hash =
          FakeTranscriptSource('hash', tier: SourceTier.exact, applies: false);
      final addon = FakeTranscriptSource('addon',
          tier: SourceTier.fallback, trust: TimingTrust.unverified);
      final rig = _Rig(<TranscriptSource>[hash, addon]);
      rig.resolver.start(_context);
      await _flush();
      expect(addon.opened, isTrue);
      expect(hash.opened, isFalse);
      await rig.resolver.dispose();
    });

    test('addon starts early when every exact source finished empty', () async {
      final hash = FakeTranscriptSource('hash', tier: SourceTier.exact);
      final addon = FakeTranscriptSource('addon',
          tier: SourceTier.fallback, trust: TimingTrust.unverified);
      final rig = _Rig(<TranscriptSource>[hash, addon]);
      rig.resolver.start(_context);
      await _flush();
      hash.emit(const SourceFailed('hash', reason: 'none', notFound: true));
      await hash.finish();
      await _flush();
      expect(addon.opened, isTrue,
          reason: 'no reason to wait out the grace period');
      await rig.resolver.dispose();
    });

    test('a cached exact transcript for this file ends the race', () async {
      final cache = FakeTranscriptSource('cache', tier: SourceTier.cache);
      final hash = FakeTranscriptSource('hash', tier: SourceTier.exact);
      final rig = _Rig(<TranscriptSource>[cache, hash]);
      rig.resolver.start(_context);
      await _flush();
      cache.emit(_full('cache', transcript(30)));
      await cache.finish();
      await _flush();
      expect(rig.resolved.single.reason, ResolveReason.initial);
      expect(rig.resolved.single.trust, TimingTrust.exact);
      expect(hash.opened, isFalse);
      expect(rig.resolver.isSettled, isTrue);
      await rig.resolver.dispose();
    });

    test('first usable transcript is issued at once, then upgraded to exact',
        () async {
      final hash = FakeTranscriptSource('hash', tier: SourceTier.exact);
      final embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
      final addon = FakeTranscriptSource('addon',
          tier: SourceTier.fallback, trust: TimingTrust.unverified);
      final rig = _Rig(<TranscriptSource>[hash, embedded, addon]);
      rig.resolver.start(_context);
      await _flush();
      rig.time.advance(const Duration(milliseconds: 600));
      await _flush();

      final online = transcript(60);
      addon.emit(_full('addon', online, trust: TimingTrust.unverified));
      await _flush();
      expect(rig.resolved, hasLength(1));
      expect(rig.resolved.first.reason, ResolveReason.initial);
      expect(rig.resolved.first.trust, TimingTrust.unverified);

      hash.emit(_full('hash', transcript(60)));
      await _flush();
      expect(rig.resolved, hasLength(2));
      expect(rig.resolved.last.reason, ResolveReason.upgrade);
      expect(rig.resolved.last.trust, TimingTrust.exact);
      expect(rig.resolver.isSettled, isTrue);
      expect(embedded.cancelled, isTrue);
      expect(addon.cancelled, isTrue);
      await rig.resolver.dispose();
    });

    test('a lower-trust transcript never replaces a higher one', () async {
      final hash = FakeTranscriptSource('hash', tier: SourceTier.exact);
      final addon = FakeTranscriptSource('addon',
          tier: SourceTier.fallback,
          trust: TimingTrust.unverified,
          applies: true);
      final rig = _Rig(<TranscriptSource>[hash, addon],
          config: const SourceResolverConfig(
              addonGrace: Duration(milliseconds: 600)));
      final media = _context.copyWith(mediaDuration: const Duration(hours: 2));
      rig.resolver.start(media);
      await _flush();
      // An exact transcript that does not cover a known 2 h title.
      hash.emit(_full('hash', transcript(10)));
      await _flush();
      rig.time.advance(const Duration(milliseconds: 600));
      await _flush();
      addon.emit(_full('addon', transcript(60), trust: TimingTrust.unverified));
      await _flush();
      expect(rig.resolved, hasLength(1));
      expect(rig.resolved.single.trust, TimingTrust.exact);
      await rig.resolver.dispose();
    });

    test(
        'anchor alignment upgrades an unverified transcript and stops '
        'embedded extraction', () async {
      final embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
      final addon = FakeTranscriptSource('addon',
          tier: SourceTier.fallback, trust: TimingTrust.unverified);
      final rig = _Rig(<TranscriptSource>[embedded, addon]);
      rig.resolver.start(_context);
      await _flush();
      rig.time.advance(const Duration(milliseconds: 600));
      await _flush();

      final online = transcript(200);
      addon.emit(_full('addon', online, trust: TimingTrust.unverified));
      await _flush();
      expect(rig.resolved.last.trust, TimingTrust.unverified);

      final anchors = anchorsFor(online, List<int>.generate(10, (i) => i),
          offset: const Duration(milliseconds: 1500));
      embedded.emit(_chunk(anchors.sublist(0, 4)));
      await _flush();
      expect(rig.resolved, hasLength(1),
          reason: 'four anchors are not enough; the full transcript stays');
      embedded.emit(_chunk(anchors.sublist(4)));
      await _flush();

      final aligned = rig.resolved.last;
      expect(aligned.reason, ResolveReason.aligned);
      expect(aligned.trust, TimingTrust.aligned);
      expect(aligned.timeline.length, online.length);
      expect(aligned.timeline.cues[50].start,
          online[50].start + const Duration(milliseconds: 1500));
      expect(aligned.alignment.anchorCount, 10);
      expect(aligned.source.timingTrust, TimingTrust.aligned);
      expect(embedded.cancelled, isTrue,
          reason: 'an aligned transcript covers the title');
      expect(rig.resolver.isCovered, isTrue);
      await rig.resolver.dispose();
    });

    test('a later drift in the anchors re-issues the aligned timeline',
        () async {
      final embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
      final addon = FakeTranscriptSource('addon',
          tier: SourceTier.fallback, trust: TimingTrust.unverified);
      final rig = _Rig(<TranscriptSource>[embedded, addon],
          config: const SourceResolverConfig(stopEmbeddedOnAligned: false));
      rig.resolver.start(_context);
      await _flush();
      rig.time.advance(const Duration(milliseconds: 600));
      await _flush();
      final online = transcript(400);
      addon.emit(_full('addon', online, trust: TimingTrust.unverified));
      final indexes = <int>[for (var i = 0; i < 16; i++) 20 + i * 15];
      final anchors = anchorsFor(online, indexes,
          offset: const Duration(milliseconds: 400),
          extra: (i) =>
              i >= 150 ? const Duration(milliseconds: 1800) : Duration.zero);
      embedded.emit(_chunk(anchors.sublist(0, 8)));
      await _flush();
      expect(rig.resolved.last.reason, ResolveReason.aligned);
      expect(rig.resolver.alignment!.hasDrift, isFalse);

      embedded.emit(_chunk(anchors.sublist(8)));
      await _flush();
      final drift = rig.resolved.last;
      expect(drift.reason, ResolveReason.drift);
      expect(rig.resolver.alignment!.segments, hasLength(2));
      expect(drift.timeline.cues[300].start - online[300].start,
          const Duration(milliseconds: 2200));
      expect(drift.timeline.cues[60].start - online[60].start,
          const Duration(milliseconds: 400));
      await rig.resolver.dispose();
    });

    test('a rejected transcript gives way to the exact embedded cues',
        () async {
      final embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
      final addon = FakeTranscriptSource('addon',
          tier: SourceTier.fallback, trust: TimingTrust.unverified);
      final rig = _Rig(<TranscriptSource>[embedded, addon]);
      rig.resolver.start(_context);
      await _flush();
      rig.time.advance(const Duration(milliseconds: 600));
      await _flush();
      final online = transcript(100);
      addon.emit(_full('addon', online, trust: TimingTrust.unverified));
      await _flush();
      final anchors = anchorsFor(online, List<int>.generate(10, (i) => 5 + i),
          extra: (i) =>
              Duration(milliseconds: (i.isEven ? 1 : -1) * (900 + i * 11)));
      embedded.emit(_chunk(anchors));
      await _flush();
      final last = rig.resolved.last;
      expect(last.trust, TimingTrust.exact);
      expect(last.isProgressive, isTrue);
      expect(last.timeline.length, anchors.length);
      await rig.resolver.dispose();
    });

    test('progressive embedded cues are issued at once, then grow in steps',
        () async {
      final embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
      final rig = _Rig(<TranscriptSource>[embedded]);
      rig.resolver.start(_context);
      await _flush();
      final cues = transcript(30);
      embedded.emit(_chunk(cues.sublist(0, 5)));
      await _flush();
      expect(rig.resolved.single.reason, ResolveReason.initial);
      expect(rig.resolved.single.isProgressive, isTrue);
      expect(rig.resolved.single.trust, TimingTrust.exact);

      embedded.emit(_chunk(cues.sublist(5, 10)));
      await _flush();
      expect(rig.resolved, hasLength(1), reason: 'one a second is enough');
      rig.time.advance(const Duration(seconds: 1));
      await _flush();
      expect(rig.resolved, hasLength(2));
      expect(rig.resolved.last.reason, ResolveReason.growth);
      expect(rig.resolved.last.timeline.length, 10);

      embedded.emit(_chunk(cues.sublist(10), isFinal: true));
      await _flush();
      expect(rig.resolved.last.timeline.length, 30);
      expect(rig.resolved.last.isProgressive, isFalse);
      expect(rig.resolver.isSettled, isTrue);
      await rig.resolver.dispose();
    });

    test('a silent scene that was read is known, without a line', () async {
      final embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
      final rig = _Rig(<TranscriptSource>[embedded]);
      rig.resolver.start(_context);
      await _flush();
      final cues = transcript(4);
      embedded.emit(_chunk(cues));
      await _flush();
      final spoken = cues.last.end;
      expect(rig.resolved.last.timeline.isComplete, isFalse);
      expect(rig.resolved.last.timeline.knownUntil(cues.first.start), spoken);

      rig.time.advance(const Duration(seconds: 1));
      embedded.emit(CueChunk('embedded',
          cues: const <NormalizedCue>[],
          identity: _embeddedId,
          coveredFrom: cues.first.start,
          coveredTo: const Duration(minutes: 3)));
      await _flush();
      expect(rig.resolved, hasLength(2));
      expect(rig.resolved.last.timeline.knownUntil(spoken),
          const Duration(minutes: 3));

      embedded.emit(_chunk(const <NormalizedCue>[], isFinal: true));
      await _flush();
      expect(rig.resolved.last.timeline.isComplete, isTrue);
      expect(rig.resolved.last.timeline.length, 4);
      await rig.resolver.dispose();
    });

    group('when all lines of the video will be there in moments', () {
      late FakeTranscriptSource embedded;
      late FakeTranscriptSource addon;
      late _Rig rig;
      final online = transcript(200);
      // The same lines, 1.5 seconds later: this video's own timing.
      final own = anchorsFor(online, List<int>.generate(200, (i) => i),
          offset: const Duration(milliseconds: 1500));

      Future<void> begin() async {
        embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
        addon = FakeTranscriptSource('addon',
            tier: SourceTier.fallback, trust: TimingTrust.unverified);
        rig = _Rig(<TranscriptSource>[embedded, addon]);
        rig.resolver.start(_context);
        await _flush();
        rig.time.advance(const Duration(milliseconds: 600));
        await _flush();
      }

      test('no online transcript is fitted to them', () async {
        await begin();
        embedded.emit(_chunk(own.sublist(0, 20), wholeIsComing: true));
        await _flush();
        addon.emit(_full('addon', online, trust: TimingTrust.unverified));
        await _flush();
        expect(rig.resolved.single.sourceId, 'embedded');
        expect(embedded.cancelled, isFalse);
        rig.time.advance(const Duration(seconds: 1));
        embedded.emit(_chunk(own.sublist(20),
            to: const Duration(hours: 1), isFinal: true, wholeIsComing: true));
        await _flush();
        expect(rig.resolved.last.timeline.length, 200);
        expect(rig.resolved.last.trust, TimingTrust.exact);
        expect(rig.resolver.isSettled, isTrue);
        await rig.resolver.dispose();
      });

      test('an online transcript on screen stays until they are 20 s ahead',
          () async {
        await begin();
        addon.emit(_full('addon', online, trust: TimingTrust.unverified));
        await _flush();
        rig.playhead = own.first.start;
        embedded.emit(_chunk(own.sublist(0, 4), wholeIsComing: true));
        await _flush();
        expect(rig.resolved.single.sourceId, 'addon');
        // Six lines are enough to correct its timing until then.
        embedded.emit(_chunk(own.sublist(3, 6),
            to: rig.playhead + const Duration(seconds: 19),
            wholeIsComing: true));
        await _flush();
        expect(rig.resolved.last.sourceId, 'addon');
        expect(rig.resolved.last.trust, TimingTrust.aligned);
        expect(embedded.cancelled, isFalse);
        embedded.emit(_chunk(own.sublist(5, 8), wholeIsComing: true));
        await _flush();
        expect(rig.resolved.last.sourceId, 'embedded');
        expect(rig.resolved.last.trust, TimingTrust.exact);
        await rig.resolver.dispose();
      });

      test(
          'and then are not, while an online transcript is on screen: it '
          'stays, and the video is not downloaded for its lines', () async {
        await begin();
        addon.emit(_full('addon', online, trust: TimingTrust.unverified));
        await _flush();
        rig.playhead = own.first.start;
        embedded.emit(_chunk(own.sublist(0, 6),
            to: rig.playhead + const Duration(seconds: 19),
            wholeIsComing: true));
        await _flush();
        expect(rig.resolved.last.trust, TimingTrust.aligned);
        expect(embedded.cancelled, isFalse);
        final issued = rig.resolved.length;
        embedded.emit(const SourceFailed('embedded', reason: 'no connection'));
        await _flush();
        expect(rig.resolved, hasLength(issued));
        expect(embedded.cancelled, isTrue);
        await rig.resolver.dispose();
      });

      test('and then are not: the online transcript is fitted after all',
          () async {
        await begin();
        embedded.emit(_chunk(own.sublist(0, 20), wholeIsComing: true));
        addon.emit(_full('addon', online, trust: TimingTrust.unverified));
        await _flush();
        expect(rig.resolved.last.sourceId, 'embedded');
        embedded.emit(const SourceFailed('embedded', reason: 'no connection'));
        await _flush();
        final last = rig.resolved.last;
        expect(last.sourceId, 'addon');
        expect(last.trust, TimingTrust.aligned);
        expect(last.timeline.length, 200);
        expect(last.timeline.cues[150].start, own[150].start);
        await rig.resolver.dispose();
      });
    });

    test('a bitmap-only track is reported and online sources start at once',
        () async {
      final embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
      final addon = FakeTranscriptSource('addon',
          tier: SourceTier.fallback, trust: TimingTrust.unverified);
      final rig = _Rig(<TranscriptSource>[embedded, addon]);
      rig.resolver.start(_context);
      await _flush();
      expect(addon.opened, isFalse);
      embedded.emit(const BitmapTrackDetected('embedded',
          codec: 'hdmv_pgs_subtitle', trackIndex: 3));
      await embedded.finish();
      await _flush();
      expect(rig.events.whereType<BitmapOnlyDetected>().single.codec,
          'hdmv_pgs_subtitle');
      expect(addon.opened, isTrue,
          reason: 'no stall waiting for a track that cannot be read');
      addon.emit(_full('addon', transcript(40), trust: TimingTrust.unverified));
      await _flush();
      expect(rig.resolved.single.trust, TimingTrust.unverified);
      await rig.resolver.dispose();
    });

    test('reports exhaustion once when every source comes back empty',
        () async {
      final hash = FakeTranscriptSource('hash', tier: SourceTier.exact);
      final addon = FakeTranscriptSource('addon',
          tier: SourceTier.fallback, trust: TimingTrust.unverified);
      final rig = _Rig(<TranscriptSource>[hash, addon]);
      rig.resolver.start(_context);
      await _flush();
      await hash.finish();
      await _flush();
      await addon.finish();
      await _flush();
      expect(rig.events.whereType<AcquisitionExhausted>(), hasLength(1));
      expect(rig.resolved, isEmpty);
      await rig.resolver.dispose();
    });

    test('nobody waits for a source that only tries again now and then',
        () async {
      final embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
      final addon = FakeTranscriptSource('addon',
          tier: SourceTier.fallback, trust: TimingTrust.unverified);
      final rig = _Rig(<TranscriptSource>[embedded, addon]);
      rig.resolver.start(_context);
      await _flush();
      expect(addon.opened, isFalse);
      embedded.emit(const SourceFailed('embedded', reason: 'server is busy'));
      await _flush();
      expect(addon.opened, isTrue);
      await addon.finish();
      await _flush();
      expect(rig.events.whereType<AcquisitionExhausted>(), hasLength(1));

      // A minute later it can read the film after all.
      embedded.emit(_chunk(transcript(40).sublist(0, 20)));
      await _flush();
      expect(rig.resolved.single.trust, TimingTrust.exact);
      await rig.resolver.dispose();
    });

    test('dispose cancels every running source and emits nothing more',
        () async {
      final hash = FakeTranscriptSource('hash', tier: SourceTier.exact);
      final embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
      final rig = _Rig(<TranscriptSource>[hash, embedded]);
      rig.resolver.start(_context);
      await _flush();
      await rig.resolver.dispose();
      expect(hash.cancelled, isTrue);
      expect(embedded.cancelled, isTrue);
      expect(hash.token!.reason, 'resolver disposed');
      hash.emit(_full('hash', transcript(20)));
      await _flush();
      expect(rig.resolved, isEmpty);
      expect(rig.time.pendingTimers, 0, reason: 'grace timer cancelled');
    });
  });

  group('ExactHashSource', () {
    List<int> block(int seed) =>
        List<int>.generate(65536, (i) => (i * 31 + seed * 7) & 0xff);

    String expectedHash(int size, List<int> head, List<int> tail) {
      var hash = BigInt.from(size);
      final mask = (BigInt.one << 64) - BigInt.one;
      BigInt word(List<int> bytes, int offset) {
        var value = BigInt.zero;
        for (var i = 7; i >= 0; i--) {
          value = (value << 8) | BigInt.from(bytes[offset + i]);
        }
        return value;
      }

      for (var offset = 0; offset < 65536; offset += 8) {
        hash = (hash + word(head, offset) + word(tail, offset)) & mask;
      }
      return hash.toRadixString(16).padLeft(16, '0');
    }

    test('openSubtitlesHash matches a BigInt reference, high bit included', () {
      final head = List<int>.filled(65536, 0xff);
      final tail = List<int>.filled(65536, 0xff);
      final hash = openSubtitlesHash(1 << 40, head, tail);
      expect(hash, expectedHash(1 << 40, head, tail));
      expect(hash, matches(RegExp(r'^[0-9a-f]{16}$')),
          reason: 'never a negative "-…" rendering');
      expect(openSubtitlesHash(777777, block(1), block(2)),
          expectedHash(777777, block(1), block(2)));
    });

    MockClient rangeServer(int size, List<int> head, List<int> tail,
            List<http.BaseRequest> seen) =>
        MockClient((request) async {
          seen.add(request);
          final range = request.headers['Range']!;
          final start = int.parse(range.split('=')[1].split('-')[0]);
          final bytes = start == 0 ? head : tail;
          return http.Response.bytes(bytes, 206, headers: <String, String>{
            'content-range': 'bytes $start-${start + bytes.length - 1}/$size',
          });
        });

    test('probes head and tail and accepts only a hash-matched reply',
        () async {
      const size = 5000000;
      final head = block(3);
      final tail = block(4);
      final seen = <http.BaseRequest>[];
      final probe = MovieHashProbe(
          clientFactory: () => rangeServer(size, head, tail, seen));
      final calls = <MovieHash>[];
      final srt = <String>[
        for (var i = 0; i < 12; i++)
          '${i + 1}\n00:00:${(i * 3 + 10).toString().padLeft(2, '0')},000 --> '
              '00:00:${(i * 3 + 12).toString().padLeft(2, '0')},000\nLine number $i here\n',
      ].join('\n');
      final exact = OpenSubtitlesExactClient(
        endpoint: Uri.parse('https://functions.example.invalid/exact'),
        headers: () async => <String, String>{'Authorization': 'Bearer t'},
        clientFactory: () => MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          calls.add(MovieHash(
              body['moviehash'] as String, body['moviebytesize'] as int));
          return http.Response(
              jsonEncode(<String, Object>{
                'moviehash_match': true,
                'subtitle': srt,
              }),
              200);
        }),
      );
      final source = ExactHashSource(fetcher: exact.fetch, probe: probe);
      final updates = await source.open(_context, CancelToken.none).toList();
      expect(seen.map((r) => r.headers['Range']),
          <String>['bytes=0-65535', 'bytes=${size - 65536}-${size - 1}']);
      expect(calls.single, MovieHash(expectedHash(size, head, tail), size));
      final full = updates.single as FullTranscript;
      expect(full.identity.timingTrust, TimingTrust.exact);
      expect(full.cues, hasLength(12));
      expect(full.identity.locator, isNot(contains('http')));
    });

    test('a reply without moviehash_match is not used', () async {
      final exact = OpenSubtitlesExactClient(
        endpoint: Uri.parse('https://functions.example.invalid/exact'),
        headers: () async => <String, String>{},
        clientFactory: () => MockClient((request) async => http.Response(
            jsonEncode(<String, Object>{
              'moviehash_match': false,
              'subtitle': '1\n00:00:01,000 --> 00:00:02,000\nhi\n',
            }),
            200)),
      );
      expect(
        await exact.fetch(
            const MovieHash('0123456789abcdef', 10), 'en', CancelToken.none),
        isNull,
      );
    });

    test('local P2P uses the stream server hash route', () async {
      final seen = <Uri>[];
      final probe = MovieHashProbe(
        clientFactory: () => MockClient((request) async {
          seen.add(request.url);
          return http.Response(
              jsonEncode(<String, Object>{
                'result': <String, Object>{
                  'hash': 'ABCDEF0123456789',
                  'size': 1234567,
                },
              }),
              200);
        }),
      );
      final p2p = MediaContext(
        mediaUrl:
            'http://127.0.0.1:11470/0123456789abcdef0123456789abcdef01234567/3',
        streamServerBaseUrl: 'http://127.0.0.1:11470',
        infoHash: '0123456789abcdef0123456789abcdef01234567',
        fileIndex: 3,
      );
      expect(await probe.probe(p2p, CancelToken.none),
          const MovieHash('abcdef0123456789', 1234567));
      expect(seen.single.path, '/opensubHash');
      expect(seen.single.queryParameters['videoUrl'], p2p.mediaUrl);
    });

    test('cancelling aborts the probe without a result', () async {
      final cancel = CancelTokenSource();
      final probe = MovieHashProbe(
        clientFactory: () => MockClient((request) async {
          cancel.cancel('stop');
          return http.Response.bytes(List<int>.filled(65536, 1), 206,
              headers: <String, String>{
                'content-range': 'bytes 0-65535/9999999',
              });
        }),
      );
      final source = ExactHashSource(
        fetcher: (hash, language, token) async => fail('must not fetch'),
        probe: probe,
      );
      final updates = await source.open(_context, cancel.token).toList();
      expect(updates, isEmpty);
    });
  });

  group('other sources', () {
    test('sibling files: English first, other languages and forced skipped',
        () {
      final ranked = TorboxSiblingSource.rank(<String>[
        'https://dl.example.invalid/a/Movie.fr.srt',
        'https://dl.example.invalid/a/Movie.forced.eng.srt',
        'https://dl.example.invalid/a/Movie.eng.sdh.srt',
        'https://dl.example.invalid/a/Movie.en.srt',
        'https://dl.example.invalid/a/Movie.nfo',
      ], _context);
      expect(ranked, <String>[
        'https://dl.example.invalid/a/Movie.en.srt',
        'https://dl.example.invalid/a/Movie.eng.sdh.srt',
      ]);
    });

    test('sibling source delivers an exact transcript without the URL',
        () async {
      final srt = <String>[
        for (var i = 0; i < 10; i++)
          '${i + 1}\n00:01:${(i * 4 + 10).toString().padLeft(2, '0')},000 --> '
              '00:01:${(i * 4 + 12).toString().padLeft(2, '0')},500\nSibling line $i\n',
      ].join('\n');
      final source = TorboxSiblingSource(
        clientFactory: () =>
            MockClient((request) async => http.Response(srt, 200)),
      );
      final context = _context.copyWith(siblingSubtitleUrls: <String>[
        'https://dl.example.invalid/a/Movie.en.srt?token=secret',
      ]);
      final update =
          (await source.open(context, CancelToken.none).toList()).single;
      final full = update as FullTranscript;
      expect(full.identity.timingTrust, TimingTrust.exact);
      expect(full.identity.locator, 'Movie.en.srt');
      expect(full.cues, hasLength(10));
    });

    test('addon source delivers distinct transcripts best first', () async {
      String srt(String word) => <String>[
            for (var i = 0; i < 25; i++)
              '${i + 1}\n00:0${i ~/ 10}:${((i % 10) * 5 + 1).toString().padLeft(2, '0')},000 --> '
                  '00:0${i ~/ 10}:${((i % 10) * 5 + 3).toString().padLeft(2, '0')},000\n$word line $i\n',
          ].join('\n');
      final source = AddonSource(
        search: (context, cancel) async => const <AddonCandidate>[
          AddonCandidate(id: '1', provider: 'v3', label: 'low', score: 1),
          AddonCandidate(id: '2', provider: 'v3', label: 'high', score: 9),
          AddonCandidate(id: '3', provider: 'subdl', label: 'dup', score: 5),
        ],
        download: (candidate, cancel) async =>
            utf8.encode(candidate.id == '1' ? srt('Other') : srt('Same')),
      );
      final updates = await source.open(_context, CancelToken.none).toList();
      final labels = updates
          .whereType<FullTranscript>()
          .map((u) => u.identity.label)
          .toList();
      expect(labels, <String>['high', 'low'],
          reason: 'the duplicate text from another provider is dropped');
      expect(
          updates
              .whereType<FullTranscript>()
              .every((u) => u.identity.timingTrust == TimingTrust.unverified),
          isTrue);
    });

    test('addon source needs an IMDb id', () {
      final source = AddonSource(
        search: (context, cancel) async => const <AddonCandidate>[],
        download: (candidate, cancel) async => null,
      );
      expect(source.appliesTo(_context), isTrue);
      expect(source.appliesTo(_context.copyWith(imdbId: 'x')), isFalse);
    });

    test('cache keeps exact timing only for the same file', () async {
      final root = await Directory.systemTemp.createTemp('orvix-cache-src');
      addTearDown(() => root.delete(recursive: true));
      final cues = transcript(20);
      final identity = const SourceIdentity(
          kind: 'embedded', locator: '2', timingTrust: TimingTrust.exact);
      await SourceCache(root).save(
        'title',
        SourceCacheEntry(
          transcriptId: identity.transcriptId(cues),
          cues: cues,
          timingTrust: TimingTrust.exact,
          sourceKind: 'embedded',
          sourceLocator: CacheSource.fileTag(_context),
        ),
      );
      final source = CacheSource(root: root, titleKey: 'title');
      final same =
          (await source.open(_context, CancelToken.none).toList()).single;
      expect((same as FullTranscript).identity.timingTrust, TimingTrust.exact);

      final other = _context.copyWith(releaseName: 'Test.Movie.2020.720p');
      final different =
          (await source.open(other, CancelToken.none).toList()).single;
      expect((different as FullTranscript).identity.timingTrust,
          TimingTrust.unverified);
      expect(different.cues, hasLength(20));
    });

    test('a track that was read in part only is not played from the cache',
        () async {
      final root = await Directory.systemTemp.createTemp('orvix-cache-src');
      addTearDown(() => root.delete(recursive: true));
      final source = CacheSource(root: root, titleKey: 'title');
      Future<void> save(String kind, List<NormalizedCue> cues,
              {required bool isWhole}) =>
          SourceCache(root).save(
            'title',
            SourceCacheEntry(
              transcriptId:
                  SourceIdentity(kind: kind, locator: '2').transcriptId(cues),
              cues: cues,
              timingTrust: TimingTrust.exact,
              sourceKind: kind,
              sourceLocator: CacheSource.fileTag(_context),
              isWhole: isWhole,
            ),
          );
      // A film that was resumed in the middle and watched to its end: its
      // first half would stay without a subtitle.
      await save('embedded', transcript(60).sublist(30), isWhole: false);
      final update =
          (await source.open(_context, CancelToken.none).toList()).single;
      expect((update as SourceFailed).notFound, isTrue);

      await save('embedded', transcript(20), isWhole: true);
      final whole =
          (await source.open(_context, CancelToken.none).toList()).single;
      expect((whole as FullTranscript).cues, hasLength(20));
    });

    test('cache miss reports not found', () async {
      final root = await Directory.systemTemp.createTemp('orvix-cache-src');
      addTearDown(() => root.delete(recursive: true));
      final update = (await CacheSource(root: root, titleKey: 'none')
              .open(_context, CancelToken.none)
              .toList())
          .single;
      expect(update, isA<SourceFailed>());
      expect((update as SourceFailed).notFound, isTrue);
    });

    test('MediaContext never prints URLs', () {
      expect(_context.toString(), isNot(contains('secret')));
      expect(_context.toString(), isNot(contains('http')));
    });
  });
}
