import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../translate/provider_config.dart';
import '../v2_engine_preferences.dart';
import 'ai_credential_sync.dart';
import 'key_vault.dart';

/// Where a pairing session is.
enum LanPairingStatus {
  /// Not started, or [LanKeyPairingServer.start] is binding.
  idle,

  /// Serving the pairing page and waiting for the phone.
  waiting,

  /// A key was received and saved; the server has shut down.
  paired,

  /// The time limit ran out; the server has shut down.
  expired,

  /// Too many wrong PINs; the server has shut down.
  locked,

  /// Stopped or disposed by the app.
  stopped,

  /// No local network address, or the server could not start.
  failed,
}

/// The provider a phone paired, without the key.
class LanPairingResult {
  const LanPairingResult({
    required this.providerId,
    required this.keySlot,
    required this.hasKey,
    this.model,
    this.endpoint,
  });

  /// `gemini` or `custom`.
  final String providerId;

  /// The vault slot that received the key.
  final String keySlot;
  final bool hasKey;
  final String? model;
  final String? endpoint;

  @override
  String toString() => 'LanPairingResult($providerId, key: $hasKey)';
}

/// What the TV shows while a session runs: the address to open (as a QR
/// code), the PIN to type, and when it stops.
class LanPairingSession {
  const LanPairingSession({
    required this.url,
    required this.pin,
    required this.expiresAt,
  });

  final Uri url;
  final String pin;
  final DateTime expiresAt;

  @override
  String toString() => 'LanPairingSession($url, expires $expiresAt)';
}

/// Picks the address the pairing server listens on.
typedef LanAddressResolver = Future<InternetAddress?> Function();

/// Receives fixed messages only, never a PIN, key or form value.
typedef PairingLog = void Function(String message);

/// A one-shot web page on the local network through which a phone hands an
/// API key to the TV (D7-b), so nobody has to type a key with a remote.
///
/// [start] binds a `dart:io` [HttpServer] to the TV's private IPv4 address
/// on a free port and picks a random 6-digit PIN. The phone opens
/// `http://<address>:<port>/pair` (shown as a QR code), types the PIN shown
/// on the TV, picks Direct Gemini or an OpenAI-compatible endpoint and
/// submits the key. The key goes straight to the TV over the local network.
/// On a TV that is signed in, it then syncs with the Orvix account like any
/// other saved key.
///
/// The server shuts down after one successful pairing, after [ttl]
/// (120 s), after [maxFailedAttempts] wrong PINs (5), and on [stop] or
/// [dispose]. Keys are saved with [KeyVault] and the provider with
/// [V2EnginePreferences]. Nothing secret is logged.
class LanKeyPairingServer {
  LanKeyPairingServer({
    KeyVault? vault,
    V2EnginePreferences? preferences,
    this.ttl = const Duration(seconds: 120),
    this.maxFailedAttempts = 5,
    Random? random,
    LanAddressResolver? address,
    PairingLog? log,
    this.onPaired,
  })  : _vault = vault,
        _preferences = preferences ?? V2EnginePreferences(),
        _random = random ?? Random.secure(),
        _address = address ?? defaultLanAddress,
        _log = log ?? _debugLog;

  final Duration ttl;
  final int maxFailedAttempts;
  final void Function(LanPairingResult result)? onPaired;

  KeyVault? _vault;
  final V2EnginePreferences _preferences;
  final Random _random;
  final LanAddressResolver _address;
  final PairingLog _log;

  final ValueNotifier<LanPairingStatus> _status =
      ValueNotifier<LanPairingStatus>(LanPairingStatus.idle);

  HttpServer? _server;
  Timer? _expiry;
  String? _pin;
  LanPairingSession? _session;
  LanPairingResult? _result;
  int _failedAttempts = 0;
  bool _disposed = false;
  bool _saving = false;

  /// Largest form accepted, in bytes.
  static const int maxBodyBytes = 16 * 1024;
  static const String path = '/pair';

