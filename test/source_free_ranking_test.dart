import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/services/source_provider_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

SourceResult torrent({
  required String name,
  required int seeders,
  int? peers,
  required int sizeBytes,
  String quality = '1080P',
  bool exactFile = false,
  int? fileIdx,
  String releaseQuality = 'WEB-DL',
}) {
  return SourceResult(
    provider: 'Torrentio',
    title: name,
    resource:
        'magnet:?xt=urn:btih:${name.replaceAll(RegExp(r'[^A-Za-z0-9]'), '')}',
    isMagnet: true,
    sortMode: SourceSortMode.seeders,
    quality: quality,
    releaseQuality: releaseQuality,
    seeders: seeders,
    peers: peers,
    sizeBytes: sizeBytes,
    fileNameHint: exactFile ? name : null,
    torrentFileIndex: fileIdx,
  );
}

SourceResult unknownSeeds({
  required String name,
  required int sizeBytes,
  int? fileIdx,
}) {
  return SourceResult(
    provider: 'Torrentio',
    title: name,
    resource:
        'magnet:?xt=urn:btih:${name.replaceAll(RegExp(r'[^A-Za-z0-9]'), '')}',
    isMagnet: true,
    sortMode: SourceSortMode.seeders,
    quality: '1080P',
    sizeBytes: sizeBytes,
    torrentFileIndex: fileIdx,
  );
}

