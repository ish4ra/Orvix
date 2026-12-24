import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/translate/contract/prompt_builder.dart';
import 'package:orvix/ai_subtitles/translate/provider.dart';
import 'package:orvix/ai_subtitles/translate/provider_config.dart';
import 'package:orvix/ai_subtitles/translate/provider_registry.dart';
import 'package:orvix/ai_subtitles/translate/providers/gemini_direct_provider.dart';
import 'package:orvix/ai_subtitles/translate/providers/http_support.dart';
import 'package:orvix/ai_subtitles/translate/providers/openai_compatible_provider.dart';
import 'package:orvix/ai_subtitles/translate/providers/orvix_managed_provider.dart';
import 'package:orvix/ai_subtitles/translate/redactor.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';

const String fakeGeminiKey = 'AIzaSyFAKE-orvix-test-key-000000000000000';
const String fakeOpenAiKey = 'sk-or-v1-FAKEorvixTESTkey0000000000000000';
const String fakeJwt = 'eyJhbGciOiJIUzI1NiJ9.FAKE-orvix-user.signature0000';

/// Records every request and lets a test serve chunked replies.
class Recorder {
  final List<http.BaseRequest> requests = <http.BaseRequest>[];
  final List<String> bodies = <String>[];
  int closed = 0;
  int created = 0;

  HttpClientFactory factory(
    Future<http.StreamedResponse> Function(http.BaseRequest request) handler,
  ) =>
      () {
        created++;
        return _TrackingClient(
          MockClient.streaming((request, body) async {
            requests.add(request);
            bodies.add(utf8.decode(await body.toBytes()));
            return handler(request);
          }),
          () => closed++,
        );
      };
}

class _TrackingClient extends http.BaseClient {
  _TrackingClient(this._inner, this._onClose);

  final http.Client _inner;
  final void Function() _onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() {
    _onClose();
    _inner.close();
  }
}

http.StreamedResponse chunked(
  List<List<int>> chunks, {
  int status = 200,
  String contentType = 'text/event-stream',
  Map<String, String> headers = const <String, String>{},
}) =>
    http.StreamedResponse(
      Stream<List<int>>.fromIterable(chunks),
      status,
      headers: <String, String>{'content-type': contentType, ...headers},
    );

http.StreamedResponse text(String body,
        {int status = 200,
        String contentType = 'application/json',
        Map<String, String> headers = const <String, String>{}}) =>
    chunked(<List<int>>[utf8.encode(body)],
        status: status, contentType: contentType, headers: headers);

/// Splits [bytes] into pieces of [size], cutting through multi-byte
/// characters on purpose.
List<List<int>> slices(List<int> bytes, int size) => <List<int>>[
      for (var i = 0; i < bytes.length; i += size)
        bytes.sublist(i, i + size > bytes.length ? bytes.length : i + size),
    ];

String geminiChunk(String text, {String? finish}) =>
    'data: ${jsonEncode(<String, Object>{
          'candidates': <Object>[
            <String, Object>{
              'content': <String, Object>{
                'role': 'model',
                'parts': <Object>[
                  <String, Object>{'text': text},
                ],
              },
              if (finish != null) 'finishReason': finish,
            },
          ],
        })}\r\n\r\n';

String openAiChunk(String content, {String? finish}) =>
    'data: ${jsonEncode(<String, Object>{
          'choices': <Object>[
            <String, Object?>{
              'index': 0,
              'delta': <String, String>{'content': content},
              'finish_reason': finish,
            },
          ],
        })}\n\n';

PromptBundle bundle({ResponseProtocol protocol = ResponseProtocol.lines}) =>
    const PromptBuilder().build(
      items: const <PromptItem>[
        PromptItem('1', 'Sri Lanka is beautiful.'),
        PromptItem('2a', 'Who is it?'),
        PromptItem('2b', 'Me.'),
      ],
      protocol: protocol,
    );

Future<List<TranslatedItem>> collect(Stream<TranslatedItem> stream) =>
    stream.toList();

