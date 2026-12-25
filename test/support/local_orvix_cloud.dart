// A stand-in for the Orvix Supabase project, spoken to over real HTTP by the
// real Supabase client, and the devices that sign in to it.
//
// Every credential value in tests that use this is a made-up placeholder.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/services/orvix_account_service.dart';
import 'package:orvix/services/orvix_backend_config.dart';
import 'package:orvix/services/platform_profile.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'local_internet.dart';

/// The project's Auth, credential RPCs, `orvix_user_state` table and Edge
/// Functions, holding one account.
class LocalOrvixCloud {
  LocalOrvixCloud(this.internet) {
    internet.host(host, _serve);
  }

  static const email = 'viewer@example.com';
  static const password = 'test-account-password';
  static const userId = '00000000-0000-4000-8000-000000000001';

  /// The host of the project this build of the app talks to.
  static final String host = Uri.parse(OrvixBackendConfig.current.url).host;

  final LocalInternet internet;

  /// The account's credential set. Saving replaces it, as
  /// supabase/tests/credentials_contract describes.
  Map<String, String> credentials = {};

  /// Which credential names a save keeps. The production function is not in
  /// this repository, so a test can check what happens if it drops some.
  bool Function(String name) keeps = (_) => true;

  /// Which credential names make a save fail as a whole, for the same reason.
  bool Function(String name) refuses = (_) => false;

  /// The account's row in `orvix_user_state`, or null before the first sync.
  Map<String, dynamic>? userState;

  /// Edge Functions by name. A missing one answers 404, as undeployed.
  final Map<String, WireHandler> functions = {};

  /// How long the next access tokens last.
  Duration tokenLife = const Duration(hours: 1);

  /// Whether a sign-in can be renewed. It cannot after the user signed out
  /// everywhere.
  bool renewsSignIns = true;
  var _issued = 0;
  var _ranOut = 0;

  /// The access tokens issued so far have run out, whatever the clock of the
  /// device that holds them says.
  void runOutTokens() => _ranOut = _issued;

  /// The preferences stored in [userState].
  Map<String, dynamic> get preferences =>
      Map<String, dynamic>.from(userState?['preferences'] as Map? ?? const {});

  /// Whether [request] carries this account's unexpired access token.
  bool isSignedIn(WireRequest request) {
    final parts = (request.bearer ?? '').split('.');
    if (parts.length != 3) return false;
    try {
      final claims = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map;
      return claims['sub'] == userId &&
          claims['role'] == 'authenticated' &&
          int.parse('${claims['session_id']}'.split('-').last) > _ranOut &&
          (claims['exp'] as int) * 1000 > DateTime.now().millisecondsSinceEpoch;
    } catch (_) {
      return false;
    }
  }

  Map<String, Object?> _session() {
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _issued++;
    return {
      'access_token': [
        part({'alg': 'HS256', 'typ': 'JWT'}),
        part({
          'sub': userId,
          'role': 'authenticated',
          'session_id': 'session-$_issued',
          'iat': now,
          'exp': now + tokenLife.inSeconds,
        }),
        'test-signature',
      ].join('.'),
      'token_type': 'bearer',
      'expires_in': tokenLife.inSeconds,
      'refresh_token': 'test-refresh-token-$_issued',
      'user': _user,
    };
  }

  static const _user = <String, Object?>{
    'id': userId,
    'aud': 'authenticated',
    'role': 'authenticated',
    'email': email,
    'app_metadata': <String, Object?>{'provider': 'email'},
    'user_metadata': <String, Object?>{},
    'created_at': '2026-01-01T00:00:00Z',
    'is_anonymous': false,
  };

