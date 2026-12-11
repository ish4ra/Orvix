import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/cancel_token.dart';
import '../provider.dart';
import '../redactor.dart';
import '../validation/error_taxonomy.dart';

/// Creates the HTTP client for one request. Each request gets its own
/// client, so cancelling one closes only that connection.
typedef HttpClientFactory = http.Client Function();

/// Receives redacted diagnostic lines.
typedef TraceSink = void Function(String line);

/// One server-sent event.
class SseEvent {
  const SseEvent(this.event, this.data);

  /// The `event:` name, or `message` when none was given.
  final String event;

  /// The `data:` lines joined by `\n`.
  final String data;
}

/// Decodes a server-sent event stream. Bytes go through a chunked UTF-8
/// decoder, so a multi-byte character split between network chunks is
/// decoded whole.
Stream<SseEvent> decodeSse(Stream<List<int>> bytes) async* {
  var event = 'message';
  final data = <String>[];
  await for (final line
      in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (data.isNotEmpty) yield SseEvent(event, data.join('\n'));
      event = 'message';
      data.clear();
      continue;
    }
    if (line.startsWith(':')) continue;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    if (field == 'data') {
      data.add(value);
    } else if (field == 'event') {
      event = value.isEmpty ? 'message' : value;
    }
  }
  if (data.isNotEmpty) yield SseEvent(event, data.join('\n'));
}

/// Reads at most [limit] bytes of [stream] as text.
Future<String> readBounded(Stream<List<int>> stream,
    {int limit = 64 * 1024}) async {
  final bytes = <int>[];
  await for (final chunk in stream) {
    final room = limit - bytes.length;
    if (room <= 0) break;
    bytes.addAll(chunk.length > room ? chunk.sublist(0, room) : chunk);
    if (bytes.length >= limit) break;
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// Runs HTTP requests for a provider with per-request clients,
/// cooperative cancellation, an overall timeout, error classification and
/// redacted tracing.
class ProviderHttp {
  ProviderHttp({
    HttpClientFactory? clientFactory,
    Redactor? redactor,
    this.trace,
    DateTime Function()? now,
  })  : clientFactory = clientFactory ?? http.Client.new,
        redactor = redactor ?? Redactor(),
        _now = now ?? DateTime.now;

  final HttpClientFactory clientFactory;
  final Redactor redactor;
  final TraceSink? trace;
  final DateTime Function() _now;

  void log(String line) => trace?.call(redactor.redact(line));

  ClassifiedError _redacted(ClassifiedError error) => ClassifiedError(
        error.errorClass,
        message: redactor.redact(error.message),
        statusCode: error.statusCode,
        retryAfter: error.retryAfter,
      );

  /// Sends [request] and hands a 2xx response to [onSuccess], which adds
  /// events to the returned stream. A non-2xx response, an exception, a
  /// cancellation of [cancel] or the [timeout] ends the stream with a
  /// [BatchFailed]. Cancelling the stream subscription aborts the request.
  Stream<TranslatedItem> run({
    required http.BaseRequest Function() request,
    required CancelToken cancel,
    required Duration timeout,
    required Future<void> Function(
      http.StreamedResponse response,
      Stream<List<int>> body,
      void Function(TranslatedItem event) emit,
    ) onSuccess,
    String label = 'request',
  }) {
    final controller = StreamController<TranslatedItem>();
    final abort = Completer<ClassifiedError>();
    http.Client? client;
    var finished = false;

    void abortWith(ClassifiedError error) {
      if (finished || abort.isCompleted) return;
      abort.complete(error);
      client?.close();
    }

    controller.onCancel =
        () => abortWith(const ClassifiedError(ErrorClass.cancelled));
    controller.onListen = () async {
      final unregister = cancel.onCancel(
          (_) => abortWith(const ClassifiedError(ErrorClass.cancelled)));
      final timer = Timer(timeout, () {
        abortWith(
            const ClassifiedError(ErrorClass.transient, message: 'timeout'));
      });
      void emit(TranslatedItem event) {
        if (!controller.isClosed) controller.add(event);
      }

      final started = _now();
      try {
        cancel.throwIfCancelled();
        client = clientFactory();
        final built = request();
        log('$label ${built.method} ${built.url}');
        final response = await Future.any(<Future<http.StreamedResponse>>[
          client!.send(built),
          abort.future.then<http.StreamedResponse>(
              (error) => throw TranslationFailure(error)),
        ]);
        final body = _guard(response.stream, abort.future);
        if (response.statusCode < 200 || response.statusCode >= 300) {
          final text = await readBounded(body);
          final error = _redacted(ErrorClassifier.fromHttp(
            status: response.statusCode,
            headers: response.headers,
            body: text,
            now: _now(),
          ));
          log('$label failed: $error');
          emit(BatchFailed(error));
        } else {
          await onSuccess(response, body, emit);
          log('$label done in ${_now().difference(started).inMilliseconds} ms');
        }
      } catch (error) {
        final classified = abort.isCompleted
            ? await abort.future
            : ErrorClassifier.fromException(error);
        final redacted = _redacted(classified);
        log('$label failed: $redacted');
        emit(BatchFailed(redacted));
      } finally {
        finished = true;
        timer.cancel();
        unregister();
        client?.close();
        if (!controller.isClosed) await controller.close();
      }
    };
    return controller.stream;
  }

  /// [source] until [aborted] completes, then an error.
  static Stream<List<int>> _guard(
    Stream<List<int>> source,
    Future<ClassifiedError> aborted,
  ) {
    late StreamSubscription<List<int>> subscription;
    final controller = StreamController<List<int>>();
    controller.onListen = () {
      subscription = source.listen(
        controller.add,
        onError: controller.addError,
        onDone: controller.close,
      );
      aborted.then((error) {
        if (controller.isClosed) return;
        subscription.cancel();
        controller.addError(TranslationFailure(error));
        controller.close();
      });
    };
    controller.onPause = () => subscription.pause();
    controller.onResume = () => subscription.resume();
    controller.onCancel = () => subscription.cancel();
    return controller.stream;
  }

  /// Runs a request to completion and returns its status and body, for
  /// probes. Throws [TranslationFailure] on failure.
  Future<({int status, String body, Map<String, String> headers})> fetch({
    required http.BaseRequest Function() request,
    required CancelToken cancel,
    required Duration timeout,
  }) async {
    cancel.throwIfCancelled();
    final client = clientFactory();
    final unregister = cancel.onCancel((_) => client.close());
    try {
      final built = request();
      log('probe ${built.method} ${built.url}');
      final response = await client.send(built).timeout(timeout);
      final body = await readBounded(response.stream).timeout(timeout);
      return (
        status: response.statusCode,
        body: body,
        headers: response.headers
      );
    } catch (error) {
      if (cancel.isCancelled) {
        throw const TranslationFailure(ClassifiedError(ErrorClass.cancelled));
      }
      throw TranslationFailure(_redacted(ErrorClassifier.fromException(error)));
    } finally {
      unregister();
      client.close();
    }
  }

  /// Classifies a probe response.
  ClassifiedError classify(
          int status, String body, Map<String, String> headers) =>
      _redacted(ErrorClassifier.fromHttp(
          status: status, headers: headers, body: body, now: _now()));
}
