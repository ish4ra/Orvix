// LAN QR key pairing (D7-b): a phone on the same Wi-Fi hands an API key to
// the TV through a one-shot local web page guarded by a 6-digit PIN.
//
// Every key here is a made-up placeholder.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/secrets/key_vault.dart';
import 'package:orvix/ai_subtitles/secrets/lan_key_pairing_server.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _geminiSecret = 'AIzaSy-test-pairing-key-000000000000000';

class _MemorySecure implements SecureStoreAdapter {
  final Map<String, String> values = {};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _Reply {
  const _Reply(this.status, this.body);
  final int status;
  final String body;
}

Future<_Reply> _get(Uri url) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(url);
    final response = await request.close();
    return _Reply(
        response.statusCode, await response.transform(utf8.decoder).join());
  } finally {
    client.close(force: true);
  }
}

Future<_Reply> _post(Uri url, Map<String, String> form) async {
  final client = HttpClient();
  try {
    final request = await client.postUrl(url);
    request.headers.contentType =
        ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
    request.write(Uri(queryParameters: form).query);
    final response = await request.close();
    return _Reply(
        response.statusCode, await response.transform(utf8.decoder).join());
  } finally {
    client.close(force: true);
  }
}

/// Waits until [done] holds, for up to 2 s.
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue, reason: 'condition not reached');
}

Future<bool> _refused(Uri url) async {
  try {
    await _get(url);
    return false;
  } on SocketException {
    return true;
  } on HttpException {
    return true;
  }
}

