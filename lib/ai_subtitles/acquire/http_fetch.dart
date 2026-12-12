import 'dart:async';

import 'package:http/http.dart' as http;

import '../core/cancel_token.dart';

/// Creates the HTTP client for one request. Each request gets its own
/// client, so cancelling one closes only that connection.
typedef AcquireClientFactory = http.Client Function();

/// A finished response with its whole body.
class FetchedBody {
  const FetchedBody(this.statusCode, this.bytes, this.headers);

  final int statusCode;
  final List<int> bytes;
  final Map<String, String> headers;

  bool get ok => statusCode >= 200 && statusCode < 300;
}

/// Sends [request] on its own client and reads at most [maxBytes] of the
/// body. Cancelling [cancel] closes the client, which aborts the request.
/// Returns null when cancelled, timed out, too large or on a network error:
/// sources report "not found" rather than throwing.
Future<FetchedBody?> fetchBody(
  AcquireClientFactory clientFactory,
  http.BaseRequest request,
  CancelToken cancel, {
  Duration timeout = const Duration(seconds: 20),
  int maxBytes = 8 * 1024 * 1024,
}) async {
  if (cancel.isCancelled) return null;
  final client = clientFactory();
  final unlink = cancel.onCancel((_) => client.close());
  try {
    final response = await client.send(request).timeout(timeout);
    final bytes = <int>[];
    final done = Completer<bool>();
    late final StreamSubscription<List<int>> sub;
    sub = response.stream.listen(
      (chunk) {
        bytes.addAll(chunk);
        if (bytes.length > maxBytes && !done.isCompleted) {
          done.complete(false);
          unawaited(sub.cancel());
        }
      },
      onError: (Object _) {
        if (!done.isCompleted) done.complete(false);
      },
      onDone: () {
        if (!done.isCompleted) done.complete(true);
      },
      cancelOnError: true,
    );
    final complete = await done.future.timeout(timeout, onTimeout: () {
      unawaited(sub.cancel());
      return false;
    });
    if (!complete || cancel.isCancelled) return null;
    return FetchedBody(response.statusCode, bytes, response.headers);
  } catch (_) {
    return null;
  } finally {
    unlink();
    client.close();
  }
}
