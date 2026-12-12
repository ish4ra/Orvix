import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orvix/models/media_item.dart';
import 'package:orvix/services/local_torrent_service.dart';
import 'package:orvix/services/source_provider_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _mb = 1024 * 1024;
final _hash = 'ab' * 20;

String _magnet(
  String hash, {
  List<String> trackers = const [],
  int? fileIdx,
}) {
  final parts = <String>[
    for (final tracker in trackers) 'tr=${Uri.encodeComponent(tracker)}',
    if (fileIdx != null) 'x-orvix-file-idx=$fileIdx',
  ];
  return 'magnet:?xt=urn:btih:$hash${parts.isEmpty ? '' : '&${parts.join('&')}'}';
}

SourceResult _copy(
  String provider, {
  String? hash,
  int? seeders,
  int? peers,
  int? fileIdx,
  String? fileName,
  List<String> trackers = const [],
  String? quality = '1080P',
  bool cached = false,
  String title = 'Movie.2024.1080p.WEB-DL.x264',
}) =>
    SourceResult(
      provider: provider,
      title: '👥 ${seeders ?? '—'} seeders  •  💾 1.37 GB\n$title',
      resource: _magnet(hash ?? _hash, trackers: trackers, fileIdx: fileIdx),
      isMagnet: true,
      sortMode: SourceSortMode.seeders,
      quality: quality,
      seeders: seeders,
      peers: peers,
      sizeBytes: 1400 * _mb,
      torrentFileIndex: fileIdx,
      fileNameHint: fileName,
      cached: cached,
    );