  /// The session's status; listen to it to update the TV screen.
  ValueListenable<LanPairingStatus> get status => _status;

  /// The running session, or null.
  LanPairingSession? get session => _session;

  /// What was paired, once [status] is [LanPairingStatus.paired].
  LanPairingResult? get result => _result;

  /// Wrong PINs entered in this session.
  int get failedAttempts => _failedAttempts;

  /// The port the server listens on, for tests; null when not running.
  @visibleForTesting
  int? get port => _server?.port;

  static void _debugLog(String message) {
    if (kDebugMode) debugPrint(message);
  }

  /// Starts a session, ending any earlier one. Returns null (and sets
  /// [LanPairingStatus.failed]) when there is no local network address or
  /// the server cannot start.
  Future<LanPairingSession?> start() async {
    if (_disposed) throw StateError('LanKeyPairingServer was disposed');
    await _close(LanPairingStatus.idle);
    _failedAttempts = 0;
    _result = null;
    final InternetAddress? address;
    try {
      address = await _address();
    } catch (_) {
      _log('lan pairing: no local network address');
      _status.value = LanPairingStatus.failed;
      return null;
    }
    if (address == null || _disposed) {
      _log('lan pairing: no local network address');
      _status.value = LanPairingStatus.failed;
      return null;
    }
    final HttpServer server;
    try {
      server = await HttpServer.bind(address, 0);
    } catch (_) {
      _log('lan pairing: could not start the server');
      _status.value = LanPairingStatus.failed;
      return null;
    }
    if (_disposed) {
      await server.close(force: true);
      return null;
    }
    server.idleTimeout = const Duration(seconds: 15);
    _server = server;
    _pin = _newPin();
    final host = address.type == InternetAddressType.IPv6
        ? '[${address.address}]'
        : address.address;
    final session = LanPairingSession(
      url: Uri.parse('http://$host:${server.port}$path'),
      pin: _pin!,
      expiresAt: DateTime.now().add(ttl),
    );
    _session = session;
    _expiry = Timer(ttl, () {
      _log('lan pairing: timed out');
      unawaited(_close(LanPairingStatus.expired));
    });
    _status.value = LanPairingStatus.waiting;
    _log('lan pairing: waiting on port ${server.port}');
    server.listen(
      (request) => unawaited(_handle(server, request)),
      onError: (Object _) {},
      cancelOnError: false,
    );
    return session;
  }

  /// Ends the session. Safe to call at any time.
  Future<void> stop() => _close(LanPairingStatus.stopped);

