import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orvix/models/media_item.dart';
import 'package:orvix/screens/details_screen.dart';
import 'package:orvix/services/catalog_service.dart';
import 'package:orvix/services/cloud_preferences_service.dart';
import 'package:orvix/services/free_p2p_live_probe_service.dart';
import 'package:orvix/services/local_torrent_service.dart';
import 'package:orvix/services/media_state_service.dart';
import 'package:orvix/services/pikpak_service.dart';
import 'package:orvix/services/pikpak_transfer_service.dart';
import 'package:orvix/services/playback_service.dart';
import 'package:orvix/services/source_provider_service.dart';
import 'package:orvix/services/torbox_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Desktop Free P2P Normal Play: the live check starts on the first provider
// answers instead of waiting for the slowest provider, the whole check stays
// inside its 20-second budget even when a probe hangs, and one play action
// checks the cloud/debrid accounts once.

const _mb = 1024 * 1024;

SourceResult _torrent(String name, {int seeders = 50, String? provider}) =>
    SourceResult(
      provider: provider ?? 'Torrentio',
      title: name,
      resource:
          'magnet:?xt=urn:btih:${name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '').padRight(40, '0')}',
      isMagnet: true,
      sortMode: SourceSortMode.seeders,
      quality: '1080P',
      seeders: seeders,
      sizeBytes: 1200 * _mb,
      torrentFileIndex: 0,
    );

LocalTorrentProbeResult _live() => const LocalTorrentProbeResult(
      playableNow: true,
      bytesReceived: _mb,
      elapsed: Duration(seconds: 1),
      firstByteLatency: Duration(milliseconds: 300),
      peers: 12,
      connections: 8,
      downloadSpeedBytesPerSecond: 3.0 * _mb,
      sampleWindowsPassed: 2,
      metadataElapsed: Duration(milliseconds: 800),
    );

