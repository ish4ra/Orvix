// Orvix Managed that answers, but only ever with a temporary error, while the
// user has a Gemini key of their own.
//
// The server's Gemini key is shared by every user. Once Google limits it,
// `translate-subtitle-si` answers 429 `rate_limited` to each request, for
// the rest of the day if the daily limit is used up. The app went on asking
// and never used the key that would have worked.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orvix/ai_subtitles/ai_subtitle_controller.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/core/subtitle_timeline.dart';
import 'package:orvix/ai_subtitles/translate/contract/prompt_builder.dart';
import 'package:orvix/ai_subtitles/translate/provider.dart';
import 'package:orvix/ai_subtitles/translate/provider_registry.dart';
import 'package:orvix/ai_subtitles/translate/providers/key_fallback_provider.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_playback_clock.dart';
import 'fakes/manual_time_source.dart';
import 'fakes/scripted_provider.dart';

const _embedded = SourceIdentity(kind: 'embedded', locator: '2');

void main() {
  group('KeyFallbackProvider', () {
    late ManualTimeSource time;
    late ScriptedProvider orvix;
    late ScriptedProvider own;
    late KeyFallbackProvider provider;

    setUp(() {
      time = ManualTimeSource();
      orvix = ScriptedProvider(kind: ProviderKind.orvixManaged);
      own = ScriptedProvider(onCall: (call) => Future(call.replyAll));
      provider = KeyFallbackProvider(
        primary: orvix,
        fallback: own,
        session: ManagedSession(clock: () => time.now),
      );
    });

    /// Sends one request that Orvix Managed takes [seconds] to answer, and
    /// returns the lines and errors that came back.
    Future<List<TranslatedItem>> ask(
      void Function(ScriptedCall call) answer, {
      int seconds = 0,
    }) async {
      final events = provider
          .translate(TranslationRequest(
            prompt: const PromptBuilder()
                .build(items: const [PromptItem('1', 'Say my name.')]),
          ))
          .toList();
      await pumpEventQueue();
      time.advance(Duration(seconds: seconds));
      if (orvix.open.isNotEmpty) answer(orvix.open.single);
      return events;
    }

    void Function(ScriptedCall) failing(ErrorClass error) =>
        (call) => call.fail(error);

    for (final error in [
      ErrorClass.rateLimited,
      ErrorClass.transient,
      ErrorClass.malformed,
    ]) {
      test('$error for 20 seconds: the own key takes over', () async {
        for (var i = 0; i < 20; i++) {
          expect((await ask(failing(error))).single, isA<BatchFailed>());
          time.advance(const Duration(seconds: 1));
        }
        expect(own.calls, isEmpty);

        expect((await ask(failing(error))).single, isA<ItemOk>());
        await ask(failing(error));
        expect(orvix.calls, hasLength(21), reason: 'not asked again');
      });
    }

    test('one request that hangs that long is enough', () async {
      expect((await ask(failing(ErrorClass.transient), seconds: 19)).single,
          isA<BatchFailed>());
      expect((await ask(failing(ErrorClass.transient), seconds: 1)).single,
          isA<ItemOk>());
    });

    test('a line in between starts it over', () async {
      await ask(failing(ErrorClass.rateLimited));
      await ask((call) => call.replyAll(), seconds: 15);
      await ask(failing(ErrorClass.rateLimited), seconds: 15);
      expect(own.calls, isEmpty);
      // The quiet time counts from the last line, not from the request.
      await ask((call) {
        call.item('1');
        time.advance(const Duration(seconds: 5));
        call.fail(ErrorClass.transient);
      }, seconds: 60);
      expect(own.calls, isEmpty);
    });

    for (final error in [ErrorClass.offline, ErrorClass.refusal]) {
      test('$error does not count: the own key would not help', () async {
        for (var i = 0; i < 5; i++) {
          await ask(failing(error), seconds: 30);
        }
        expect(own.calls, isEmpty);
      });
    }
  });

  // The whole engine, with the real providers and what the server really
  // sends (see `upstreamFailure` in the function's v2.ts).
  for (final (status, body) in [
    (429, '{"error":"rate_limited","status":429,"retryAfterSeconds":20}'),
    (503, '{"error":"translation_unavailable","status":503}'),
  ]) {
    test('Sinhala comes from the own key when Orvix keeps answering $status',
        () async {
      SharedPreferences.setMockInitialValues({});
      final time = ManualTimeSource();
      final asked = <String>[];
      final controller = AiSubtitleController(
        preferences: V2EnginePreferences(),
        registry: ProviderRegistry(
          clientFactory: () => MockClient((request) async {
            asked.add(request.url.host);
            if (request.url.host == 'orvix.example') {
              return http.Response(body, status, headers: const {
                'content-type': 'application/json',
                'retry-after': '20',
              });
            }
            final ids = RegExp(r'^(\d+)\|', multiLine: true).allMatches(
                (jsonDecode(request.body)['contents'][0]['parts'][0]['text']
                        as String)
                    .split('ITEMS:\n')
                    .last);
            return http.Response.bytes(
              utf8.encode('data: ${jsonEncode({
                    'candidates': [
                      {
                        'content': {
                          'parts': [
                            {
                              'text': [
                                for (final id in ids)
                                  '${id[1]}|${fakeSinhalaFor(id[1]!)}\n',
                              ].join(),
                            },
                          ],
                        },
                        'finishReason': 'STOP',
                      },
                    ],
                  })}\r\n\r\n'),
              200,
              headers: const {'content-type': 'text/event-stream'},
            );
          }),
        ),
        managedAuth: ManagedAuth(
          endpoint: 'https://orvix.example/functions/v1/translate-subtitle-si',
          publicApiKey: 'anon',
          accessToken: () async => 'user-session',
        ),
        savedGeminiKey: () async => 'made-up-gemini-key-0001',
        storeRoot: () async => null,
        timerFactory: manualTimers(time),
        monotonicNow: () => time.now,
      )..attachClock(FakePlaybackClock(time: time));

      await controller.startSession(mediaIdentity: 'tt1');
      var seconds = 0;
      // An embedded track that is still being read: a longer transcript, and
      // with it a new provider, every few seconds.
      while (controller.snapshot.translatedCueCount == 0 && seconds < 120) {
        if (seconds % 9 == 0) {
          await controller.setTranscript(
              SubtitleTimeline(dialogueCues(10 + seconds)),
              source: _embedded);
        }
        await pumpEventQueue();
        time.advance(const Duration(seconds: 1));
        await pumpEventQueue();
        seconds++;
      }
      expect(controller.snapshot.translatedCueCount, greaterThan(0));
      expect(seconds, inInclusiveRange(20, 50));

      asked.clear();
      await controller.setTranscript(SubtitleTimeline(dialogueCues(300)),
          source: _embedded);
      await pumpEventQueue();
      expect(asked.toSet(), {'generativelanguage.googleapis.com'});
      controller.dispose();
    });
  }
}
