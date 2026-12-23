// The app and the `translate-subtitle-si` function agree on every request
// and reply. Both sides are checked against one file, so neither can change
// alone: supabase/functions/translate-subtitle-si/contract_test.ts reads it
// too, and gets these replies from the real function.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orvix/ai_subtitles/translate/contract/prompt_builder.dart';
import 'package:orvix/ai_subtitles/translate/provider.dart';
import 'package:orvix/ai_subtitles/translate/providers/http_support.dart';
import 'package:orvix/ai_subtitles/translate/providers/orvix_managed_provider.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';

final Map<String, dynamic> _contract = jsonDecode(
    File('test/fixtures/ai_subtitles/orvix_managed_v2.json')
        .readAsStringSync()) as Map<String, dynamic>;

final PromptBundle _prompt = const PromptBuilder().build(
  items: const <PromptItem>[
    PromptItem('41', 'We need to go.\nNow!'),
    PromptItem('42a', "Who's there?"),
    PromptItem('42b', 'Me | Sam.'),
    PromptItem('43', '♪ Row, row, row your boat ♪'),
  ],
  context: const PromptContext(
    metadata: TitleMetadata(
      title: 'Heist',
      year: 2024,
      kind: 'series',
      genres: <String>['Crime', 'Drama'],
      rating: 'TV-MA',
      season: 1,
      episode: 3,
    ),
    glossary: <String, String>{'Sam': 'සෑම්'},
    before: <ContextPair>[ContextPair('Where were you?', 'ඔයා කොහෙද හිටියේ?')],
    after: <String>["Let's go."],
  ),
);

/// The provider against a server that gives [reply]; [asked] collects the
/// bodies it was sent.
OrvixManagedProvider _provider(http.Response Function() reply,
        [List<String>? asked]) =>
    OrvixManagedProvider(
      endpoint: 'https://project.example/functions/v1/translate-subtitle-si',
      publicApiKey: 'public',
      accessToken: () async => 'user-session',
      http: ProviderHttp(
        clientFactory: () => MockClient((request) async {
          asked?.add(request.body);
          return reply();
        }),
      ),
    );

Future<List<TranslatedItem>> _translate(OrvixManagedProvider provider) =>
    provider.translate(TranslationRequest(prompt: _prompt)).toList();

http.Response _events(String reply) => http.Response.bytes(
      utf8.encode(reply),
      200,
      headers: const <String, String>{
        'content-type': 'text/event-stream; charset=utf-8'
      },
    );

void main() {
  test('a translation', () async {
    final asked = <String>[];
    final translate = _contract['translate'];
    final events = await _translate(
        _provider(() => _events(translate['reply'] as String), asked));
    expect(jsonDecode(asked.single), translate['request']);
    expect(_prompt.system, translate['prompt']['system'],
        reason: 'the server gives the model the same instructions');
    expect(_prompt.user, translate['prompt']['user']);
    expect(events, const <TranslatedItem>[
      ItemOk('41', 'අපි යන්න ඕනේ.\nදැන්ම!'),
      ItemOk('42a', 'කවුද ඔතන?'),
      ItemOk('42b', 'මම | සෑම්.'),
      ItemOk('43', '♪ ඔරුව පදින්න ♪'),
    ]);
  });

  test("a reply that Gemini's filter cut off", () async {
    final events = await _translate(
        _provider(() => _events(_contract['refused']['reply'] as String)));
    expect(events.first, const ItemOk('41', 'අපි යන්න ඕනේ.\nදැන්ම!'));
    expect((events.last as BatchFailed).error.errorClass, ErrorClass.refusal);
    expect(events, hasLength(2));
  });

  test('a reply that breaks off', () async {
    final events = await _translate(
        _provider(() => _events(_contract['brokenOff']['reply'] as String)));
    expect(events.first, const ItemOk('41', 'අපි යන්න ඕනේ.\nදැන්ම!'));
    final error = (events.last as BatchFailed).error;
    expect(error.errorClass, ErrorClass.transient);
    expect(error.message, 'translation_unavailable');
  });

  test('Test Connection', () async {
    final asked = <String>[];
    final result = await _provider(
            () => http.Response(jsonEncode(_contract['probe']['reply']), 200),
            asked)
        .probe();
    expect(result.ok, isTrue);
    expect(jsonDecode(asked.single), _contract['probe']['request']);
  });

  group('when', () {
    for (final failure in _contract['failures'] as List<dynamic>) {
      test(failure['when'], () async {
        http.Response reply() => http.Response(
              jsonEncode(failure['body']),
              failure['status'] as int,
              headers: <String, String>{
                'content-type': 'application/json; charset=utf-8',
                if (failure['retryAfter'] != null)
                  'retry-after': failure['retryAfter'] as String,
              },
            );
        final events = await _translate(_provider(reply));
        final error = (events.single as BatchFailed).error;
        expect(error.errorClass.name, failure['errorClass']);
        expect(OrvixManagedProvider.isNotSetUp(error),
            failure['notSetUp'] ?? false);
        expect(error.retryAfter?.inSeconds.toString(), failure['retryAfter']);
        final probe = await _provider(reply).probe();
        expect(probe.error?.errorClass, error.errorClass);
      });
    }
  });
}