SourceResult _direct(String provider, String url) => SourceResult(
      provider: provider,
      title: 'Movie.2024.1080p.mp4',
      resource: url,
      isMagnet: false,
      sortMode: SourceSortMode.seeders,
      quality: '1080P',
      cached: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('mergeTorrentDuplicates', () {
    test('keeps the highest seeder and peer counts of all copies', () {
      final service = SourceProviderService();
      final merged = service.mergeTorrentDuplicates([
        _copy('Torrentio', seeders: 12, peers: 40, fileIdx: 0),
        _copy('Comet', seeders: 230, peers: 3),
        _copy('MediaFusion', seeders: null, peers: null),
      ]);

      expect(merged, hasLength(1));
      expect(merged.single.seeders, 230);
      expect(merged.single.peers, 40);
      final stats = merged.single.title.split('\n').first;
      expect(stats, contains('👥 230 seeders'));
      expect(stats, contains('🔗 40 peers'));
      expect(merged.single.title, endsWith('\nMovie.2024.1080p.WEB-DL.x264'));
    });

    test('unions trackers without duplicates, base copy first', () {
      final service = SourceProviderService();
      final merged = service.mergeTorrentDuplicates([
        _copy('Torrentio', seeders: 50, fileIdx: 2, trackers: [
          'udp://tracker.opentrackr.org:1337/announce',
          'udp://one.example:80/announce',
        ]),
        _copy('Comet', seeders: 60, trackers: [
          'UDP://TRACKER.OPENTRACKR.ORG:1337/announce',
          'udp://two.example:6969/announce',
        ]),
        _copy('AIOStreams', seeders: 10, trackers: [
          'udp://two.example:6969/announce',
          'http://three.example/announce?passkey=x&y=1',
        ]),
      ]).single;

      expect(SourceProviderService.magnetTrackers(merged.resource), [
        'udp://tracker.opentrackr.org:1337/announce',
        'udp://one.example:80/announce',
        'udp://two.example:6969/announce',
        'http://three.example/announce?passkey=x&y=1',
      ]);
      // The engine sees every tracker once, plus its own fallbacks.
      final engineTrackers =
          LocalTorrentService.trackerUrlsForMagnet(merged.resource);
      expect(
        engineTrackers.where((t) => t.toLowerCase().contains('opentrackr')),
        hasLength(1),
      );
      expect(engineTrackers, contains('http://three.example/announce?passkey=x&y=1'));
      // File routing survives on the merged magnet.
      expect(merged.resource, contains('x-orvix-file-idx=2'));
    });

    test('builds on the copy with a fileIdx and records every provider', () {
      final service = SourceProviderService();
      final merged = service.mergeTorrentDuplicates([
        _copy('Comet', seeders: 300),
        _copy('MediaFusion', seeders: 5, fileIdx: 4, fileName: 'Movie.mkv'),
        _copy('Torrentio', seeders: 90, fileName: 'Movie.mkv'),
      ]).single;

      expect(merged.provider, 'MediaFusion');
      expect(merged.torrentFileIndex, 4);
      expect(merged.fileNameHint, 'Movie.mkv');
      expect(merged.seeders, 300);
      expect(merged.mergedProviders, ['MediaFusion', 'Comet', 'Torrentio']);
    });

    test('prefers the richer copy when neither has a fileIdx', () {
      final service = SourceProviderService();
      final merged = service.mergeTorrentDuplicates([
        _copy('Comet', seeders: 40, quality: null),
        _copy('Torrentio', seeders: 20, fileName: 'Movie.2024.mkv'),
      ]).single;

      expect(merged.provider, 'Torrentio');
      expect(merged.fileNameHint, 'Movie.2024.mkv');
      expect(merged.seeders, 40);
    });

    test('a cached flag from any copy is kept', () {
      final service = SourceProviderService();
      final merged = service.mergeTorrentDuplicates([
        _copy('Torrentio', seeders: 1, fileIdx: 0),
        _copy('Comet', seeders: 1, cached: true),
      ]).single;
      expect(merged.cached, isTrue);
      expect(merged.title, startsWith('⚡ Cached'));
    });

    test('info hashes match regardless of letter case', () {
      final service = SourceProviderService();
      final merged = service.mergeTorrentDuplicates([
        _copy('Torrentio', hash: _hash.toUpperCase(), seeders: 1),
        _copy('Comet', hash: _hash, seeders: 2),
      ]);
      expect(merged, hasLength(1));
      expect(merged.single.seeders, 2);
    });

    test('different files of one torrent stay separate rows', () {
      final service = SourceProviderService();
      final input = [
        _copy('Torrentio', seeders: 80, fileIdx: 1),
        _copy('Torrentio', seeders: 80, fileIdx: 2),
        _copy('Comet', seeders: 81),
      ];
      final merged = service.mergeTorrentDuplicates(input);
      // The copy without an index could be either file: it is kept apart.
      expect(merged, hasLength(3));
      for (var i = 0; i < input.length; i++) {
        expect(merged[i], same(input[i]));
      }
    });

    test('direct links, debrid results and other torrents are untouched', () {
      final service = SourceProviderService();
      final direct = _direct('Torrentio RD', 'https://cdn.example.org/a.mp4');
      final sameUrlOtherProvider =
          _direct('Comet RD', 'https://cdn.example.org/a.mp4');
      final other = _copy('Comet', hash: 'cd' * 20, seeders: 9);
      final first = _copy('Torrentio', seeders: 3, fileIdx: 0);
      final second = _copy('MediaFusion', seeders: 7);
      final input = [direct, first, sameUrlOtherProvider, other, second];

      final merged = service.mergeTorrentDuplicates(input);

      expect(merged, hasLength(4));
      expect(merged[0], same(direct));
      expect(merged[1].seeders, 7);
      expect(merged[1].torrentFileIndex, 0);
      expect(merged[2], same(sameUrlOtherProvider));
      expect(merged[3], same(other));
      expect(merged[0].mergedProviders, isEmpty);
    });

    test('nothing to merge returns the same rows in the same order', () {
      final service = SourceProviderService();
      final input = [
        _copy('Torrentio', hash: 'aa' * 20, seeders: 1),
        _copy('Torrentio', hash: 'bb' * 20, seeders: 2),
      ];
      expect(service.mergeTorrentDuplicates(input), same(input));
    });

    test('a pin made on any provider copy still matches the merged row', () {
      final service = SourceProviderService();
      final cometCopy = _copy('Comet', seeders: 300, fileIdx: 0);
      final pinnedIdentity = service.sourceIdentity(cometCopy);
      final merged = service.mergeTorrentDuplicates([
        _copy('Torrentio', seeders: 5, fileIdx: 0, fileName: 'Movie.mkv'),
        cometCopy,
      ]).single;

      expect(merged.provider, 'Torrentio');
      expect(service.matchesPinned(merged, pinnedIdentity), isTrue);
      expect(
        service.matchesPinned(
          merged,
          service.sourceIdentity(_copy('Comet', hash: 'ef' * 20, fileIdx: 0)),
        ),
        isFalse,
      );
    });
  });

  group('resolve merges providers by info hash', () {
    const movie = MediaItem(
      id: 'tt1234567',
      kind: MediaKind.movie,
      title: 'Movie',
      year: '2024',
    );

    Map<String, Object?> stream({
      required int seeders,
      List<String> trackers = const [],
      int? fileIdx,
    }) =>
        <String, Object?>{
          'name': 'Provider\n1080p',
          'title': 'Movie.2024.1080p.WEB-DL.x264\nSeeders: $seeders Size: 1.4 GB',
          'infoHash': _hash,
          if (fileIdx != null) 'fileIdx': fileIdx,
          'sources': [for (final t in trackers) 'tracker:$t'],
        };

    test('one row per torrent with the best metadata of every copy', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'pikora_integrated_torrentio_url_v1': 'https://torrentio.example',
        'pikora_source_addons': <String>[
          'https://comet.example',
          'https://mediafusion.example',
        ],
        'orvix_recommended_source_pool_seeded_v1': true,
      });
      final client = MockClient((request) async {
        final host = request.url.host;
        final streams = switch (host) {
          'torrentio.example' => [
              stream(
                seeders: 15,
                fileIdx: 0,
                trackers: ['udp://a.example:1/announce'],
              ),
            ],
          'comet.example' => [
              stream(
                seeders: 240,
                trackers: [
                  'udp://a.example:1/announce',
                  'udp://b.example:2/announce',
                ],
              ),
            ],
          _ => [
              stream(seeders: 99, trackers: ['udp://c.example:3/announce']),
              <String, Object?>{
                'name': 'Direct',
                'title': 'Movie.2024.1080p.mp4',
                'url': 'https://cdn.example.org/movie.mp4',
              },
            ],
        };
        return http.Response(
          jsonEncode(<String, Object?>{'streams': streams}),
          200,
        );
      });
      final service = SourceProviderService(client: client);

      final results = await service.resolve(movie, includeLowQuality: true);

      final torrents = results.where((r) => r.isMagnet).toList();
      expect(torrents, hasLength(1));
      final merged = torrents.single;
      expect(merged.provider, 'Torrentio');
      expect(merged.torrentFileIndex, 0);
      expect(merged.seeders, 240);
      expect(merged.mergedProviders, ['Torrentio', 'Comet', 'MediaFusion']);
      expect(SourceProviderService.magnetTrackers(merged.resource), [
        'udp://a.example:1/announce',
        'udp://b.example:2/announce',
        'udp://c.example:3/announce',
      ]);
      expect(results.where((r) => !r.isMagnet), hasLength(1));
    });
  });

  test('the long-dead openbittorrent tracker is no longer a fallback', () {
    expect(
      LocalTorrentService.fallbackTrackers
          .where((t) => t.contains('openbittorrent')),
      isEmpty,
    );
    expect(LocalTorrentService.fallbackTrackers, [
      'udp://tracker.opentrackr.org:1337/announce',
      'udp://open.stealth.si:80/announce',
      'udp://exodus.desync.com:6969/announce',
      'udp://tracker.torrent.eu.org:451/announce',
    ]);
  });
}
