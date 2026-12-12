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
import 'package:orvix/services/media_state_service.dart';
import 'package:orvix/services/pikpak_service.dart';
import 'package:orvix/services/pikpak_transfer_service.dart';
import 'package:orvix/services/playback_service.dart';
import 'package:orvix/services/source_provider_service.dart';
import 'package:orvix/services/torbox_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Phone and desktop source list: rows from fast providers are shown at once
// while a slow provider is still answering, and its rows join the open list.

const _movie = MediaItem(
  id: 'tt0903747',
  kind: MediaKind.movie,
  title: 'Breakout',
  year: '2008',
  runtime: '47m',
);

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
  @override
  Future<bool> get isSignedIn async => false;

  @override
  Future<List<PikPakFile>> listFiles({String parentId = ''}) async =>
      const <PikPakFile>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _TorBox implements TorBoxService {
  @override
  Future<bool> get isConnected async => false;

  @override
  Future<List<TorBoxItem>> listTorrents({bool fresh = false}) async =>
      const <TorBoxItem>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakePlayback implements PlaybackService {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Map<String, Object?> _stream(String tag, String hash, int seeders) =>
    <String, Object?>{
      'name': 'Provider\n1080p',
      'title': 'Breakout.2008.1080p.WEB-DL.x264-$tag\n'
          'Seeders: $seeders Size: 1.1 GB',
      'infoHash': hash,
      'fileIdx': 3,
    };

/// Torrentio answers at once with many rows; MediaFusion only answers when
/// [slow] completes.
class _Providers {
  final slow = Completer<void>();
  final requests = <String>[];

  late final MockClient client = MockClient((request) async {
    requests.add(request.url.host);
    final streams = request.url.host == 'torrentio.example'
        ? [
            for (var i = 0; i < 12; i++)
              _stream('FAST$i', i.toRadixString(16).padLeft(40, 'a'), 40 + i),
          ]
        : await slow.future.then((_) => [_stream('SLOW', 'f' * 40, 900)]);
    return http.Response(jsonEncode({'streams': streams}), 200);
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'pikora_integrated_torrentio_url_v1': 'https://torrentio.example',
      'pikora_source_addons': <String>['https://mediafusion.example'],
      'orvix_recommended_source_pool_seeded_v1': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() {
    DetailsScreenState.debugAndroidPlaybackOverride = null;
  });

  Future<void> settle(WidgetTester tester, {int frames = 30}) async {
    for (var i = 0; i < frames; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 4)));
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Widget details(SourceProviderService sources) => MaterialApp(
        home: DetailsScreen(
          item: _movie,
          catalog: _OfflineCatalog(),
          pikpak: _PikPak(),
          transfer: PikPakTransferService(),
          sources: sources,
          torbox: _TorBox(),
          cloudPreferences: CloudPreferencesService(),
          playback: _FakePlayback(),
          mediaState: MediaStateService(),
        ),
      );

  final moreProviders = find.byKey(const ValueKey('source-picker-more-providers'));

  testWidgets(
      'phone: the list opens with fast providers while a slow one is pending '
      'and fills in without losing the scroll position', (tester) async {
    DetailsScreenState.debugAndroidPlaybackOverride = true;
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final providers = _Providers();
    final sources = SourceProviderService(client: providers.client);
    await tester.pumpWidget(details(sources));
    await settle(tester);
    // FilledButton.icon is a private subclass on older Flutter releases.
    await tester.tap(
      find.ancestor(
        of: find.text('Play'),
        matching: find.bySubtype<FilledButton>(),
      ),
    );
    await settle(tester);

    // Open at once with Torrentio's rows; MediaFusion has not answered.
    expect(find.text('Choose source'), findsOneWidget);
    expect(providers.requests, contains('mediafusion.example'));
    expect(find.textContaining('FAST11', skipOffstage: false), findsWidgets);
    expect(find.textContaining('SLOW', skipOffstage: false), findsNothing);
    expect(moreProviders, findsOneWidget);
    expect(find.textContaining('1 of 2 answered'), findsOneWidget);

    // The user scrolls down the list while waiting.
    final list = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Scrollable),
    ).last;
    await tester.drag(list, const Offset(0, -240));
    await settle(tester, frames: 5);
    final offset =
        tester.state<ScrollableState>(list).position.pixels;
    expect(offset, greaterThan(0));

    // The slow provider answers: its row joins, the hint goes away and the
    // list stays where the user left it.
    providers.slow.complete();
    await settle(tester);
    expect(find.text('Choose source'), findsOneWidget);
    expect(find.textContaining('SLOW', skipOffstage: false), findsWidgets);
    expect(moreProviders, findsNothing);
    expect(tester.state<ScrollableState>(list).position.pixels, offset);

    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester, frames: 5);
  });
}
