import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orvix/models/media_item.dart';
import 'package:orvix/services/source_provider_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _movie = MediaItem(
  id: 'tt7654321',
  kind: MediaKind.movie,
  title: 'Movie',
  year: '2024',
);

Map<String, Object?> _stream(
  String hash, {
  required int seeders,
  String tag = 'GROUP',
  int? fileIdx,
  List<String> trackers = const [],
}) =>
    <String, Object?>{
      'name': 'Provider\n1080p',
      'title': 'Movie.2024.1080p.WEB-DL.x264-$tag\n'
          'Seeders: $seeders Size: 1.4 GB',
      'infoHash': hash,
      if (fileIdx != null) 'fileIdx': fileIdx,
      'sources': [for (final t in trackers) 'tracker:$t'],
    };

/// Three providers. Torrentio and Comet answer at once; MediaFusion answers
/// only when [releaseSlow] is called (a slow or hanging provider).
class _Providers {
  _Providers({this.slowFails = false});

  final bool slowFails;
  final _slow = Completer<void>();
  final requests = <String>[];

  void releaseSlow() {
    if (!_slow.isCompleted) _slow.complete();
  }

  late final MockClient client = MockClient((request) async {
    final host = request.url.host;
    requests.add(host);
    final List<Map<String, Object?>> streams;
    switch (host) {
      case 'torrentio.example':
        streams = [
          _stream('a' * 40, seeders: 30, fileIdx: 0, tag: 'FAST'),
          _stream('c' * 40, seeders: 12, tag: 'SHARED',
              trackers: ['udp://t1.example:1/announce']),
        ];
      case 'comet.example':
        streams = [_stream('b' * 40, seeders: 80, tag: 'COMET')];
      default:
        await _slow.future;
        if (slowFails) return http.Response('busy', 503);
        streams = [
          _stream('d' * 40, seeders: 400, tag: 'SLOW'),
          _stream('c' * 40, seeders: 150, tag: 'SHARED',
              trackers: ['udp://t2.example:2/announce']),
        ];
    }
    return http.Response(
      jsonEncode(<String, Object?>{'streams': streams}),
      200,
    );
  });
}

void _configureProviders() {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'pikora_integrated_torrentio_url_v1': 'https://torrentio.example',
    'pikora_source_addons': <String>[
      'https://comet.example',
      'https://mediafusion.example',
    ],
    'orvix_recommended_source_pool_seeded_v1': true,
  });
}

