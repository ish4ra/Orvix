// The whole app shell (navigation and every destination) on offline
// services, for navigation tests at desktop, phone and Android TV sizes.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orvix/app.dart';
import 'package:orvix/models/media_item.dart';
import 'package:orvix/services/catalog_service.dart';
import 'package:orvix/services/cloud_preferences_service.dart';
import 'package:orvix/services/media_state_service.dart';
import 'package:orvix/services/orvix_account_backend.dart';
import 'package:orvix/services/orvix_account_service.dart';
import 'package:orvix/services/pikpak_service.dart';
import 'package:orvix/services/pikpak_transfer_service.dart';
import 'package:orvix/services/playback_service.dart';
import 'package:orvix/services/source_provider_service.dart';
import 'package:orvix/services/supporters_service.dart';
import 'package:orvix/services/torbox_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Rows of made-up titles, offline.
class ShellCatalog implements CatalogService {
  List<MediaItem> _row(String prefix) => [
        for (var i = 0; i < 8; i++)
          MediaItem(
              id: 'tt$prefix$i', kind: MediaKind.movie, title: '$prefix $i'),
      ];

  @override
  Future<List<MediaItem>> popularMovies({int limit = 40}) async =>
      _row('Popular');

  @override
  Future<List<MediaItem>> popularSeries({int limit = 40}) async =>
      _row('Series');

  @override
  Future<List<MediaItem>> topRatedMovies({int limit = 40}) async => _row('Top');

  @override
  Future<List<MediaItem>> topRatedSeries({int limit = 40}) async =>
      _row('TopSeries');

  @override
  Future<List<MediaItem>> search(String query, {int limit = 18}) async => [
        MediaItem(id: 'ttsearch', kind: MediaKind.movie, title: 'Found $query'),
      ];

  @override
  Future<MediaItem?> details(MediaItem item) async => item;

  @override
  Future<void> prefetchDetails(MediaItem item) async {}

  @override
  MediaItem? peekDetails(MediaItem item) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ShellPlayback implements PlaybackService {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _NoSupporters implements SupportersRepository {
  @override
  Future<List<OrvixContributor>> fetchContributors() async => const [];

  @override
  Future<List<OrvixSupporter>> fetchPublicSupporters() async => const [];
}

/// A signed-out Orvix account. On Android TV, Account shows a login code
/// that is never approved.
class ShellSignedOutAccount implements OrvixAccountBackend {
  @override
  OrvixAccountUser? get currentUser => null;

  @override
  Future<OrvixTvLoginStart> startTvLogin({
    required String deviceNonce,
    required String deviceName,
  }) async =>
      const OrvixTvLoginStart(
        deviceCode: 'device',
        userCode: 'ABC234',
        verificationUrl:
            'https://orvix.test/functions/v1/tv-login-link?code=ABC234',
        pollIntervalSeconds: 3,
      );

  @override
  Future<String?> pollTvLogin({
    required String deviceCode,
    required String deviceNonce,
  }) async =>
      'pending';

  @override
  Future<void> cancelTvLogin({
    required String deviceCode,
    required String deviceNonce,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Points the account and supporters services at offline fakes. Returns a
/// function that restores the real account backend.
VoidCallback useOfflineShellServices() {
  final original = OrvixAccountService.backend;
  OrvixAccountService.backend = ShellSignedOutAccount();
  SupportersService.repository = _NoSupporters();
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  return () => OrvixAccountService.backend = original;
}

bool _robotoLoaded = false;

/// Loads Roboto, the app's text face on Android, from the Flutter SDK, so
/// widths and truncation are measured with real glyphs instead of the test
/// font's wide squares. False when the SDK copy is missing.
Future<bool> loadRealTextFont() async {
  if (_robotoLoaded) return true;
  final root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable)
          .parent
          .parent
          .parent
          .parent
          .parent
          .parent
          .path;
  final fonts = Directory('$root/bin/cache/artifacts/material_fonts');
  final weights = {
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
    'Roboto-Black.ttf',
  };
  final files = [
    for (final name in weights)
      if (File('${fonts.path}/$name').existsSync()) File('${fonts.path}/$name'),
  ];
  if (files.isEmpty) return false;
  final loader = FontLoader('Roboto');
  for (final file in files) {
    loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
  _robotoLoaded = true;
  return true;
}

/// The app's dark Material 3 look, close enough for layout.
ThemeData shellTheme() {
  const lime = Color(0xFFB9FF45);
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    fontFamily: 'Roboto',
    colorScheme: ColorScheme.fromSeed(
      seedColor: lime,
      brightness: Brightness.dark,
      primary: lime,
    ),
    scaffoldBackgroundColor: const Color(0xFF050806),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: Color(0xFF070A08),
      indicatorColor: Color(0xFF263B18),
      selectedIconTheme: IconThemeData(color: lime, size: 25),
      unselectedIconTheme: IconThemeData(color: Color(0xFF8D9790), size: 23),
      selectedLabelTextStyle: TextStyle(
        color: Color(0xFFEAF5DF),
        fontWeight: FontWeight.w800,
      ),
      unselectedLabelTextStyle: TextStyle(
        color: Color(0xFF8D9790),
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// Pumps the shell at [size] physical pixels and [ratio], as the app shows
/// it, and lets Home load.
Future<void> pumpOrvixShell(
  WidgetTester tester, {
  required Size size,
  double ratio = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = ratio;
  addTearDown(tester.view.reset);

  // Settings' switch rows raise Flutter's debug-only ListTile ink notice on
  // develop (see desktop_responsive_layout_test.dart). The shell builds every
  // destination, so tolerate that notice and nothing else: an overflow or
  // any other error still fails the test.
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    if (!details.exceptionAsString().contains('ListTile background color')) {
      previous?.call(details);
    }
  };
  addTearDown(() => FlutterError.onError = previous);

  final sources = SourceProviderService(
    client: MockClient(
      (_) async => http.Response(jsonEncode({'streams': []}), 200),
    ),
  );
  await tester.pumpWidget(MaterialApp(
    theme: shellTheme(),
    home: debugBuildOrvixShell(
      catalog: ShellCatalog(),
      pikpak: PikPakService(),
      transfer: PikPakTransferService(),
      sources: sources,
      torbox: TorBoxService(),
      cloudPreferences: CloudPreferencesService(),
      playback: _ShellPlayback(),
      mediaState: MediaStateService(),
    ),
  ));
  await settleShell(tester);
}

/// A few frames. Home's hero rotates on a timer, so pumpAndSettle is not
/// used on the whole shell.
Future<void> settleShell(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Removes the shell, which stops Home's timers.
Future<void> unmountOrvixShell(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 4));
}
