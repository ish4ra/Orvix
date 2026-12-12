// AI Sinhala V2 Phase 4, end to end through AiSubtitleController: play,
// a racing transcript acquisition, anchor alignment, streaming Sinhala, a
// timeline swap that re-translates nothing, a seek and dispose. Sources,
// provider, clock and time are fakes; nothing touches the network.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/acquire/media_context.dart';
import 'package:orvix/ai_subtitles/acquire/sources/transcript_source.dart';
import 'package:orvix/ai_subtitles/ai_subtitle_controller.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/render/mpv_ai_subtitle_v2.dart';
import 'package:orvix/ai_subtitles/render/sinhala_subtitle_layer.dart';
import 'package:orvix/ai_subtitles/schedule/session_state.dart';
import 'package:orvix/ai_subtitles/store/store_files.dart';
import 'package:orvix/ai_subtitles/translate/contract/prompt_builder.dart';
import 'package:orvix/ai_subtitles/translate/provider_registry.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:orvix/models/media_item.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/alignment_fixtures.dart';
import 'fakes/fake_playback_clock.dart';
import 'fakes/fake_transcript_source.dart';
import 'fakes/manual_time_source.dart';
import 'fakes/scripted_provider.dart';

const SourceIdentity _addonIdentity = SourceIdentity(
  kind: 'addon',
  locator: 'OpenSubtitles v3:1',
  timingTrust: TimingTrust.unverified,
);

const SourceIdentity _embeddedIdentity = SourceIdentity(
  kind: 'embedded',
  locator: '1002',
  timingTrust: TimingTrust.exact,
);

class _Harness {
  _Harness() : time = ManualTimeSource() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    clock = FakePlaybackClock(time: time);
    provider = ScriptedProvider();
    embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
    addon = FakeTranscriptSource(
      'addon',
      tier: SourceTier.fallback,
      trust: TimingTrust.unverified,
    );
    controller = AiSubtitleController(
      preferences: V2EnginePreferences(),
      providerResolver: (_) async => ResolvedProvider(
        provider: provider,
        config: ProviderRegistry.gemini,
      ),
      storeRoot: () async => null,
      timerFactory: manualTimers(time),
      monotonicNow: () => time.now,
      transcriptSources: (request) {
        requests.add(request);
        return <TranscriptSource>[embedded, addon];
      },
      resolverTimerFactory: (delay, callback) =>
          time.schedule(delay, callback).cancel,
    );
  }

  final ManualTimeSource time;
  late final FakePlaybackClock clock;
  late final ScriptedProvider provider;
  late final FakeTranscriptSource embedded;
  late final FakeTranscriptSource addon;
  late final AiSubtitleController controller;
  final List<AcquisitionRequest> requests = <AcquisitionRequest>[];

  /// English already sent to the provider.
  Set<String> get sentEnglish => <String>{
        for (final call in provider.calls)
          for (final item in call.request.items) item.english,
      };

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await pumpEventQueue();
    }
  }

  /// Answers every open provider call until none is left.
  Future<void> translateAll() async {
    for (var round = 0; round < 50; round++) {
      await settle();
      final open = provider.open;
      if (open.isEmpty) return;
      for (final call in open) {
        call.replyAll();
      }
    }
  }
}

MediaContext _media() => MediaContext(
      mediaUrl: 'http://127.0.0.1:11470/'
          '0123456789abcdef0123456789abcdef01234567/2',
      title: 'Test',
      imdbId: 'tt0000042',
      streamServerBaseUrl: 'http://127.0.0.1:11470',
      infoHash: '0123456789abcdef0123456789abcdef01234567',
      fileIndex: 2,
      mediaDuration: const Duration(minutes: 4),
    );

String _textAt(AiSubtitleController controller, Duration position) => controller
    .displayAt(position)
    .map((cue) => (cue.sinhala ?? cue.source).text)
    .join(' / ');

