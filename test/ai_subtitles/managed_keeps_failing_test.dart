// Orvix Managed that answers, but only with a temporary error, while the user
// has a Gemini key of their own.
//
// The server's Gemini key is shared by every user. Once Google limits it,
// `translate-subtitle-si` answers 429 `rate_limited` to each request, for
// the rest of the day if the daily limit is used up. The app asked for 20
// seconds in vain before it used the key that would have worked: long enough
// for the lines on screen to run out.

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
    late ManagedSession session;
    late KeyFallbackProvider provider;

    setUp(() {
      time = ManualTimeSource();
      orvix = ScriptedProvider(kind: ProviderKind.orvixManaged);
      own = ScriptedProvider(onCall: (call) => Future(call.replyAll));
      session = ManagedSession(clock: () => time.now);
      provider =
          KeyFallbackProvider(primary: orvix, fallback: own, session: session);
    });

    Future<List<TranslatedItem>> send() => provider
        .translate(TranslationRequest(
          prompt: const PromptBuilder().build(items: const [
            PromptItem('1', 'Say my name.'),
            PromptItem('2', 'You are right.'),
          ]),
        ))
        .toList();

    /// Sends one request, which Orvix Managed answers with [answer] if it is
    /// asked. Returns the lines and errors that came back.
    Future<List<TranslatedItem>> ask(
        void Function(ScriptedCall call) answer) async {
      final events = send();
      await pumpEventQueue();
      if (orvix.open.isNotEmpty) answer(orvix.open.single);
      return events;
    }

    void Function(ScriptedCall) failing(ErrorClass error, {int? retryAfter}) =>
        (call) => call.fail(error,
            retryAfter:
                retryAfter == null ? null : Duration(seconds: retryAfter));

    List<String> lines(List<TranslatedItem> events) =>
        [for (final event in events.whereType<ItemOk>()) event.id];

    for (final error in [
      ErrorClass.rateLimited,
      ErrorClass.transient,
      ErrorClass.malformed,
      // A server that cannot be reached; Google may well be.
      ErrorClass.offline,
    ]) {
      test('$error: the own key answers the very same request', () async {
        final events = await ask(failing(error));
        expect(lines(events), ['1', '2']);
        expect(events.whereType<BatchFailed>(), isEmpty);
        expect(session.leftFor?.errorClass, error);
        // Orvix Managed is left alone for half a minute, then asked again.
        time.advance(const Duration(seconds: 29));
        expect(lines(await ask(failing(error))), ['1', '2']);
        expect(orvix.calls, hasLength(1));
        time.advance(const Duration(seconds: 1));
        expect(lines(await ask((call) => call.replyAll())), ['1', '2']);
        expect(orvix.calls, hasLength(2));
        expect(session.leftFor, isNull);
        await ask((call) => call.replyAll());
        expect(orvix.calls, hasLength(3), reason: 'it is back');
      });
    }

    test('the own key gets only the lines that are missing', () async {
      final events = await ask((call) => call
        ..item('1')
        ..fail(ErrorClass.transient));
      expect(lines(events), ['1', '2']);
      expect(own.calls.single.ids, ['2']);
    });

    test('a request with all its lines is not repeated', () async {
      final events = await ask((call) => call
        ..item('1')
        ..item('2')
        ..fail(ErrorClass.transient));
      expect(lines(events), ['1', '2']);
      expect(own.calls, isEmpty);
    });

    test('the pauses grow, up to five minutes', () async {
      final asked = <int>[];
      for (var seconds = 0; seconds < 1500; seconds++) {
        final before = orvix.calls.length;
        await ask(failing(ErrorClass.transient));
        if (orvix.calls.length > before) asked.add(seconds);
        time.advance(const Duration(seconds: 1));
      }
      expect(asked, [0, 30, 90, 210, 450, 750, 1050, 1350]);
      expect(own.calls, hasLength(1500), reason: 'and no line waits');
    });

    test('a server that names a longer pause gets it', () async {
      await ask(failing(ErrorClass.rateLimited, retryAfter: 120));
      time.advance(const Duration(seconds: 119));
      await ask(failing(ErrorClass.rateLimited));
      expect(orvix.calls, hasLength(1));
      time.advance(const Duration(seconds: 1));
      await ask(failing(ErrorClass.rateLimited));
      expect(orvix.calls, hasLength(2));
    });

    test('one request finds out whether Orvix is back, not all of them',
        () async {
      await ask(failing(ErrorClass.transient));
      time.advance(const Duration(seconds: 30));
      final first = send();
      final second = send();
      expect(lines(await second), ['1', '2']);
      expect(orvix.calls, hasLength(2));
      expect(own.calls, hasLength(2));
      orvix.open.single.replyAll();
      expect(lines(await first), ['1', '2']);
    });

    test('a refusal is not handed on: the same model would refuse too',
        () async {
      final events = await ask(failing(ErrorClass.refusal));
      expect(
          (events.single as BatchFailed).error.errorClass, ErrorClass.refusal);
      expect(own.calls, isEmpty);
      expect(session.leftFor, isNull);
    });

    test('an own key that does not work is no reason to stop', () async {
      own = ScriptedProvider(
          onCall: (call) => Future(() => call.fail(ErrorClass.auth)));
      provider =
          KeyFallbackProvider(primary: orvix, fallback: own, session: session);
      // The viewer's problem is Orvix Managed, which will be back.
      final first = await ask(failing(ErrorClass.rateLimited, retryAfter: 60));
      expect((first.single as BatchFailed).error.errorClass,
          ErrorClass.rateLimited);
      expect(own.calls, hasLength(1));
      expect(lines(await ask((call) => call.replyAll())), ['1', '2']);
      expect(own.calls, hasLength(1), reason: 'not asked again');
    });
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
      )..attachClock(FakePlaybackClock(time: time, playing: true));

      await controller.startSession(mediaIdentity: 'tt1');
      await controller.setTranscript(SubtitleTimeline(dialogueCues(10)),
          source: _embedded);
      await pumpEventQueue();
      time.advance(const Duration(seconds: 1));
      await pumpEventQueue();
      expect(controller.snapshot.translatedCueCount, 10,
          reason: 'the viewer does not notice');

      // An embedded track that is still being read: a longer transcript
      // every few seconds, for ten minutes.
      for (var seconds = 9; seconds < 600; seconds += 9) {
        await controller.setTranscript(
            SubtitleTimeline(dialogueCues(10 + seconds)),
            source: _embedded);
        for (var i = 0; i < 9; i++) {
          time.advance(const Duration(seconds: 1));
          await pumpEventQueue();
        }
      }
      expect(controller.snapshot.translatedCueCount, greaterThan(300));
      // The key goes to Google only.
      final orvix = asked.where((host) => host == 'orvix.example').length;
      expect(orvix, inInclusiveRange(2, 6), reason: 'asked now and then');
      expect(controller.notice, isNull, reason: 'nothing to tell');
      controller.dispose();
    });
  }
}
