// A private internet for tests that run Orvix's real networking.
//
// The app builds its own addresses, headers and bodies and sends them with
// real HTTP clients. Every connection ends at one server on this computer,
// which answers by host name. A test therefore sees exactly what the app
// puts on the wire, and nothing ever leaves the machine.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// One request as it arrived.
class WireRequest {
  const WireRequest({
    required this.method,
    required this.url,
    required this.headers,
    required this.body,
  });

  final String method;

  /// The address the app asked for, with its real scheme and host.
  final Uri url;

  /// By lower-case header name.
  final Map<String, String> headers;
  final String body;

  dynamic get json => jsonDecode(body);

  /// The token of a `Bearer` authorization header, or null.
  String? get bearer {
    final value = headers['authorization'] ?? '';
    return value.startsWith('Bearer ') ? value.substring(7) : null;
  }

  @override
  String toString() => '$method $url';
}

/// Answers one request. The response is closed for it.
typedef WireHandler = FutureOr<void> Function(
  WireRequest request,
  HttpResponse response,
);

/// Sends JSON.
void replyJson(HttpResponse response, Object? body, {int status = 200}) {
  response
    ..statusCode = status
    ..headers.contentType =
        ContentType('application', 'json', charset: 'utf-8')
    ..write(jsonEncode(body));
}

/// Sends text, for example a subtitle file.
void replyText(
  HttpResponse response,
  String body, {
  int status = 200,
  String type = 'text/plain',
}) {
  response
    ..statusCode = status
    ..headers.set('content-type', '$type; charset=utf-8')
    ..add(utf8.encode(body));
}

class LocalInternet extends HttpOverrides {
  LocalInternet._(this._server, this._previous);

  final HttpServer _server;
  final HttpOverrides? _previous;
  final Map<String, WireHandler> _hosts = {};
  final Map<int, (Uri, Object)> _askedByPort = {};

  /// When each request started that has no full answer yet.
  final Map<Object, DateTime> _underWay = {};

  /// Everything the app sent, oldest first.
  final List<WireRequest> requests = [];

  /// Requests to hosts no test answers for, and errors in a test's own
  /// handlers. Checked when the test ends.
  final List<String> problems = [];

  /// Hosts that refuse connections, as without a network.
  final Set<String> offline = {};

  /// Starts it and makes it the network of every HTTP client created from
  /// now on, until the running test ends. Call it in `setUp` or in a test,
  /// after the test binding exists: the binding installs its own client that
  /// answers 400 to everything.
  static Future<LocalInternet> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final internet = LocalInternet._(server, HttpOverrides.current);
    server.listen(internet._serve);
    HttpOverrides.global = internet;
    addTearDown(() async {
      HttpOverrides.global = internet._previous;
      await server.close(force: true);
      expect(internet.problems, isEmpty,
          reason: 'every request reached a host this test answers for');
    });
    return internet;
  }

  /// Whether an answer is on its way to the app. One that takes longer than
  /// a moment is held back by the test and does not count.
  static bool get isBusy {
    final internet = HttpOverrides.current;
    if (internet is! LocalInternet) return false;
    final since = DateTime.now().subtract(const Duration(seconds: 2));
    return internet._underWay.values.any((start) => start.isAfter(since));
  }

  /// Answers for [host].
  void host(String host, WireHandler handler) => _hosts[host] = handler;

  /// The requests [host] received.
  List<WireRequest> to(String host) =>
      requests.where((request) => request.url.host == host).toList();

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = _connect;
  }

  Future<ConnectionTask<Socket>> _connect(
    Uri url,
    String? proxyHost,
    int? proxyPort,
  ) async {
    if (offline.contains(url.host)) {
      throw SocketException('No route to host (test)', port: url.port);
    }
    // Servers of the app itself on this device stay reachable as they are.
    if (InternetAddress.tryParse(url.host)?.isLoopback ?? false) {
      return Socket.startConnect(url.host, url.port);
    }
    final exchange = Object();
    _underWay[exchange] = DateTime.now();
    final task =
        await Socket.startConnect(InternetAddress.loopbackIPv4, _server.port);
    return ConnectionTask.fromSocket(
      task.socket.then((socket) {
        _askedByPort[socket.port] = (url, exchange);
        return socket;
      }),
      task.cancel,
    );
  }

  Future<void> _serve(HttpRequest incoming) async {
    final from = _askedByPort.remove(incoming.connectionInfo?.remotePort);
    try {
      await _answer(incoming, from?.$1);
    } on IOException {
      // The app hung up before it had sent everything.
    } finally {
      _underWay.remove(from?.$2);
    }
  }

  Future<void> _answer(HttpRequest incoming, Uri? asked) async {
    final response = incoming.response
      // One connection per request, so no client keeps an idle timer.
      ..persistentConnection = false;
    final host = asked?.host ?? incoming.headers.host ?? '';
    final request = WireRequest(
      method: incoming.method,
      url: incoming.uri.replace(scheme: asked?.scheme ?? 'http', host: host),
      headers: _headers(incoming.headers),
      body: utf8.decode(
        await incoming.fold<List<int>>([], (all, part) => all..addAll(part)),
        allowMalformed: true,
      ),
    );
    requests.add(request);
    final handler = _hosts[host];
    try {
      if (handler == null) {
        problems.add('no test host answers $request');
        response.statusCode = HttpStatus.badGateway;
      } else {
        await handler(request, response);
      }
    } on SocketException {
      // The app hung up first.
    } catch (error, stack) {
      problems.add('$request: $error\n$stack');
      try {
        response.statusCode = HttpStatus.internalServerError;
      } on StateError {
        // The headers are already out.
      }
    }
    try {
      await response.close();
    } catch (_) {
      // The app hung up first.
    }
  }

  static Map<String, String> _headers(HttpHeaders headers) {
    final out = <String, String>{};
    headers.forEach((name, values) => out[name] = values.join(', '));
    return out;
  }
}