  Future<void> _serve(WireRequest request, HttpResponse response) async {
    final path = request.url.path;
    if (path == '/auth/v1/token') return _token(request, response);
    if (path == '/auth/v1/logout') {
      response.statusCode = HttpStatus.noContent;
      return;
    }
    if (path.startsWith('/functions/v1/')) {
      final function = functions[path.substring('/functions/v1/'.length)];
      if (function != null) return await function(request, response);
      return replyJson(
        response,
        {'code': 'NOT_FOUND', 'message': 'Requested function was not found'},
        status: 404,
      );
    }
    if (!isSignedIn(request)) {
      return replyJson(
        response,
        {'code': 'PGRST303', 'message': 'JWT expired'},
        status: 401,
      );
    }
    switch ('${request.method} $path') {
      case 'GET /auth/v1/user':
        return replyJson(response, _user);
      case 'POST /rest/v1/rpc/load_orvix_credentials':
        return replyJson(response, credentials);
      case 'POST /rest/v1/rpc/save_orvix_credentials':
        final payload = request.json['p_payload'] as Map;
        if (payload.keys.any((name) => refuses(name as String))) {
          return replyJson(
            response,
            {'code': '22023', 'message': 'Unsupported credential'},
            status: 400,
          );
        }
        credentials = {
          for (final entry in payload.entries)
            if (keeps(entry.key as String))
              entry.key as String: entry.value as String,
        };
        response.statusCode = HttpStatus.noContent;
        return;
      case 'GET /rest/v1/orvix_user_state':
        return replyJson(response, [if (userState != null) userState]);
      case 'POST /rest/v1/orvix_user_state':
        userState = Map<String, dynamic>.from(request.json as Map);
        response.statusCode = HttpStatus.created;
        return;
    }
    internet.problems.add('the Orvix project has no answer for $request');
    response.statusCode = HttpStatus.notFound;
  }

  void _token(WireRequest request, HttpResponse response) {
    final body = request.json as Map;
    final granted = switch (request.url.queryParameters['grant_type']) {
      'password' => body['email'] == email && body['password'] == password,
      'refresh_token' =>
        renewsSignIns && '${body['refresh_token']}'.startsWith('test-refresh'),
      _ => false,
    };
    if (granted) return replyJson(response, _session());
    replyJson(
      response,
      {
        'code': 'invalid_credentials',
        'error_code': 'invalid_credentials',
        'msg': 'Invalid login credentials',
      },
      status: 400,
    );
  }
}

/// One phone, TV or computer, with its own keychain, preferences, files and
/// sign-in. One device runs at a time; starting another stops it, like
/// putting one down and picking up the next.
class TestDevice {
  TestDevice.phone() : androidTv = false;
  TestDevice.tv() : androidTv = true;

  final bool androidTv;

  /// What this device's secure storage holds.
  final Map<String, String> keychain = {};

  /// What its preferences hold, as of the last time it was stopped.
  Map<String, Object> preferences = {};

  Directory? _files;

  static TestDevice? _running;

  static const _paths = MethodChannel('plugins.flutter.io/path_provider');
  static const _links = MethodChannel('com.llfbandit.app_links/events');

  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// Starts the app's services here the way main.dart does. What the device
  /// stored before is still there. Its files are deleted with the test.
  Future<void> start() async {
    await stop();
    var files = _files;
    if (files == null) {
      files = _files = await Directory.systemTemp.createTemp('orvix_device_');
      final created = files;
      addTearDown(() async {
        await stop();
        // Something the test started may still be writing its last file.
        for (var i = 0; i < 20 && await created.exists(); i++) {
          try {
            await created.delete(recursive: true);
          } on FileSystemException {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
        }
      });
    }
    final root = files.path;
    _running = this;
    PlatformProfile.debugAndroidTvOverride = androidTv;
    FlutterSecureStorage.setMockInitialValues(keychain);
    SharedPreferences.setMockInitialValues(preferences);
    _messenger
      ..setMockMethodCallHandler(_links, (_) async => null)
      ..setMockMethodCallHandler(_paths, (call) async {
        final folder = await Directory('$root/${call.method}').create();
        return folder.path;
      });
    final backend = OrvixBackendConfig.current;
    await Supabase.initialize(
      url: backend.url,
      publishableKey: backend.publishableKey,
      debug: false,
    );
    // A sync that a failed test left unfinished holds the account service's
    // lock. Say so now instead of waiting for it until the test times out.
    await OrvixAccountService.restoreSignedInState().timeout(
      const Duration(seconds: 30),
      onTimeout: () => fail('the sync at launch never finished'),
    );
  }

  /// Signs in to the account of [LocalOrvixCloud] and syncs, as the Account
  /// page does.
  Future<OrvixSignInResult> signIn() => OrvixAccountService.signIn(
        email: LocalOrvixCloud.email,
        password: LocalOrvixCloud.password,
      );

  /// Closes the app on the running device and keeps what it stored.
  static Future<void> stop() async {
    final device = _running;
    if (device == null) return;
    _running = null;
    final stored = await SharedPreferences.getInstance();
    device.preferences = {
      for (final key in stored.getKeys()) key: stored.get(key)!,
    };
    await Supabase.instance.dispose();
    PlatformProfile.debugAndroidTvOverride = null;
    _messenger
      ..setMockMethodCallHandler(_links, null)
      ..setMockMethodCallHandler(_paths, null);
  }
}