void main() {
  late Recorder recorder;
  late List<String> trace;

  setUp(() {
    recorder = Recorder();
    trace = <String>[];
  });

  ProviderHttp httpFor(
    Future<http.StreamedResponse> Function(http.BaseRequest) handler,
  ) =>
      ProviderHttp(clientFactory: recorder.factory(handler), trace: trace.add);

  group('GeminiDirectProvider', () {
    GeminiDirectProvider gemini(
      Future<http.StreamedResponse> Function(http.BaseRequest) handler,
    ) =>
        GeminiDirectProvider(apiKey: fakeGeminiKey, http: httpFor(handler));

    test('streams SSE lines, including Sinhala split inside UTF-8 bytes',
        () async {
      final sse = geminiChunk('1|ශ්‍රී ලංකාව ලස්සනයි.\n2a|ඒ කවු') +
          geminiChunk('ද?\n2b|මම.', finish: 'STOP');
      final provider =
          gemini((_) async => chunked(slices(utf8.encode(sse), 7)));
      final events = await collect(
          provider.translate(TranslationRequest(prompt: bundle())));
      expect(events, const <TranslatedItem>[
        ItemOk('1', 'ශ්‍රී ලංකාව ලස්සනයි.'),
        ItemOk('2a', 'ඒ කවුද?'),
        ItemOk('2b', 'මම.'),
      ]);

      final request = recorder.requests.single;
      expect(request.method, 'POST');
      expect(
          request.url.toString(),
          'https://generativelanguage.googleapis.com/v1beta/models/'
          'gemini-3.1-flash-lite:streamGenerateContent?alt=sse');
      expect(request.url.queryParameters.containsKey('key'), isFalse);
      expect(request.headers['x-goog-api-key'], fakeGeminiKey);
      final body = jsonDecode(recorder.bodies.single) as Map<String, dynamic>;
      expect(body['generationConfig']['thinkingConfig'],
          <String, String>{'thinkingLevel': 'minimal'});
      expect(
          (body['safetySettings'] as List).map((s) => s['threshold']).toSet(),
          <String>{'BLOCK_NONE'});
      expect((body['safetySettings'] as List), hasLength(4));
      expect(body['systemInstruction']['parts'][0]['text'], bundle().system);
      expect(recorder.closed, 1, reason: 'per-request client is closed');
    });

    test('emits the first item before the reply ends', () async {
      final controller = StreamController<List<int>>();
      final provider = gemini((_) async => http.StreamedResponse(
          controller.stream, 200,
          headers: <String, String>{'content-type': 'text/event-stream'}));
      final events = <TranslatedItem>[];
      final done = Completer<void>();
      provider
          .translate(TranslationRequest(prompt: bundle()))
          .listen(events.add, onDone: done.complete);
      controller.add(utf8.encode(geminiChunk('1|එක\n2a|')));
      await pumpUntil(() => events.isNotEmpty);
      expect(events, const <TranslatedItem>[ItemOk('1', 'එක')]);
      controller.add(utf8.encode(geminiChunk('දෙක\n2b|තුන\n')));
      await controller.close();
      await done.future;
      expect(events, hasLength(3));
    });

    test('uses generateContent with a JSON schema for the JSON protocol',
        () async {
      final reply = jsonEncode(<String, Object>{
        'candidates': <Object>[
          <String, Object>{
            'content': <String, Object>{
              'parts': <Object>[
                <String, String>{
                  'text':
                      '{"items":[{"id":"1","si":"එක"},{"id":"2a","si":"දෙක"},'
                          '{"id":"2b","si":"තුන"},{"id":"9","si":"x"}]}',
                },
              ],
            },
            'finishReason': 'STOP',
          },
        ],
      });
      final provider = gemini((_) async => text(reply));
      final events = await collect(provider.translate(
          TranslationRequest(prompt: bundle(protocol: ResponseProtocol.json))));
      expect(events.whereType<ItemOk>().map((e) => e.id),
          <String>['1', '2a', '2b']);
      expect(events.whereType<ItemRejected>().single.reason, 'unknown id');
      expect(recorder.requests.single.url.path,
          '/v1beta/models/gemini-3.1-flash-lite:generateContent');
      final body = jsonDecode(recorder.bodies.single) as Map<String, dynamic>;
      expect(body['generationConfig']['responseMimeType'], 'application/json');
      expect(body['generationConfig']['responseJsonSchema'],
          isA<Map<String, dynamic>>());
    });

    test('reports refusals from finishReason and blockReason', () async {
      final partial = gemini((_) async => chunked(
          <List<int>>[utf8.encode(geminiChunk('1|එක\n', finish: 'SAFETY'))]));
      final events = await collect(
          partial.translate(TranslationRequest(prompt: bundle())));
      expect(events.first, const ItemOk('1', 'එක'));
      expect((events.last as BatchFailed).error.errorClass, ErrorClass.refusal);

      final blocked = gemini((_) async => chunked(<List<int>>[
            utf8.encode(
                'data: {"promptFeedback":{"blockReason":"PROHIBITED_CONTENT"}}\n\n'),
          ]));
      final failed = await collect(
          blocked.translate(TranslationRequest(prompt: bundle())));
      expect(failed.single, isA<BatchFailed>());
      expect(
          (failed.single as BatchFailed).error.errorClass, ErrorClass.refusal);
      expect((failed.single as BatchFailed).error.message,
          contains('PROHIBITED_CONTENT'));
    });

    test('classifies HTTP and network failures', () async {
      Future<ClassifiedError> failure(
          Future<http.StreamedResponse> Function(http.BaseRequest)
              handler) async {
        final events = await collect(
            gemini(handler).translate(TranslationRequest(prompt: bundle())));
        return (events.single as BatchFailed).error;
      }

      final minute = await failure((_) async => text(
          '{"error":{"code":429,"status":"RESOURCE_EXHAUSTED","details":[{"violations":'
          '[{"quotaId":"GenerateRequestsPerMinutePerProjectPerModel"}]},'
          '{"retryDelay":"21s"}]}}',
          status: 429));
      expect(minute.errorClass, ErrorClass.rateLimited);
      expect(minute.retryAfter, const Duration(seconds: 21));

      final daily = await failure((_) async => text(
          '{"error":{"code":429,"details":[{"violations":[{"quotaId":'
          '"GenerateRequestsPerDayPerProjectPerModel-FreeTier"}]}]}}',
          status: 429));
      expect(daily.errorClass, ErrorClass.dailyQuota);

      expect((await failure((_) async => text('{}', status: 401))).errorClass,
          ErrorClass.auth);
      expect(
          (await failure((_) async => throw http.ClientException(
                  'Failed host lookup: generativelanguage.googleapis.com')))
              .errorClass,
          ErrorClass.offline);
      expect(
          (await failure((_) async =>
                  text('not sse', contentType: 'text/event-stream')))
              .errorClass,
          ErrorClass.malformed);
    });

    test('cancellation aborts the request and closes its client', () async {
      final controller = StreamController<List<int>>();
      final provider = gemini((_) async => http.StreamedResponse(
          controller.stream, 200,
          headers: <String, String>{'content-type': 'text/event-stream'}));
      final source = CancelTokenSource();
      final events = <TranslatedItem>[];
      final done = Completer<void>();
      provider
          .translate(TranslationRequest(prompt: bundle(), cancel: source.token))
          .listen(events.add, onDone: done.complete);
      controller.add(utf8.encode(geminiChunk('1|එක\n')));
      await pumpUntil(() => events.isNotEmpty);
      source.cancel('seek');
      await done.future.timeout(const Duration(seconds: 5));
      expect(events.first, const ItemOk('1', 'එක'));
      expect(
          (events.last as BatchFailed).error.errorClass, ErrorClass.cancelled);
      expect(recorder.closed, greaterThanOrEqualTo(1));
      await controller.close();
    });

    test('times out a stalled reply as transient', () async {
      final controller = StreamController<List<int>>();
      final provider = gemini((_) async => http.StreamedResponse(
          controller.stream, 200,
          headers: <String, String>{'content-type': 'text/event-stream'}));
      final events = await collect(provider.translate(TranslationRequest(
          prompt: bundle(), timeout: const Duration(milliseconds: 50))));
      final error = (events.single as BatchFailed).error;
      expect(error.errorClass, ErrorClass.transient);
      expect(error.message, 'timeout');
      await controller.close();
    });

    test('probe reports success and failures', () async {
      expect((await gemini((_) async => text('{"candidates":[]}')).probe()).ok,
          isTrue);
      final bad = await gemini((_) async => text(
          '{"error":{"code":400,"message":"API key not valid. $fakeGeminiKey",'
          '"status":"INVALID_ARGUMENT"}}',
          status: 400)).probe();
      expect(bad.ok, isFalse);
      expect(bad.error!.errorClass, ErrorClass.auth);
      expect(
          recorder.requests
              .every((r) => r.headers['x-goog-api-key'] == fakeGeminiKey),
          isTrue);
      expect(
          recorder.requests
              .every((r) => !r.url.toString().contains(fakeGeminiKey)),
          isTrue);
    });
  });

  group('OpenAiCompatibleProvider', () {
    OpenAiCompatibleProvider openAi(
      Future<http.StreamedResponse> Function(http.BaseRequest) handler, {
      String endpoint = 'https://openrouter.ai/api/v1/',
      String? apiKey = fakeOpenAiKey,
      bool streaming = true,
      bool jsonSchema = false,
    }) =>
        OpenAiCompatibleProvider(
          endpoint: endpoint,
          model: 'test/model',
          apiKey: apiKey,
          supportsStreaming: streaming,
          supportsJsonSchema: jsonSchema,
          http: httpFor(handler),
        );

    test('streams chat completion deltas with a bearer key', () async {
      final sse =
          '${openAiChunk('1|ශ්‍රී ලංකාව\n2')}${openAiChunk('a|ඒ කවුද?\n2b|')}'
          '${openAiChunk('මම.', finish: 'stop')}data: [DONE]\n\n';
      final provider =
          openAi((_) async => chunked(slices(utf8.encode(sse), 5)));
      final events = await collect(
          provider.translate(TranslationRequest(prompt: bundle())));
      expect(events, const <TranslatedItem>[
        ItemOk('1', 'ශ්‍රී ලංකාව'),
        ItemOk('2a', 'ඒ කවුද?'),
        ItemOk('2b', 'මම.'),
      ]);
      final request = recorder.requests.single;
      expect(request.url.toString(),
          'https://openrouter.ai/api/v1/chat/completions');
      expect(request.headers['Authorization'], 'Bearer $fakeOpenAiKey');
      final body = jsonDecode(recorder.bodies.single) as Map<String, dynamic>;
      expect(body['stream'], isTrue);
      expect(body['model'], 'test/model');
      expect(body['messages'][0]['role'], 'system');
    });

    test('omits Authorization for keyless local servers', () async {
      final provider = openAi(
        (_) async => text(jsonEncode(<String, Object>{
          'choices': <Object>[
            <String, Object>{
              'message': <String, String>{'content': '1|එක\n2a|දෙක\n2b|තුන'},
              'finish_reason': 'stop',
            },
          ],
        })),
        endpoint: 'http://127.0.0.1:11434/v1',
        apiKey: null,
      );
      final events = await collect(
          provider.translate(TranslationRequest(prompt: bundle())));
      expect(events.whereType<ItemOk>(), hasLength(3),
          reason: 'a JSON reply to a stream request is still read');
      expect(recorder.requests.single.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('authorization')));
      expect(provider.descriptor.requiresKey, isFalse);
    });

    test('uses a non-stream JSON request for the JSON protocol', () async {
      final provider = openAi(
        (_) async => text(jsonEncode(<String, Object>{
          'choices': <Object>[
            <String, Object>{
              'message': <String, String>{
                'content':
                    '{"items":[{"id":"1","si":"එක"},{"id":"2a","si":"දෙක"},'
                        '{"id":"2b","si":"තුන"}]}',
              },
              'finish_reason': 'stop',
            },
          ],
        })),
        jsonSchema: true,
      );
      final events = await collect(provider.translate(
          TranslationRequest(prompt: bundle(protocol: ResponseProtocol.json))));
      expect(events.whereType<ItemOk>(), hasLength(3));
      final body = jsonDecode(recorder.bodies.single) as Map<String, dynamic>;
      expect(body['stream'], isFalse);
      expect(body['response_format']['type'], 'json_schema');
    });

    test('reports content_filter, in-stream errors and quota', () async {
      final filtered = openAi((_) async => chunked(<List<int>>[
            utf8.encode(
                '${openAiChunk('1|එක\n', finish: 'content_filter')}data: [DONE]\n\n')
          ]));
      final events = await collect(
          filtered.translate(TranslationRequest(prompt: bundle())));
      expect((events.last as BatchFailed).error.errorClass, ErrorClass.refusal);

      final inStream = openAi((_) async => chunked(<List<int>>[
            utf8.encode(
                'data: {"error":{"code":429,"message":"Rate limit exceeded: '
                'too many requests per minute"}}\n\n'),
          ]));
      final error = await collect(
          inStream.translate(TranslationRequest(prompt: bundle())));
      expect((error.single as BatchFailed).error.errorClass,
          ErrorClass.rateLimited);

      final credits = openAi((_) async => text(
          '{"error":{"code":402,"message":"Insufficient credits"}}',
          status: 402));
      final quota = await collect(
          credits.translate(TranslationRequest(prompt: bundle())));
      expect((quota.single as BatchFailed).error.errorClass,
          ErrorClass.dailyQuota);
    });

    test('enforces the endpoint URL policy', () {
      for (final allowed in <String>[
        'https://api.groq.com/openai/v1',
        'http://127.0.0.1:11434/v1',
        'http://127.8.9.10/v1',
        'http://localhost:1234/v1',
        'http://[::1]:8080/v1',
        'http://10.1.2.3:8080/v1',
        'http://172.16.0.5/v1',
        'http://172.31.255.255/v1',
        'http://192.168.1.20:11434/v1',
        'http://my-pc.local:11434/v1',
      ]) {
        expect(EndpointPolicy.isAllowed(allowed), isTrue, reason: allowed);
      }
      for (final rejected in <String>[
        'http://api.example.com/v1',
        'http://8.8.8.8/v1',
        'http://172.32.0.1/v1',
        'http://192.169.1.1/v1',
        'http://10.0.0.1.evil.com/v1',
        'http://localhost.evil.com/v1',
        'http://local/v1',
        'https://user:pass@api.example.com/v1',
        'ftp://127.0.0.1/v1',
        'https://api.example.com/v1#frag',
        'not a url',
        '/relative/path',
      ]) {
        expect(EndpointPolicy.isAllowed(rejected), isFalse, reason: rejected);
      }
      expect(EndpointPolicy.validate('https://x.ai/v1///').path, '/v1');
      expect(
        () => OpenAiCompatibleProvider(
            endpoint: 'http://api.example.com/v1', model: 'm'),
        throwsA(isA<ProviderConfigException>()),
      );
      expect(
        () => OpenAiCompatibleProvider(
            endpoint: 'https://api.example.com/v1',
            model: 'm',
            extraHeaders: const <String, String>{'Authorization': 'x'}),
        throwsA(isA<ProviderConfigException>()),
      );
    });
  });

  group('OrvixManagedProvider', () {
    OrvixManagedProvider managed(
      Future<http.StreamedResponse> Function(http.BaseRequest) handler, {
      String? token = fakeJwt,
    }) =>
        OrvixManagedProvider(
          endpoint:
              'https://example.supabase.co/functions/v1/translate-subtitle-si',
          publicApiKey: 'public-anon-key-for-tests',
          accessToken: () async => token,
          http: httpFor(handler),
        );

    test('rejects guests without any network request', () async {
      final provider = managed((_) async => text('{}'), token: null);
      final events = await collect(
          provider.translate(TranslationRequest(prompt: bundle())));
      expect((events.single as BatchFailed).error.errorClass, ErrorClass.auth);
      expect((await provider.probe()).error!.errorClass, ErrorClass.auth);
      expect(recorder.created, 0);
      expect(recorder.requests, isEmpty);
    });

    test('sends the v2 contract with the user JWT and no user key', () async {
      final sse = 'data: 1|ශ්‍රී ලංකාව\n\ndata: 2a|ඒ කවු'
          'ද?\n\ndata: 2b|මම.\n\nevent: done\ndata: {"finishReason":"STOP"}\n\n'
          'data: [DONE]\n\n';
      final provider =
          managed((_) async => chunked(slices(utf8.encode(sse), 4)));
      final events = await collect(
          provider.translate(TranslationRequest(prompt: bundle())));
      expect(events, const <TranslatedItem>[
        ItemOk('1', 'ශ්‍රී ලංකාව'),
        ItemOk('2a', 'ඒ කවුද?'),
        ItemOk('2b', 'මම.'),
      ]);
      final request = recorder.requests.single;
      final headerNames =
          request.headers.keys.map((k) => k.toLowerCase()).toSet();
      expect(request.headers['Authorization'], 'Bearer $fakeJwt');
      expect(request.headers['apikey'], 'public-anon-key-for-tests');
      expect(headerNames, isNot(contains('x-orvix-gemini-key')));
      expect(headerNames, isNot(contains('x-goog-api-key')));
      final body = jsonDecode(recorder.bodies.single) as Map<String, dynamic>;
      expect(body['v'], 2);
      expect(body['tone'], 'spoken');
      expect(body['items'], <Object>[
        <String, String>{'id': '1', 'en': 'Sri Lanka is beautiful.'},
        <String, String>{'id': '2a', 'en': 'Who is it?'},
        <String, String>{'id': '2b', 'en': 'Me.'},
      ]);
      expect(body.keys, isNot(contains('system')),
          reason: 'the server builds the prompt');
      final raw = recorder.bodies.single + request.headers.toString();
      expect(raw, isNot(contains('AIza')));
      expect(raw.toLowerCase(), isNot(contains('gemini')));
    });

    group('with a token that the server refuses', () {
      const newJwt = 'eyJhbGciOiJIUzI1NiJ9.FAKE-orvix-user.signature0001';
      var renewals = 0;

      Future<List<TranslatedItem>> translate(
          {required Future<String?> Function() renew, String? accepted}) {
        renewals = 0;
        final provider = OrvixManagedProvider(
          endpoint:
              'https://example.supabase.co/functions/v1/translate-subtitle-si',
          publicApiKey: 'public-anon-key-for-tests',
          accessToken: () async => fakeJwt,
          renewedAccessToken: () {
            renewals++;
            return renew();
          },
          http: httpFor((request) async =>
              request.headers['Authorization'] == 'Bearer $accepted'
                  ? chunked(<List<int>>[
                      utf8.encode('data: 1|එක\n\ndata: 2a|දෙක\n\n'
                          'data: 2b|තුන\n\ndata: [DONE]\n\n'),
                    ])
                  : text('{"error":"auth_required"}', status: 401)),
        );
        return collect(
            provider.translate(TranslationRequest(prompt: bundle())));
      }

      test('renews it and sends the lines again', () async {
        final events =
            await translate(renew: () async => newJwt, accepted: newJwt);
        expect(events, const <TranslatedItem>[
          ItemOk('1', 'එක'),
          ItemOk('2a', 'දෙක'),
          ItemOk('2b', 'තුන'),
        ]);
        expect(renewals, 1);
        expect(recorder.bodies, hasLength(2));
        expect(recorder.bodies.last, recorder.bodies.first);
      });

      test('gives up when the new one is refused as well', () async {
        final events = await translate(renew: () async => newJwt);
        expect(
            (events.single as BatchFailed).error.errorClass, ErrorClass.auth);
        expect(renewals, 1);
        expect(recorder.bodies, hasLength(2));
      });

      test('gives up when there is no new one', () async {
        for (final renewed in <String?>[null, fakeJwt]) {
          recorder.bodies.clear();
          final events = await translate(renew: () async => renewed);
          expect(
              (events.single as BatchFailed).error.errorClass, ErrorClass.auth);
          expect(recorder.bodies, hasLength(1));
        }
      });

      test('is not signed out by a network that is away right then', () async {
        final events = await translate(
            renew: () async => throw const SocketException('no network'));
        expect((events.single as BatchFailed).error.errorClass,
            ErrorClass.offline);
      });
    });

    test('maps server error events', () async {
      final provider = managed((_) async => chunked(<List<int>>[
            utf8.encode('data: 1|එක\n\nevent: error\n'
                'data: {"error":"daily_quota_exceeded","status":429,"retryAfterSeconds":3600}\n\n'),
          ]));
      final events = await collect(
          provider.translate(TranslationRequest(prompt: bundle())));
      expect(events.first, const ItemOk('1', 'එක'));
      final error = (events.last as BatchFailed).error;
      expect(error.errorClass, ErrorClass.dailyQuota);
      expect(error.retryAfter, const Duration(hours: 1));
    });
  });

  group('ProviderRegistry', () {
    test('has the launch presets with safe endpoints', () {
      expect(ProviderRegistry.presets.map((p) => p.id), <String>[
        'openrouter',
        'groq',
        'deepseek',
        'together',
        'ollama',
        'lmstudio',
        'llamacpp',
      ]);
      expect(ProviderRegistry.preset('ollama')!.endpoint,
          'http://127.0.0.1:11434/v1');
      expect(ProviderRegistry.preset('lmstudio')!.endpoint,
          'http://127.0.0.1:1234/v1');
      expect(ProviderRegistry.preset('llamacpp')!.endpoint,
          'http://127.0.0.1:8080/v1');
      for (final preset in ProviderRegistry.presets) {
        expect(EndpointPolicy.isAllowed(preset.endpoint), isTrue,
            reason: preset.id);
        expect(
            preset.isLocalExperimental, preset.endpoint.startsWith('http://'));
        expect(preset.requiresKey, !preset.isLocalExperimental);
      }
      expect(ProviderRegistry.preset('nope'), isNull);
    });

    test('creates providers and never serializes a key', () {
      final registry = ProviderRegistry(
          clientFactory: recorder.factory((_) async => text('{}')));
      final ollama =
          ProviderRegistry.preset('ollama')!.toConfig(model: 'gemma3:12b');
      final local = registry.create(ollama);
      expect(local.descriptor.isLocalExperimental, isTrue);
      expect(local.descriptor.kind, ProviderKind.openAiCompatible);

      final groq = ProviderRegistry.preset('groq')!.toConfig();
      expect(
          () => registry.create(groq), throwsA(isA<ProviderConfigException>()));
      expect(
          registry.create(groq, apiKey: fakeOpenAiKey).descriptor.id, 'groq');
      expect(jsonEncode(groq.toJson()), isNot(contains(fakeOpenAiKey)));
      expect(
          ProviderConfig.fromJson(
                  jsonDecode(jsonEncode(groq.toJson())) as Map<String, dynamic>)
              .toJson(),
          groq.toJson());

      expect(() => registry.create(ProviderRegistry.gemini),
          throwsA(isA<ProviderConfigException>()));
      expect(
          registry
              .create(ProviderRegistry.gemini, apiKey: fakeGeminiKey)
              .descriptor
              .kind,
          ProviderKind.geminiDirect);
      expect(() => registry.create(ProviderRegistry.orvixManaged),
          throwsA(isA<ProviderConfigException>()));
      final orvix = registry.create(ProviderRegistry.orvixManaged,
          managed: ManagedAuth(
            endpoint:
                'https://example.supabase.co/functions/v1/translate-subtitle-si',
            publicApiKey: 'anon',
            accessToken: () async => null,
          ));
      expect(orvix.descriptor.kind, ProviderKind.orvixManaged);
      expect(orvix.descriptor.supportsTarget('si'), isTrue);
      expect(orvix.descriptor.supportsTarget('si-LK'), isTrue);
      expect(orvix.descriptor.supportsTarget('ta'), isFalse);
      expect(ProviderRegistry.limitsFor(ollama).maxConcurrency, 1);
    });
  });

  group('redaction', () {
    test('a fake key never leaks into traces, errors or debug strings',
        () async {
      final echo = 'echo $fakeGeminiKey $fakeOpenAiKey $fakeJwt '
          'https://x.test/v1?key=$fakeGeminiKey';
      Future<http.StreamedResponse> leaky(http.BaseRequest request) async =>
          text(
            '{"error":{"code":401,"status":"UNAUTHENTICATED","message":"$echo"}}',
            status: 401,
            headers: <String, String>{'x-echo': echo},
          );
      Future<http.StreamedResponse> throwing(http.BaseRequest request) async =>
          throw http.ClientException('Failed host lookup: $echo', request.url);

      final strings = <String>[];
      for (final handler
          in <Future<http.StreamedResponse> Function(http.BaseRequest)>[
        leaky,
        throwing,
      ]) {
        final providers = <SubtitleTranslationProvider>[
          GeminiDirectProvider(apiKey: fakeGeminiKey, http: httpFor(handler)),
          OpenAiCompatibleProvider(
              endpoint: 'https://api.example.com/v1',
              model: 'm',
              apiKey: fakeOpenAiKey,
              http: httpFor(handler)),
          OrvixManagedProvider(
              endpoint:
                  'https://example.supabase.co/functions/v1/translate-subtitle-si',
              publicApiKey: 'anon-public',
              accessToken: () async => fakeJwt,
              http: httpFor(handler)),
        ];
        for (final provider in providers) {
          for (final protocol in ResponseProtocol.values) {
            final events = await collect(provider.translate(
                TranslationRequest(prompt: bundle(protocol: protocol))));
            strings.addAll(events.map((e) => e.toString()));
            for (final event in events.whereType<BatchFailed>()) {
              strings
                ..add(event.error.message)
                ..add(TranslationFailure(event.error).toString());
            }
          }
          final probe = await provider.probe();
          strings
            ..add(probe.toString())
            ..add(probe.error.toString());
        }
      }
      strings.addAll(trace);
      expect(trace, isNotEmpty);
      expect(strings.where((s) => s.contains('BatchFailed')), isNotEmpty);
      for (final secret in <String>[fakeGeminiKey, fakeOpenAiKey, fakeJwt]) {
        for (final s in strings) {
          expect(s.contains(secret), isFalse, reason: 'leaked in: $s');
        }
      }
      // Request URLs never carry a key either.
      for (final request in recorder.requests) {
        expect(request.url.toString(), isNot(contains(fakeGeminiKey)));
        expect(request.url.toString(), isNot(contains(fakeOpenAiKey)));
      }
      expect(Redactor().redact('?key=$fakeGeminiKey'), '?key=[REDACTED]');
    });
  });
}

/// Lets queued microtasks and stream events run until [condition] holds.
Future<void> pumpUntil(bool Function() condition) async {
  for (var i = 0; i < 1000 && !condition(); i++) {
    await Future<void>.delayed(Duration.zero);
  }
  if (!condition()) fail('condition not reached');
}