List<String> _tags(List<SourceResult> results) => [
      for (final r in results)
        RegExp(r'x264-([A-Z]+)').firstMatch(r.title)!.group(1)!,
    ];

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(_configureProviders);

  test('fast providers are emitted while a slow provider is still pending',
      () async {
    final providers = _Providers();
    final service = SourceProviderService(client: providers.client);
    final updates = <SourceResolutionUpdate>[];
    final sub = service
        .resolveProgressive(_movie, includeLowQuality: true)
        .listen(updates.add);

    for (var i = 0; i < 20 && updates.where((u) => u.completedProviders == 2).isEmpty; i++) {
      await _flush();
    }
    final partial = updates.lastWhere((u) => u.completedProviders == 2);
    expect(partial.complete, isFalse);
    expect(partial.totalProviders, 3);
    expect(partial.pendingProviders, 1);
    expect(_tags(partial.results).toSet(), {'FAST', 'SHARED', 'COMET'});
    // The slow provider was asked but has not answered.
    expect(providers.requests, contains('mediafusion.example'));

    providers.releaseSlow();
    await sub.asFuture<void>();
    final last = updates.last;
    expect(last.complete, isTrue);
    expect(_tags(last.results).toSet(), {'FAST', 'SHARED', 'COMET', 'SLOW'});
  });

  test('later providers merge into earlier rows and keep one stable order',
      () async {
    final providers = _Providers();
    final service = SourceProviderService(client: providers.client);
    final updates = <SourceResolutionUpdate>[];
    final sub = service
        .resolveProgressive(_movie, includeLowQuality: true)
        .listen(updates.add);
    for (var i = 0; i < 20 && updates.where((u) => u.completedProviders == 2).isEmpty; i++) {
      await _flush();
    }
    providers.releaseSlow();
    await sub.asFuture<void>();

    // The shared torrent is one row in every update.
    for (final update in updates) {
      expect(
        _tags(update.results).where((t) => t == 'SHARED'),
        hasLength(lessThanOrEqualTo(1)),
      );
      // Every update is ordered as resolve() orders its answer.
      expect(
        update.results,
        service.sortResults(
          update.results,
          SourceProviderService.defaultPriority,
        ),
      );
    }
    final shared = updates.last.results
        .singleWhere((r) => r.title.contains('SHARED'));
    expect(shared.seeders, 150);
    // Neither copy has a fileIdx: the better-seeded copy is the base.
    expect(shared.mergedProviders, ['MediaFusion', 'Torrentio']);
    expect(SourceProviderService.magnetTrackers(shared.resource), [
      'udp://t2.example:2/announce',
      'udp://t1.example:1/announce',
    ]);

    // The complete update is exactly what resolve() returns (from cache).
    final resolved = await service.resolve(_movie, includeLowQuality: true);
    expect(resolved.map((r) => r.resource),
        updates.last.results.map((r) => r.resource));
    expect(providers.requests, hasLength(3), reason: 'served from cache');
  });

  test('resolve() and resolveProgressive() share one request per provider',
      () async {
    final providers = _Providers();
    final service = SourceProviderService(client: providers.client);
    final updates = <SourceResolutionUpdate>[];
    final sub = service
        .resolveProgressive(_movie, includeLowQuality: true)
        .listen(updates.add);
    await _flush();
    final resolving = service.resolve(_movie, includeLowQuality: true);
    for (var i = 0; i < 20; i++) {
      await _flush();
    }
    // A second progressive listener joins with the latest answer at once.
    final late = await service
        .resolveProgressive(_movie, includeLowQuality: true)
        .first;
    expect(late.completedProviders, 2);

    providers.releaseSlow();
    final results = await resolving;
    await sub.asFuture<void>();
    expect(providers.requests, hasLength(3));
    expect(results.map((r) => r.resource),
        updates.last.results.map((r) => r.resource));
  });

  test('a cached answer is one complete update without new requests',
      () async {
    final providers = _Providers()..releaseSlow();
    final service = SourceProviderService(client: providers.client);
    await service.resolve(_movie, includeLowQuality: true);
    final updates = await service
        .resolveProgressive(_movie, includeLowQuality: true)
        .toList();
    expect(updates, hasLength(1));
    expect(updates.single.complete, isTrue);
    expect(updates.single.results, hasLength(4));
    expect(providers.requests, hasLength(3));
  });

  test('a failing slow provider still completes and is counted', () async {
    final providers = _Providers(slowFails: true)..releaseSlow();
    final service = SourceProviderService(client: providers.client);
    final updates = await service
        .resolveProgressive(_movie, includeLowQuality: true)
        .toList();
    expect(updates.last.complete, isTrue);
    expect(updates.last.providerFailures, 1);
    expect(_tags(updates.last.results).toSet(), {'FAST', 'SHARED', 'COMET'});
    expect(service.lastResolveHadProviderFailures(_movie), isTrue);
  });

  test('no providers configured is one complete empty update', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'pikora_integrated_torrentio_url_v1': ' ',
      'orvix_recommended_source_pool_seeded_v1': true,
    });
    final service = SourceProviderService(
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    expect(await service.getAddonUrls(), isEmpty);
    final updates = await service.resolveProgressive(_movie).toList();
    expect(updates, hasLength(1));
    expect(updates.single.complete, isTrue);
    expect(updates.single.results, isEmpty);
  });

  group('SourceResolutionFeed', () {
    test('firstUsable fires on the first results, done on the last',
        () async {
      final providers = _Providers();
      final service = SourceProviderService(client: providers.client);
      final feed = SourceResolutionFeed(
        service.resolveProgressive(_movie, includeLowQuality: true),
      );
      var notified = 0;
      feed.addListener(() => notified++);

      final first = await feed.firstUsable;
      expect(first.results, isNotEmpty);
      expect(first.complete, isFalse);
      var doneYet = false;
      unawaited(feed.done.then((_) => doneYet = true));
      for (var i = 0; i < 20; i++) {
        await _flush();
      }
      expect(doneYet, isFalse, reason: 'the slow provider has not answered');

      providers.releaseSlow();
      final done = await feed.done;
      expect(done.complete, isTrue);
      expect(feed.value.results, hasLength(4));
      expect(notified, greaterThanOrEqualTo(2));
      feed.dispose();
    });

    test('an error before any result fails firstUsable', () async {
      final feed = SourceResolutionFeed(
        Stream<SourceResolutionUpdate>.error(StateError('prefs unavailable')),
      );
      await expectLater(feed.firstUsable, throwsStateError);
      final done = await feed.done;
      expect(done.complete, isTrue);
      expect(done.results, isEmpty);
      feed.dispose();
    });
  });
}