  /// Ends the session for good.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _close(LanPairingStatus.stopped);
    _status.dispose();
  }

  String _newPin() =>
      List<String>.generate(6, (_) => '${_random.nextInt(10)}').join();

  /// Stops accepting PINs and reports [status] at once; the server itself
  /// closes once the reply to the phone is sent.
  void _finishing(LanPairingStatus status) {
    _pin = null;
    _expiry?.cancel();
    _expiry = null;
    if (!_disposed) _status.value = status;
  }

  Future<void> _close(LanPairingStatus status) async {
    _expiry?.cancel();
    _expiry = null;
    final server = _server;
    _server = null;
    _pin = null;
    _session = null;
    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {
        // Already closed.
      }
    }
    if (!_disposed && (server != null || status == LanPairingStatus.idle)) {
      _status.value = status;
    }
  }

  Future<void> _handle(HttpServer server, HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('X-Frame-Options', 'DENY');
    try {
      if (request.uri.path != path) {
        await _send(response, HttpStatus.notFound, _page(_Notice.notFound));
        return;
      }
      if (request.method == 'GET') {
        await _send(response, HttpStatus.ok, _page(_Notice.form));
        return;
      }
      if (request.method != 'POST') {
        response.headers.set(HttpHeaders.allowHeader, 'GET, POST');
        await _send(
            response, HttpStatus.methodNotAllowed, _page(_Notice.notFound));
        return;
      }
      final form = await _readForm(request);
      if (!identical(server, _server) || _pin == null || _saving) {
        await _send(response, HttpStatus.gone, _page(_Notice.closed));
        return;
      }
      if (form == null) {
        await _send(response, HttpStatus.badRequest, _page(_Notice.invalid));
        return;
      }
      if (!_pinMatches(form['pin'] ?? '')) {
        _failedAttempts++;
        _log('lan pairing: wrong PIN ($_failedAttempts/$maxFailedAttempts)');
        if (_failedAttempts >= maxFailedAttempts) {
          _finishing(LanPairingStatus.locked);
          await _send(response, HttpStatus.forbidden, _page(_Notice.locked));
          await _close(LanPairingStatus.locked);
          return;
        }
        await _send(
          response,
          HttpStatus.unauthorized,
          _page(_Notice.wrongPin,
              attemptsLeft: maxFailedAttempts - _failedAttempts),
        );
        return;
      }
      final pairing = _validate(form);
      if (pairing == null) {
        await _send(response, HttpStatus.badRequest, _page(_Notice.invalid));
        return;
      }
      _saving = true;
      try {
        await _persist(pairing);
      } catch (_) {
        _log('lan pairing: could not save the key');
        await _send(response, HttpStatus.internalServerError,
            _page(_Notice.saveFailed));
        return;
      } finally {
        _saving = false;
      }
      _result = pairing.result;
      _log('lan pairing: paired ${pairing.result.providerId}');
      _finishing(LanPairingStatus.paired);
      onPaired?.call(pairing.result);
      await _send(response, HttpStatus.ok, _page(_Notice.paired));
      await _close(LanPairingStatus.paired);
    } catch (_) {
      _log('lan pairing: request failed');
      try {
        await response.close();
      } catch (_) {
        // The phone went away.
      }
    }
  }

  Future<void> _send(HttpResponse response, int status, String html) async {
    response
      ..statusCode = status
      ..headers.contentType = ContentType.html
      ..write(html);
    await response.close();
  }

  /// The submitted form fields, or null when the body is too large or not
  /// a form.
  Future<Map<String, String>?> _readForm(HttpRequest request) async {
    final declared = request.contentLength;
    if (declared > maxBodyBytes) return null;
    final bytes = <int>[];
    await for (final chunk in request) {
      bytes.addAll(chunk);
      if (bytes.length > maxBodyBytes) return null;
    }
    final type = request.headers.contentType?.mimeType ?? '';
    final text = utf8.decode(bytes, allowMalformed: true);
    try {
      if (type == 'application/json') {
        final decoded = jsonDecode(text);
        if (decoded is! Map) return null;
        return <String, String>{
          for (final entry in decoded.entries)
            if (entry.key is String && entry.value is String)
              entry.key as String: entry.value as String,
        };
      }
      return Uri.splitQueryString(text);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  /// Compares in constant time so the answer's timing says nothing.
  bool _pinMatches(String candidate) {
    final pin = _pin;
    if (pin == null) return false;
    final given = candidate.trim();
    var diff = given.length ^ pin.length;
    for (var i = 0; i < pin.length; i++) {
      final c = i < given.length ? given.codeUnitAt(i) : 0;
      diff |= c ^ pin.codeUnitAt(i);
    }
    return diff == 0;
  }

  _Pairing? _validate(Map<String, String> form) {
    String? field(String name, int max) {
      final value = form[name]?.trim();
      if (value == null || value.isEmpty || value.length > max) return null;
      return value;
    }

    final key = field('key', 4096);
    if (key != null && RegExp(r'\s').hasMatch(key)) return null;
    switch (form['provider']) {
      case 'gemini':
        if (key == null) return null;
        final model = field('model', 120);
        return _Pairing(
          key: key,
          result: LanPairingResult(
            providerId: 'gemini',
            keySlot: AiSubtitleKeySlots.gemini,
            hasKey: true,
            model: model,
          ),
        );
      case 'openai':
        final endpoint = field('endpoint', 400);
        final model = field('model', 120);
        if (endpoint == null || model == null) return null;
        if (!EndpointPolicy.isAllowed(endpoint)) return null;
        return _Pairing(
          key: key,
          result: LanPairingResult(
            providerId: 'custom',
            keySlot: AiSubtitleKeySlots.custom,
            hasKey: key != null,
            model: model,
            endpoint: EndpointPolicy.validate(endpoint).toString(),
          ),
        );
    }
    return null;
  }

  Future<void> _persist(_Pairing pairing) async {
    final result = pairing.result;
    final vault = _vault ??= KeyVault();
    final key = pairing.key;
    if (key != null) {
      await vault.write(result.keySlot, key);
    } else {
      await vault.delete(result.keySlot);
    }
    final current = await _preferences.load();
    await _preferences.save(V2EngineSettings(
      providerId: result.providerId,
      model: result.model,
      endpoint: result.endpoint,
      tone: current.tone,
      hardGate: current.hardGate,
      pretranslateFull: current.pretranslateFull,
      dualSubtitles: current.dualSubtitles,
      cacheBudgetMb: current.cacheBudgetMb,
    ));
  }

  /// The private IPv4 address of this device a phone at home can open, or
  /// null: `192.168/16`, then `10/8`, then `172.16/12`, and addresses in
  /// [_sideNetworks] only when there is no other.
  static Future<InternetAddress?> defaultLanAddress() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    return chooseLanAddress(<(String, InternetAddress)>[
      for (final interface in interfaces)
        for (final address in interface.addresses) (interface.name, address),
    ]);
  }

  /// Wi-Fi Direct, VPN and mobile data. The device has an address there as
  /// well (Wi-Fi Direct's is always 192.168.49.1), but a phone on the home
  /// network cannot reach it.
  static final RegExp _sideNetworks =
      RegExp(r'^(p2p|tun|tap|ppp|wg|ipsec|rmnet|ccmni|v4-)');

  /// [defaultLanAddress] for the given (interface name, address) pairs.
  @visibleForTesting
  static InternetAddress? chooseLanAddress(
      List<(String, InternetAddress)> addresses) {
    InternetAddress? best;
    var bestRank = 99;
    for (final (interface, address) in addresses) {
      final rank = _privateRank(address.address) +
          (_sideNetworks.hasMatch(interface) ? 10 : 0);
      if (rank < bestRank) {
        best = address;
        bestRank = rank;
      }
    }
    return best;
  }

  static int _privateRank(String ip) {
    final parts = ip.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((p) => p == null)) return 99;
    final a = parts[0]!;
    final b = parts[1]!;
    if (a == 192 && b == 168) return 0;
    if (a == 10) return 1;
    if (a == 172 && b >= 16 && b <= 31) return 2;
    return 99;
  }

  String _page(_Notice notice, {int attemptsLeft = 0}) {
    final message = switch (notice) {
      _Notice.form => null,
      _Notice.wrongPin =>
        'That PIN is not the one on the TV. $attemptsLeft ${attemptsLeft == 1 ? 'try' : 'tries'} left.',
      _Notice.invalid =>
        'Check the form: a Gemini key, or an https endpoint (http only on your local network) and a model name.',
      _Notice.saveFailed => 'The TV could not save the key. Try again.',
      _Notice.paired => null,
      _Notice.locked =>
        'Too many wrong PINs. Pairing has stopped; start it again on the TV.',
      _Notice.closed => 'This pairing has ended. Start it again on the TV.',
      _Notice.notFound => 'Nothing here. Open the address shown on the TV.',
    };
    final showForm = notice == _Notice.form ||
        notice == _Notice.wrongPin ||
        notice == _Notice.invalid ||
        notice == _Notice.saveFailed;
    final body = StringBuffer();
    if (notice == _Notice.paired) {
      body.write('<div class="ok"><h2>Paired</h2><p>Your key is saved on the '
          'TV. You can close this page.</p></div>');
    } else if (message != null) {
      body.write(
          '<p class="${showForm ? 'warn' : 'note'}">${_escape(message)}</p>');
    }
    if (showForm) body.write(_form);
    return '''<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>Orvix · Pair AI Sinhala key</title>
<style>
:root{color-scheme:dark}
*{box-sizing:border-box}
body{margin:0;min-height:100vh;background:#050806;color:#EEF5EA;font:16px/1.5 system-ui,-apple-system,Segoe UI,Roboto,sans-serif;display:flex;justify-content:center;padding:24px 16px}
main{width:100%;max-width:440px}
.brand{color:#B9FF45;font-weight:900;letter-spacing:.08em;font-size:14px}
h1{font-size:24px;margin:6px 0 4px}
h2{margin:0 0 6px;color:#B9FF45}
.lead{color:#9CA99E;margin:0 0 20px}
form,.ok{background:#0B0F0C;border:1px solid #263827;border-radius:18px;padding:18px}
label{display:block;font-weight:700;margin:14px 0 6px}
label:first-child{margin-top:0}
input,select{width:100%;padding:12px;border-radius:12px;border:1px solid #426B2E;background:#0D120E;color:#EEF5EA;font-size:16px}
input:focus,select:focus{outline:2px solid #B9FF45;border-color:#B9FF45}
.hint{color:#9CA99E;font-size:13px;margin:6px 0 0}
fieldset{border:0;padding:0;margin:0}
legend{font-weight:700;margin:14px 0 6px}
button{margin-top:20px;width:100%;padding:14px;border:0;border-radius:14px;background:#B9FF45;color:#050806;font-weight:900;font-size:16px}
button:active{background:#CBFF75}
.warn{background:#2A1A0E;border:1px solid #6B4A2E;border-radius:12px;padding:10px 12px}
.note{color:#9CA99E}
</style></head>
<body><main>
<div class="brand">ORVIX</div>
<h1>Pair an AI Sinhala key</h1>
<p class="lead">Sends your key straight to the TV over this Wi-Fi network. A TV that is signed in also saves it to your Orvix account.</p>
$body
</main></body></html>''';
  }

  static const String _form = '''
<form method="post" action="/pair" autocomplete="off">
<label for="pin">PIN shown on the TV</label>
<input id="pin" name="pin" inputmode="numeric" pattern="[0-9]{6}" maxlength="6" required>
<label for="provider">Provider</label>
<select id="provider" name="provider">
<option value="gemini">Direct Gemini (your key)</option>
<option value="openai">OpenAI-compatible endpoint</option>
</select>
<label for="key">API key</label>
<input id="key" name="key" type="password" autocapitalize="off" spellcheck="false">
<p class="hint">Required for Gemini. Optional for a local endpoint that needs no key.</p>
<fieldset>
<legend>OpenAI-compatible only</legend>
<label for="endpoint">Endpoint</label>
<input id="endpoint" name="endpoint" type="url" placeholder="https://openrouter.ai/api/v1" autocapitalize="off" spellcheck="false">
<label for="model">Model</label>
<input id="model" name="model" placeholder="model name" autocapitalize="off" spellcheck="false">
<p class="hint">For Gemini, leave the model empty to use Orvix's default.</p>
</fieldset>
<button type="submit">Send to TV</button>
</form>''';

  static String _escape(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}

enum _Notice {
  form,
  wrongPin,
  invalid,
  saveFailed,
  paired,
  locked,
  closed,
  notFound
}

class _Pairing {
  const _Pairing({required this.key, required this.result});

  final String? key;
  final LanPairingResult result;
}