const _mb = 1024 * 1024;
const _gb = 1024 * _mb;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('Free prefers efficient viable source over huge highly seeded source', () {
    final service = SourceProviderService();
    final efficient = torrent(
      name: 'Prison.Break.S01E01.1080p.WEB-DL.x264',
      seeders: 12,
      sizeBytes: 620 * 1024 * 1024,
    );
    final huge = torrent(
      name: 'Prison.Break.S01E01.2160p.REMUX',
      seeders: 120,
      sizeBytes: 9 * 1024 * 1024 * 1024,
      quality: '2160P',
    );

    final ranked = service.sortForFreeStreaming([huge, efficient]);

    expect(ranked.first, same(efficient));
  });

  test('Free prefers a much healthier 720p swarm over a weaker 1080p swarm', () {
    final service = SourceProviderService();
    final weaker1080 = torrent(
      name: 'Prison.Break.S01E01.1080p.WEB-DL.x264',
      seeders: 9,
      sizeBytes: 650 * 1024 * 1024,
    );
    final healthy720 = torrent(
      name: 'Prison.Break.S01E01.720p.WEB-DL.x264',
      seeders: 55,
      sizeBytes: 720 * 1024 * 1024,
      quality: '720P',
    );

    final ranked = service.sortForFreeStreaming([weaker1080, healthy720]);

    expect(ranked.first, same(healthy720));
  });

  test('Free prefers practical healthy 720p over a heavy 1080p torrent', () {
    final service = SourceProviderService();
    final heavy1080 = torrent(
      name: 'The.Dark.Knight.2008.1080p.BluRay.x264.AAC',
      seeders: 2000,
      sizeBytes: 8 * 1024 * 1024 * 1024,
      exactFile: true,
    );
    final practical720 = torrent(
      name: 'The.Dark.Knight.2008.720p.BluRay.x264.AAC',
      seeders: 120,
      sizeBytes: 1100 * 1024 * 1024,
      quality: '720P',
      exactFile: true,
    );

    final ranked =
        service.sortForFreeStreaming([heavy1080, practical720]);

    expect(ranked.first, same(practical720));
  });

  test('Free recent success can break a healthy-swarm tie without hiding current health', () async {
    final service = SourceProviderService();
    final knownGood = torrent(
      name: 'Known.Good.720p.x264',
      seeders: 12,
      sizeBytes: 700 * 1024 * 1024,
      quality: '720P',
    );
    final healthier = torrent(
      name: 'Healthier.1080p.x264',
      seeders: 55,
      sizeBytes: 700 * 1024 * 1024,
    );

    await service.recordPlaybackOutcome(knownGood, success: true);
    final ranked = service.sortForFreeStreaming([healthier, knownGood]);

    // Both swarms are currently viable. A recent successful startup is useful
    // evidence for Free P2P and may outrank the larger reported swarm.
    expect(ranked.first, same(knownGood));
    expect(service.assessFreePlayback(knownGood).label, isNot('WORKED BEFORE'));
  });

  test('Free ignores resolution when playability signals are otherwise equal', () {
    final service = SourceProviderService();
    final low = torrent(
      name: 'A.Portable.480p.x264.AAC',
      seeders: 25,
      sizeBytes: 700 * 1024 * 1024,
      quality: '480P',
    );
    final high = torrent(
      name: 'Z.Portable.1080p.x264.AAC',
      seeders: 25,
      sizeBytes: 700 * 1024 * 1024,
      quality: '1080P',
    );

    final ranked = service.sortForFreeStreaming([high, low]);

    // Resolution contributes no Free-P2P score. The deterministic title
    // tie-break decides this pair, proving 1080p gets no priority bonus.
    expect(ranked.first, same(low));
  });

  test('Free demotes an exact release that failed recently', () async {
    final service = SourceProviderService();
    final failed = torrent(
      name: 'Failed.1080p',
      seeders: 80,
      sizeBytes: 650 * 1024 * 1024,
    );
    final alternative = torrent(
      name: 'Alternative.720p',
      seeders: 25,
      sizeBytes: 700 * 1024 * 1024,
      quality: '720P',
    );

    await service.recordPlaybackOutcome(
      failed,
      success: false,
      reason: 'stream timed out • speed: 90 KB/s',
    );
    final ranked = service.sortForFreeStreaming([failed, alternative]);

    expect(ranked.first, same(alternative));
    expect(service.assessFreePlayback(failed).label, 'SLOW / STALLED');
  });

  test('Free does not put a zero-seed small file above a viable swarm', () {
    final service = SourceProviderService();
    final dead = torrent(
      name: 'Dead.Small.Source',
      seeders: 0,
      sizeBytes: 600 * 1024 * 1024,
    );
    final viable = torrent(
      name: 'Viable.Source',
      seeders: 4,
      sizeBytes: 2 * 1024 * 1024 * 1024,
    );

    final ranked = service.sortForFreeStreaming([dead, viable]);

    expect(ranked.first, same(viable));
  });

  test('Free keeps provider peers separate from complete seeders', () {
    final service = SourceProviderService();
    final oneSeed = torrent(
      name: 'One.Real.Seed',
      seeders: 1,
      peers: 0,
      sizeBytes: 900 * 1024 * 1024,
    );
    final peerOnly = torrent(
      name: 'Peer.Only.Swarm',
      seeders: 0,
      peers: 200,
      sizeBytes: 900 * 1024 * 1024,
    );

    final ranked = service.sortForFreeStreaming([peerOnly, oneSeed]);

    // A complete seed is stronger static availability evidence than any raw
    // peer count. Live probing can still promote the peer-only swarm later if
    // it proves that the required pieces are actually available.
    expect(ranked.first, same(oneSeed));
  });

  test('Free still lets a peer-only swarm outrank a completely dead source', () {
    final service = SourceProviderService();
    final dead = torrent(
      name: 'No.Swarm',
      seeders: 0,
      peers: 0,
      sizeBytes: 900 * 1024 * 1024,
    );
    final peerOnly = torrent(
      name: 'Peer.Only.But.Active',
      seeders: 0,
      peers: 8,
      sizeBytes: 900 * 1024 * 1024,
    );

    final ranked = service.sortForFreeStreaming([dead, peerOnly]);

    expect(ranked.first, same(peerOnly));
    expect(service.assessFreePlayback(peerOnly).label, 'PEER-ONLY');
    expect(service.assessFreePlayback(dead).label, 'NO SWARM');
  });

  test('Seeder parser no longer aliases provider peer fields to seeds', () {
    final source =
        File('lib/services/source_provider_service.dart').readAsStringSync();
    final start = source.indexOf('int? _guessSeeders');
    final end = source.indexOf('int? _guessPeers', start);
    expect(start, greaterThanOrEqualTo(0));
    expect(end, greaterThan(start));
    final seederParser = source.substring(start, end);

    expect(seederParser, isNot(contains("raw['peers']")));
    expect(seederParser, isNot(contains("hints['peers']")));
    expect(seederParser, isNot(contains(r'\bpeers?')));
  });

  group('swarm health outweighs file hints and codec naming', () {
    test('a 200-seed torrent without fileIdx beats a 1-seed one with fileIdx',
        () {
      final service = SourceProviderService();
      final healthy = torrent(
        name: 'Healthy.Swarm.1080p.WEB-DL',
        seeders: 200,
        sizeBytes: 1400 * _mb,
      );
      final oneSeed = torrent(
        name: 'One.Seed.1080p.WEB-DL.x264.AAC',
        seeders: 1,
        sizeBytes: 1400 * _mb,
        exactFile: true,
        fileIdx: 3,
      );

      expect(service.sortForFreeStreaming([oneSeed, healthy]).first,
          same(healthy));
      expect(service.sortForFreeStreaming([healthy, oneSeed]).first,
          same(healthy));
    });

    test('a 200-seed x265 torrent beats a 3-seed x264 torrent', () {
      final service = SourceProviderService();
      final x265 = torrent(
        name: 'Movie.2024.1080p.WEB-DL.x265',
        seeders: 200,
        sizeBytes: 1400 * _mb,
      );
      final x264 = torrent(
        name: 'Movie.2024.1080p.WEB-DL.x264.AAC',
        seeders: 3,
        sizeBytes: 1400 * _mb,
        fileIdx: 0,
      );

      expect(service.sortForFreeStreaming([x264, x265]).first, same(x265));
    });

    test('no weak swarm beats or ties a 150+ seed swarm on hints alone', () {
      final service = SourceProviderService();
      const names = <String>[
        'Release.1080p.WEB-DL',
        'Release.1080p.WEB-DL.x264',
        'Release.1080p.WEB-DL.x264.AAC',
        'Release.1080p.WEB-DL.x265',
        'Release.1080p.WEB-DL.HEVC.DTS-HD',
      ];
      for (final weakSeeds in const [1, 2, 3]) {
        for (final strongSeeds in const [150, 200, 500]) {
          for (final weakName in names) {
            for (final strongName in names) {
              for (final weakExact in const [true, false]) {
                for (final strongExact in const [true, false]) {
                  final weak = torrent(
                    name: 'Weak.$weakName',
                    seeders: weakSeeds,
                    sizeBytes: 2 * _gb,
                    fileIdx: weakExact ? 1 : null,
                  );
                  final strong = torrent(
                    name: 'Strong.$strongName',
                    seeders: strongSeeds,
                    sizeBytes: 2 * _gb,
                    fileIdx: strongExact ? 1 : null,
                  );
                  final weakScore =
                      service.freeStreamingFactors(weak)['score']!;
                  final strongScore =
                      service.freeStreamingFactors(strong)['score']!;
                  expect(strongScore, greaterThan(weakScore),
                      reason: '$strongSeeds seeds "$strongName" '
                          '(exact: $strongExact) vs $weakSeeds seeds '
                          '"$weakName" (exact: $weakExact)');
                }
              }
            }
          }
        }
      }
    });

    test('a healthy 1080p swarm beats a 45 GB weak-swarm 4K remux', () {
      final service = SourceProviderService();
      final healthy1080 = torrent(
        name: 'Movie.2024.1080p.WEB-DL.x265',
        seeders: 60,
        sizeBytes: 2200 * _mb,
      );
      final remux = torrent(
        name: 'Movie.2024.2160p.BluRay.REMUX.x264.AAC',
        seeders: 20,
        sizeBytes: 45 * _gb,
        quality: '2160P',
        releaseQuality: 'REMUX',
        exactFile: true,
        fileIdx: 0,
      );

      expect(service.sortForFreeStreaming([remux, healthy1080]).first,
          same(healthy1080));
      expect(service.freeStreamingFactors(remux)['heavyWeakSwarm'], 9);
      expect(service.freeStreamingFactors(healthy1080)['heavyWeakSwarm'], 0);
    });

    test('a heavy payload is penalised more the weaker its swarm', () {
      final service = SourceProviderService();
      final remuxModest = torrent(
        name: 'Movie.2024.2160p.REMUX',
        seeders: 90,
        sizeBytes: 45 * _gb,
        quality: '2160P',
      );
      final compactWeaker = torrent(
        name: 'Movie.2024.1080p.WEB-DL',
        seeders: 10,
        sizeBytes: 2200 * _mb,
      );
      // 90 seeds is three tiers above 10, but 45 GB on a sub-100 swarm is
      // the kind of HEAVY payload that rarely starts smoothly.
      expect(service.sortForFreeStreaming([remuxModest, compactWeaker]).first,
          same(compactWeaker));
      int heavy(int seeders) => service.freeStreamingFactors(torrent(
            name: 'Heavy',
            seeders: seeders,
            sizeBytes: 45 * _gb,
          ))['heavyWeakSwarm']!;
      expect([heavy(5), heavy(15), heavy(30), heavy(60), heavy(100)],
          [12, 9, 6, 3, 0]);
    });

    test('a strong-swarm 4K torrent is not buried under a weak 1080p swarm',
        () {
      final service = SourceProviderService();
      final strong4k = torrent(
        name: 'Movie.2024.2160p.WEB-DL.x265',
        seeders: 250,
        sizeBytes: 18 * _gb,
        quality: '2160P',
      );
      final weak1080 = torrent(
        name: 'Movie.2024.1080p.WEB-DL.x264',
        seeders: 3,
        sizeBytes: 2 * _gb,
        fileIdx: 0,
      );

      expect(service.sortForFreeStreaming([weak1080, strong4k]).first,
          same(strong4k));
      expect(service.freeStreamingFactors(strong4k)['heavyWeakSwarm'], 0);
    });

    test('0-seed and unknown-seed torrents stay below any seeded swarm', () {
      final service = SourceProviderService();
      final seeded = torrent(
        name: 'Seeded.Heavy.2160p.REMUX',
        seeders: 1,
        sizeBytes: 45 * _gb,
        quality: '2160P',
      );
      final zero = torrent(
        name: 'Zero.1080p.WEB-DL.x264.AAC',
        seeders: 0,
        sizeBytes: 900 * _mb,
        fileIdx: 0,
      );
      final unknown = unknownSeeds(
        name: 'Unknown.1080p.WEB-DL.x264.AAC',
        sizeBytes: 900 * _mb,
        fileIdx: 0,
      );

      final ranked = service.sortForFreeStreaming([zero, unknown, seeded]);
      expect(ranked.first, same(seeded));
      expect(ranked.skip(1), containsAll(<SourceResult>[zero, unknown]));
    });

    test('ranking stays deterministic across shuffled inputs', () {
      final service = SourceProviderService();
      final base = <SourceResult>[
        torrent(name: 'A.1080p.x264', seeders: 200, sizeBytes: 2 * _gb),
        torrent(
            name: 'B.1080p.x264', seeders: 1, sizeBytes: 2 * _gb, fileIdx: 0),
        torrent(name: 'C.1080p.x265', seeders: 200, sizeBytes: 2 * _gb),
        torrent(
            name: 'D.2160p.REMUX',
            seeders: 20,
            sizeBytes: 45 * _gb,
            quality: '2160P'),
        torrent(name: 'E.720p.x264', seeders: 3, sizeBytes: 900 * _mb),
        torrent(name: 'F.1080p.x264', seeders: 0, sizeBytes: 2 * _gb),
        unknownSeeds(name: 'G.1080p', sizeBytes: 2 * _gb),
        torrent(name: 'H.2160p.x265', seeders: 250, sizeBytes: 18 * _gb),
      ];
      final expected = service.sortForFreeStreaming(base);
      final permutations = <List<SourceResult>>[
        base.reversed.toList(),
        [...base.skip(3), ...base.take(3)],
        [
          for (var i = 0; i < base.length; i += 2) base[i],
          for (var i = 1; i < base.length; i += 2) base[i],
        ],
      ];
      for (final input in permutations) {
        final ranked = service.sortForFreeStreaming(input);
        for (var i = 0; i < expected.length; i++) {
          expect(ranked[i], same(expected[i]));
        }
      }
      // Equal scores still resolve the same way: same seeders, size and
      // naming, so the deterministic identity tie-break decides.
      expect(expected.indexOf(base[0]), lessThan(expected.indexOf(base[2])),
          reason: 'x264 is preferred over x265 at equal swarm health');
    });
  });
}