void main() {
  group('AiSubtitleController acquisition, end to end', () {
    test(
        'play, race, align, stream Sinhala, swap timelines without '
        're-translating, seek, dispose', () async {
      final h = _Harness();
      // An online transcript made for another release: 1.2 s late.
      final online = transcript(60);
      const offset = Duration(milliseconds: -1200);

      h.controller.attachClock(h.clock);
      h.clock.play();
      final started = h.controller.startSession(
        mediaIdentity: 'movie:tt0000042',
        metadata: const TitleMetadata(title: 'Test'),
        media: _media(),
      );
      // The race starts while the session (and the player) is still opening.
      await h.settle();
      expect(h.requests, hasLength(1));
      expect(h.requests.single.titleKey, titleKeyFor('movie:tt0000042'));
      expect(h.embedded.opened, isTrue);
      expect(h.addon.opened, isFalse);
      await started;
      expect(h.controller.snapshot.phase, AiSubtitleSessionPhase.acquiring);

      // The exact tier gets its grace before online sources start.
      h.time.advance(const Duration(milliseconds: 600));
      await h.settle();
      expect(h.addon.opened, isTrue);

      // 1. The online transcript arrives first: shown at once, unverified.
      h.addon.emit(
          FullTranscript('addon', cues: online, identity: _addonIdentity));
      await h.settle();
      expect(h.controller.snapshot.timingTrust, TimingTrust.unverified);
      expect(h.controller.snapshot.needsManualSync, isTrue);
      expect(h.provider.calls, isNotEmpty);

      // 2. Sinhala streams in.
      await h.translateAll();
      final firstScheduler = h.controller.scheduler;
      final translated = h.sentEnglish;
      expect(translated, contains(online.first.text));
      final sinhalaFirst = _textAt(h.controller, online.first.start);
      expect(sinhalaFirst, isNotEmpty);
      expect(sinhalaFirst, isNot(contains('team moves')));
      final callsBefore = h.provider.calls.length;

      // 3. Embedded anchors align the online transcript: a new timeline.
      h.embedded.emit(CueChunk(
        'embedded',
        cues: anchorsFor(online, <int>[0, 3, 6, 9, 12, 15, 18, 21, 24, 27],
            offset: offset),
        identity: _embeddedIdentity,
        coveredFrom: Duration.zero,
        coveredTo: const Duration(seconds: 110),
      ));
      await h.settle();
      expect(h.controller.snapshot.timingTrust, TimingTrust.aligned);
      expect(h.controller.snapshot.needsManualSync, isFalse);
      // A new timeline, translated by a new scheduler.
      expect(identical(h.controller.scheduler, firstScheduler), isFalse);
      // An aligned transcript that covers the title stops extraction.
      expect(h.embedded.cancelled, isTrue);
      expect(h.addon.cancelled, isTrue);
      expect(h.controller.sourceResolver!.isCovered, isTrue);

      // 4. Nothing already translated is sent again; the Sinhala moved.
      await h.translateAll();
      final resent = <String>{
        for (final call in h.provider.calls.skip(callsBefore))
          for (final item in call.request.items) item.english,
      }.intersection(translated);
      expect(resent, isEmpty);
      final shifted = online.first.start + offset;
      expect(_textAt(h.controller, shifted), sinhalaFirst);
      expect(
        _textAt(h.controller,
            online.first.end + offset + const Duration(milliseconds: 100)),
        isNot(sinhalaFirst),
      );

      // 5. Seek far ahead: Sinhala follows there too.
      final target = online[50].start + offset;
      h.clock.seek(target + const Duration(milliseconds: 200));
      h.time.advance(const Duration(milliseconds: 300));
      await h.translateAll();
      final atTarget =
          _textAt(h.controller, target + const Duration(milliseconds: 500));
      expect(atTarget, isNotEmpty);
      expect(atTarget, isNot(contains('team moves')));

      // 6. Dispose: nothing keeps running.
      final resolver = h.controller.sourceResolver!;
      h.controller.dispose();
      await h.settle();
      expect(resolver.runningSourceIds, isEmpty);
      expect(h.provider.open.every((call) => call.cancelled), isTrue);
    });

    test('a bitmap-only track is surfaced and starts online sources at once',
        () async {
      final h = _Harness();
      h.controller.attachClock(h.clock);
      await h.controller.startSession(
        mediaIdentity: 'movie:tt0000042',
        media: _media(),
      );
      await h.settle();
      expect(h.addon.opened, isFalse);
      h.embedded.emit(const BitmapTrackDetected(
        'embedded',
        codec: 'hdmv_pgs_subtitle',
        trackIndex: 1001,
        language: 'eng',
      ));
      await h.settle();
      expect(h.controller.snapshot.bitmapTrackDetected, isTrue);
      expect(h.addon.opened, isTrue);
      h.controller.dispose();
    });

    test('nothing found: the HUD says so instead of preparing forever',
        () async {
      final h = _Harness();
      h.controller.attachClock(h.clock);
      await h.controller.startSession(
        mediaIdentity: 'movie:tt0000042',
        media: _media(),
      );
      await h.settle();
      h.embedded.emit(const SourceFailed('embedded',
          reason: 'no text track', notFound: true));
      await h.embedded.finish();
      await h.settle();
      expect(h.addon.opened, isTrue);
      await h.addon.finish();
      await h.settle();
      final snapshot = h.controller.snapshot;
      expect(snapshot.acquisitionExhausted, isTrue);
      expect(aiSubtitleHudText(snapshot), 'සිංහල • no English subtitles found');
      h.controller.dispose();
    });

    test('a new session stops the previous race and drops its results',
        () async {
      final h = _Harness();
      h.controller.attachClock(h.clock);
      await h.controller.startSession(
        mediaIdentity: 'movie:tt0000042',
        media: _media(),
      );
      await h.settle();
      final oldEmbedded = h.embedded;
      await h.controller.startSession(mediaIdentity: 'movie:tt0000043');
      await h.settle();
      expect(oldEmbedded.cancelled, isTrue);
      expect(h.controller.sourceResolver, isNull);
      expect(h.requests, hasLength(1));
      h.controller.dispose();
    });

    test('without a MediaContext nothing is acquired (Phase 3 behaviour)',
        () async {
      final h = _Harness();
      h.controller.attachClock(h.clock);
      await h.controller.startSession(mediaIdentity: 'movie:tt0000042');
      await h.settle();
      expect(h.requests, isEmpty);
      expect(h.embedded.opened, isFalse);
      expect(h.controller.sourceResolver, isNull);
      h.controller.dispose();
    });
  });

  group('MpvAiSubtitleV2.mediaContextFor', () {
    test('Free P2P: the stream engine, info hash and file index', () {
      final media = MpvAiSubtitleV2.mediaContextFor(
        url: 'http://127.0.0.1:11470/'
            '0123456789ABCDEF0123456789abcdef01234567/3',
        title: 'Fallback',
        item: const MediaItem(
          id: 'tt0000042',
          kind: MediaKind.series,
          title: 'Show',
          year: '2020',
        ),
        episode: const EpisodeItem(
          id: 'tt0000042:1:2',
          season: 1,
          episode: 2,
          title: 'Pilot',
        ),
        releaseHint: 'Show.S01E02.1080p',
      );
      expect(media.isLocalP2p, isTrue);
      expect(media.streamServerBaseUrl, 'http://127.0.0.1:11470');
      expect(media.infoHash, '0123456789abcdef0123456789abcdef01234567');
      expect(media.fileIndex, 3);
      expect(media.originalDebridUrl, isNull);
      expect(media.imdbId, 'tt0000042');
      expect(media.title, 'Show');
      expect(media.year, 2020);
      expect(media.kind, 'series');
      expect(media.season, 1);
      expect(media.episode, 2);
      expect(media.releaseName, 'Show.S01E02.1080p');
    });

    test('debrid behind the engine proxy: the provider URL is the object', () {
      final remote = 'https://cdn.example.test/dl/abc/movie.mkv?token=x';
      final media = MpvAiSubtitleV2.mediaContextFor(
        url: Uri.parse('http://127.0.0.1:11470/proxy/')
            .replace(queryParameters: <String, String>{'d': remote}).toString(),
        title: 'Movie',
      );
      expect(media.isLocalP2p, isFalse);
      expect(media.streamServerBaseUrl, 'http://127.0.0.1:11470');
      expect(media.remoteObjectUrl, remote);
      expect(media.imdbId, isNull);
    });

    test('a direct URL with an AI source URL', () {
      final media = MpvAiSubtitleV2.mediaContextFor(
        url: 'https://cdn.example.test/play.mkv',
        aiSourceUrl: 'https://cdn.example.test/original.mkv',
        title: 'Movie',
        item: const MediaItem(
          id: 'custom:1',
          kind: MediaKind.movie,
          title: 'Movie',
        ),
      );
      expect(media.streamServerBaseUrl, isNull);
      expect(media.remoteObjectUrl, 'https://cdn.example.test/original.mkv');
      expect(media.imdbId, isNull);
    });
  });
}