const _dead = LocalTorrentProbeResult(
  playableNow: false,
  bytesReceived: 0,
  elapsed: Duration.zero,
  firstByteLatency: null,
  peers: 0,
  connections: 0,
  downloadSpeedBytesPerSecond: 0,
  sampleWindowsPassed: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('early start on the first provider answers', () {
    test('later batches take in sources that arrived meanwhile', () async {
      final sources = SourceProviderService();
      final fast = [
        for (var i = 0; i < 4; i++) _torrent('Fast.$i', seeders: 20 + i),
      ];
      final slowArrival = _torrent('Slow.Provider.Best', seeders: 400,
          provider: 'MediaFusion');
      var known = [...fast];
      final probed = <String>[];
      final probe = FreeP2pLiveProbeService(probeRunner: (source) async {
        probed.add(source.title);
        // The slow provider answers while the first batch is probing.
        if (probed.length == 1) known = [...fast, slowArrival];
        return source.title == slowArrival.title ? _live() : _dead;
      });

      final chosen = await probe.probeBestCandidate(
        fast,
        sources,
        latestResults: () => known,
      );

      // The first batch came from the first answers only.
      expect(probed.take(3), everyElement(startsWith('Fast.')));
      // The newly arrived best source was checked in this same round and won.
      expect(probed, contains(slowArrival.title));
      expect(chosen, same(slowArrival));
    });

    test('without latestResults the check is exactly as before', () async {
      final sources = SourceProviderService();
      final results = [
        for (var i = 0; i < 9; i++) _torrent('Only.$i', seeders: 10 + i),
      ];
      Future<List<String>> run({bool withLatest = false}) async {
        final probed = <String>[];
        final probe = FreeP2pLiveProbeService(probeRunner: (source) async {
          probed.add(source.title);
          return _dead;
        });
        await probe.probeBestCandidate(
          results,
          sources,
          latestResults: withLatest ? () => results : null,
        );
        return probed;
      }

      final before = await run();
      expect(before, hasLength(9), reason: 'shortlist 6 + expansion 3');
      // Unchanged provider answers give the same probe order either way.
      expect(await run(withLatest: true), before);
    });
  });

  testWidgets(
      'desktop Play starts the live check while a slow provider is pending',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'pikora_integrated_torrentio_url_v1': 'https://torrentio.example',
      'pikora_source_addons': <String>['https://mediafusion.example'],
      'orvix_recommended_source_pool_seeded_v1': true,
    });
    final slow = Completer<void>();
    final providers = MockClient((request) async {
      if (request.url.host != 'torrentio.example') {
        await slow.future;
        return http.Response(jsonEncode({'streams': []}), 200);
      }
      return http.Response(_providerBody, 200);
    });
    // The engine holds every torrent it is asked to create: a create means
    // the live check has started.
    final creates = <Completer<http.Response>>[];
    final engine = MockClient((request) async {
      if (request.url.path == '/create') {
        final held = Completer<http.Response>();
        creates.add(held);
        return held.future;
      }
      return http.Response('{}', 200);
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        home: DetailsScreen(
          item: _movie,
          catalog: _OfflineCatalog(),
          pikpak: _PikPak(),
          transfer: PikPakTransferService(),
          sources: SourceProviderService(client: providers),
          torbox: _TorBox(),
          cloudPreferences: CloudPreferencesService(),
          playback: _FakePlayback(),
          mediaState: MediaStateService(),
        ),
      ));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // FilledButton.icon is a private subclass on older Flutter releases.
      await tester.tap(
        find.ancestor(
          of: find.text('Play'),
          matching: find.bySubtype<FilledButton>(),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 4)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(slow.isCompleted, isFalse);
      expect(creates, isNotEmpty,
          reason: 'the check began on the first provider answer');

      slow.complete();
      for (final held in creates) {
        if (!held.isCompleted) held.complete(http.Response('stopped', 500));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 30));
    }, () => engine);
  });

  group('20-second budget is enforced inside a batch', () {
    testWidgets('a hanging probe cannot push the check past the budget',
        (tester) async {
      final sources = SourceProviderService();
      final hang = Completer<LocalTorrentProbeResult>();
      final results = [
        _torrent('Hangs', seeders: 300),
        _torrent('Live', seeders: 200),
        _torrent('Dead', seeders: 100),
        _torrent('Later', seeders: 90),
      ];
      final probed = <String>[];
      final probe = FreeP2pLiveProbeService(probeRunner: (source) {
        probed.add(source.title);
        if (source.title == 'Hangs') return hang.future;
        // Live, but not strong enough to end the check early.
        return Future<LocalTorrentProbeResult>.delayed(
          const Duration(seconds: 2),
          () => source.title == 'Live'
              ? const LocalTorrentProbeResult(
                  playableNow: true,
                  bytesReceived: _mb,
                  elapsed: Duration(seconds: 2),
                  firstByteLatency: Duration(milliseconds: 2400),
                  peers: 2,
                  connections: 2,
                  downloadSpeedBytesPerSecond: 400 * 1024,
                  sampleWindowsPassed: 1,
                )
              : _dead,
        );
      });

      SourceResult? chosen;
      var finished = false;
      unawaited(probe.probeBestCandidate(results, sources).then((value) {
        chosen = value;
        finished = true;
      }));

      await tester.pump(const Duration(seconds: 19, milliseconds: 900));
      expect(finished, isFalse);
      await tester.pump(const Duration(milliseconds: 200));
      expect(finished, isTrue,
          reason: 'the batch with the hanging probe is not waited for');
      expect(chosen?.title, 'Live');
      // The budget was spent, so the last candidate never started.
      expect(probed, isNot(contains('Later')));
      // The hanging probe is still shown as being checked, and its result is
      // kept when it does finish.
      expect(probe.healthFor(results[0])?.state, FreeP2pHealthState.checking);
      hang.complete(_dead);
      await tester.pump();
      expect(probe.resultFor(results[0]), isNotNull);
      expect(probe.healthFor(results[0])?.state,
          isNot(FreeP2pHealthState.checking));
    });

    testWidgets('without a hanging probe the result and timing are unchanged',
        (tester) async {
      final sources = SourceProviderService();
      final probe = FreeP2pLiveProbeService(
        probeRunner: (source) => Future<LocalTorrentProbeResult>.delayed(
          const Duration(seconds: 3),
          _live,
        ),
      );
      SourceResult? chosen;
      unawaited(probe
          .probeBestCandidate([_torrent('Quick')], sources)
          .then((value) => chosen = value));
      await tester.pump(const Duration(seconds: 3));
      expect(chosen?.title, 'Quick');
      // The budget timer was cancelled: testWidgets fails on a pending one.
    });
  });

  group('one cloud/debrid check per play action', () {
    testWidgets('Find Sources reads each account once', (tester) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final pikpak = _PikPak();
      final torbox = _TorBox();
      final engine = MockClient((request) async {
        if (request.url.path == '/create') {
          return http.Response('stopped', 500);
        }
        return http.Response('{}', 200);
      });

      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
          home: DetailsScreen(
            item: _movie,
            catalog: _OfflineCatalog(),
            pikpak: pikpak,
            transfer: PikPakTransferService(),
            sources: SourceProviderService(client: _provider()),
            torbox: torbox,
            cloudPreferences: CloudPreferencesService(),
            playback: _FakePlayback(),
            mediaState: MediaStateService(),
          ),
        ));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        pikpak.signedInReads = 0;
        torbox.connectedReads = 0;
        await tester.tap(find.text('Find Sources'));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Choose source'), findsOneWidget);
        expect(pikpak.signedInReads, 1);
        expect(torbox.connectedReads, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 10));
      }, () => engine);
    });
  });
}

const _movie = MediaItem(
  id: 'tt0499549',
  kind: MediaKind.movie,
  title: 'Trigger',
  year: '2025',
);

final _providerBody = jsonEncode({
  'streams': [
    {
      'name': 'Torrentio\n1080p',
      'title': 'Trigger.2025.1080p.WEB-DL.x264-GROUP\n'
          'Seeders: 140 Size: 2.1 GB',
      'infoHash': 'c' * 40,
      'fileIdx': 0,
    },
  ],
});

MockClient _provider() =>
    MockClient((request) async => http.Response(_providerBody, 200));

class _OfflineCatalog implements CatalogService {
  @override
  Future<MediaItem?> details(MediaItem item) async => item;

  @override
  Future<void> prefetchDetails(MediaItem item) async {}

  @override
  MediaItem? peekDetails(MediaItem item) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _PikPak implements PikPakService {
  int signedInReads = 0;

  @override
  Future<List<PikPakFile>> listFiles({String parentId = ''}) async =>
      const <PikPakFile>[];

  @override
  Future<bool> get isSignedIn async {
    signedInReads++;
    return false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _TorBox implements TorBoxService {
  int connectedReads = 0;

  @override
  Future<List<TorBoxItem>> listTorrents({bool fresh = false}) async =>
      const <TorBoxItem>[];

  @override
  Future<bool> get isConnected async {
    connectedReads++;
    return false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakePlayback implements PlaybackService {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