void main() {
  late Directory support;
  late _MemorySecure secure;
  late List<String> logs;
  late V2EnginePreferences preferences;

  KeyVault vault() => KeyVault(
        secure: secure,
        appSupportDirectory: () async => support,
        posix: false,
      );

  LanKeyPairingServer server({
    Duration ttl = const Duration(seconds: 120),
    void Function(LanPairingResult)? onPaired,
  }) =>
      LanKeyPairingServer(
        vault: vault(),
        preferences: preferences,
        ttl: ttl,
        random: Random(7),
        address: () async => InternetAddress.loopbackIPv4,
        log: logs.add,
        onPaired: onPaired,
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    support = await Directory.systemTemp.createTemp('orvix_lan_pair_');
    secure = _MemorySecure();
    logs = [];
    preferences = V2EnginePreferences();
  });

  tearDown(() async {
    if (await support.exists()) await support.delete(recursive: true);
  });

  test('right PIN saves the Gemini key and shuts the server down', () async {
    final results = <LanPairingResult>[];
    final pairing = server(onPaired: results.add);
    final session = (await pairing.start())!;
    expect(session.pin, matches(RegExp(r'^\d{6}$')));
    expect(session.url.path, '/pair');
    expect(session.url.host, '127.0.0.1');
    expect(pairing.status.value, LanPairingStatus.waiting);

    final page = await _get(session.url);
    expect(page.status, 200);
    expect(page.body, contains('#B9FF45'));
    expect(page.body, contains('Direct Gemini'));
    expect(page.body, contains('OpenAI-compatible'));
    expect(page.body, isNot(contains(session.pin)),
        reason: 'the PIN is only shown on the TV');

    final reply = await _post(session.url, {
      'pin': session.pin,
      'provider': 'gemini',
      'key': _geminiSecret,
    });
    expect(reply.status, 200);
    expect(reply.body, contains('Paired'));
    expect(reply.body, isNot(contains(_geminiSecret)));

    expect(pairing.status.value, LanPairingStatus.paired);
    expect(await vault().read('provider.gemini'), _geminiSecret);
    final settings = await preferences.load();
    expect(settings.providerId, 'gemini');
    expect(results.single.providerId, 'gemini');
    expect(results.single.toString(), isNot(contains(_geminiSecret)));
    // Pairing never turns the engine on.
    expect(await preferences.isV2EngineEnabled(), isFalse);

    await _until(() => pairing.port == null);
    expect(await _refused(session.url), isTrue, reason: 'server is closed');
    await pairing.dispose();
  });

  test('OpenAI-compatible pairing saves endpoint, model and key', () async {
    final pairing = server();
    final session = (await pairing.start())!;
    final reply = await _post(session.url, {
      'pin': session.pin,
      'provider': 'openai',
      'key': 'sk-test-0000',
      'endpoint': 'https://openrouter.ai/api/v1/',
      'model': 'google/gemini-2.5-flash',
    });
    expect(reply.status, 200);
    final settings = await preferences.load();
    expect(settings.providerId, 'custom');
    expect(settings.endpoint, 'https://openrouter.ai/api/v1');
    expect(settings.model, 'google/gemini-2.5-flash');
    expect(await vault().read('provider.custom'), 'sk-test-0000');
    await pairing.dispose();
  });

  test('pairing keeps "Translate full subtitle before playing"', () async {
    SharedPreferences.setMockInitialValues(
        {V2EnginePreferences.pretranslateFullKey: true});
    final pairing = server();
    final session = (await pairing.start())!;
    final reply = await _post(session.url, {
      'pin': session.pin,
      'provider': 'gemini',
      'key': 'AIzaSy-test-0000',
    });
    expect(reply.status, 200);
    expect(await preferences.isPretranslateFullEnabled(), isTrue);
    await pairing.dispose();
  });

  test(
      'a public http endpoint or missing fields are refused without '
      'counting as a wrong PIN', () async {
    final pairing = server();
    final session = (await pairing.start())!;
    for (final form in [
      {
        'pin': session.pin,
        'provider': 'openai',
        'endpoint': 'http://example.com/v1',
        'model': 'm'
      },
      {'pin': session.pin, 'provider': 'gemini'},
      {'pin': session.pin, 'provider': 'other', 'key': 'x'},
    ]) {
      final reply = await _post(session.url, form);
      expect(reply.status, 400);
    }
    expect(pairing.failedAttempts, 0);
    expect(pairing.status.value, LanPairingStatus.waiting);
    await pairing.dispose();
  });

  test('wrong PINs are refused and lock pairing after 5 attempts', () async {
    final pairing = server();
    final session = (await pairing.start())!;
    final wrong = session.pin == '000000' ? '111111' : '000000';
    for (var attempt = 1; attempt <= 4; attempt++) {
      final reply = await _post(session.url,
          {'pin': wrong, 'provider': 'gemini', 'key': _geminiSecret});
      expect(reply.status, 401);
      expect(
          reply.body,
          contains(
              '${5 - attempt} ${5 - attempt == 1 ? 'try' : 'tries'} left'));
      expect(pairing.status.value, LanPairingStatus.waiting);
    }
    final last = await _post(session.url,
        {'pin': wrong, 'provider': 'gemini', 'key': _geminiSecret});
    expect(last.status, 403);
    expect(pairing.status.value, LanPairingStatus.locked);
    await _until(() => pairing.port == null);
    expect(await _refused(session.url), isTrue);
    expect(await vault().read('provider.gemini'), isNull);
    await pairing.dispose();
  });

  test('the session expires after its time limit', () async {
    final pairing = server(ttl: const Duration(milliseconds: 300));
    final session = (await pairing.start())!;
    expect(session.expiresAt.isAfter(DateTime.now()), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(pairing.status.value, LanPairingStatus.expired);
    expect(pairing.session, isNull);
    expect(await _refused(session.url), isTrue);
    await pairing.dispose();
  });

  test('the default time limit is 120 s with 5 attempts', () {
    final pairing = LanKeyPairingServer();
    expect(pairing.ttl, const Duration(seconds: 120));
    expect(pairing.maxFailedAttempts, 5);
  });

  test('stop and dispose close the server; a new start gets a new PIN',
      () async {
    final pairing = server();
    final first = (await pairing.start())!;
    await pairing.stop();
    expect(pairing.status.value, LanPairingStatus.stopped);
    expect(await _refused(first.url), isTrue);

    final second = (await pairing.start())!;
    expect(second.url, isNot(first.url));
    await pairing.dispose();
    expect(await _refused(second.url), isTrue);
    expect(() => pairing.start(), throwsStateError);
  });

  test('no LAN address: start fails cleanly', () async {
    final pairing = LanKeyPairingServer(
      vault: vault(),
      preferences: preferences,
      address: () async => null,
      log: logs.add,
    );
    expect(await pairing.start(), isNull);
    expect(pairing.status.value, LanPairingStatus.failed);
    await pairing.dispose();
  });

  test('logs never contain the PIN, the key or form values', () async {
    final pairing = server();
    final session = (await pairing.start())!;
    await _post(session.url, {
      'pin': '999999' == session.pin ? '888888' : '999999',
      'provider': 'gemini',
      'key': _geminiSecret
    });
    await _post(session.url, {
      'pin': session.pin,
      'provider': 'openai',
      'key': _geminiSecret,
      'endpoint': 'http://192.168.1.20:11434/v1',
      'model': 'llama3',
    });
    expect(pairing.status.value, LanPairingStatus.paired);
    final all = logs.join('\n');
    expect(logs, isNotEmpty);
    for (final secret in [
      session.pin,
      _geminiSecret,
      '192.168.1.20',
      'llama3'
    ]) {
      expect(all, isNot(contains(secret)));
    }
    await pairing.dispose();
  });

  group('the address in the QR code', () {
    String? chosen(Map<String, String> interfaces) =>
        LanKeyPairingServer.chooseLanAddress([
          for (final MapEntry(:key, :value) in interfaces.entries)
            (key, InternetAddress(value)),
        ])?.address;

    test('is on the network the phone is on', () {
      // Android TVs keep Wi-Fi Direct up for casting and remotes, always at
      // this address, and a phone on the home network cannot open it.
      expect(chosen({'p2p-wlan0-0': '192.168.49.1', 'wlan0': '10.0.0.20'}),
          '10.0.0.20');
      expect(chosen({'p2p0': '192.168.49.1', 'eth0': '192.168.1.20'}),
          '192.168.1.20');
      expect(chosen({'tun0': '10.8.0.2', 'eth0': '172.16.5.4'}), '172.16.5.4');
    });

    test('is whatever private address there is otherwise', () {
      expect(chosen({'p2p0': '192.168.49.1'}), '192.168.49.1');
      expect(chosen({'eth0': '203.0.113.7'}), isNull);
      expect(chosen({}), isNull);
    });
  });
}
