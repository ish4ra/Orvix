// AI Sinhala V2 and the legacy engine never run together, V2 can use the
// user's saved Gemini key when Orvix Managed is out of reach, and the
// player's own subtitles stay until V2 really draws some.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orvix/ai_subtitles/acquire/extraction/extraction_backend.dart';
import 'package:orvix/ai_subtitles/acquire/extraction/ffmpegkit_tail_backend.dart';
import 'package:orvix/ai_subtitles/acquire/media_context.dart';
import 'package:orvix/ai_subtitles/acquire/sources/embedded_progressive_source.dart';
import 'package:orvix/ai_subtitles/acquire/sources/transcript_source.dart';
import 'package:orvix/ai_subtitles/ai_subtitle_controller.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/core/coverage_set.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/core/subtitle_timeline.dart';
import 'package:orvix/ai_subtitles/render/sinhala_subtitle_layer.dart';
import 'package:orvix/ai_subtitles/schedule/session_state.dart';
import 'package:orvix/ai_subtitles/secrets/key_vault.dart';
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

const _geminiKey = 'AIzaSyFAKE-orvix-test-key-000000000000000';
const _embedded = SourceIdentity(kind: 'embedded', locator: '2');

/// FFprobe on a slow server; it cannot be interrupted.
class _SlowFfprobe implements FfmpegRunner {
  final Completer<void> started = Completer<void>();
  final Completer<String?> answer = Completer<String?>();

  @override
  Future<String?> probe(List<String> arguments) {
    started.complete();
    return answer.future;
  }

  @override
  Future<bool> run(List<String> arguments, CancelToken cancel) async => false;
}

class _EmptyVault implements SecureStoreAdapter {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

TranslationRequest _request() => TranslationRequest(
      prompt: const PromptBuilder().build(items: const <PromptItem>[
        PromptItem('1', 'Say my name.'),
        PromptItem('2', 'You are right.'),
      ]),
    );

/// A provider that answers each call at once.
ScriptedProvider _answers(
  void Function(ScriptedCall call) reply, {
  ProviderKind kind = ProviderKind.geminiDirect,
}) =>
    ScriptedProvider(
      kind: kind,
      onCall: (call) => scheduleMicrotask(() => reply(call)),
    );

void main() {
  group('KeyFallbackProvider', () {
    for (final errorClass in <ErrorClass>[
      ErrorClass.auth,
      ErrorClass.config,
      ErrorClass.dailyQuota,
    ]) {
      test('$errorClass moves the session to the own key, for good', () async {
        final orvix = _answers((call) => call.fail(errorClass),
            kind: ProviderKind.orvixManaged);
        final own = _answers((call) => call.replyAll());
        final provider = KeyFallbackProvider(primary: orvix, fallback: own);
        expect(provider.descriptor.kind, ProviderKind.orvixManaged);

        final first = await provider.translate(_request()).toList();
        expect(first.whereType<ItemOk>().map((e) => e.id), <String>['1', '2']);
        expect(first.whereType<BatchFailed>(), isEmpty);
        expect(provider.usingFallback, isTrue);
        expect(provider.descriptor.kind, ProviderKind.geminiDirect);

        await provider.translate(_request()).toList();
        expect(orvix.calls, hasLength(1), reason: 'not asked again');
        expect(own.calls, hasLength(2));
      });
    }

    // For what may pass see managed_keeps_failing_test.dart.
    for (final errorClass in <ErrorClass>[
      ErrorClass.refusal,
      ErrorClass.cancelled,
    ]) {
      test('$errorClass stays with Orvix Managed', () async {
        final orvix = _answers((call) => call.fail(errorClass),
            kind: ProviderKind.orvixManaged);
        final own = _answers((call) => call.replyAll());
        final provider = KeyFallbackProvider(primary: orvix, fallback: own);
        final events = await provider.translate(_request()).toList();
        expect((events.single as BatchFailed).error.errorClass, errorClass);
        expect(own.calls, isEmpty, reason: 'one provider per line');
      });
    }

    test('a call that Orvix answered is not translated a second time',
        () async {
      final orvix = ScriptedProvider(kind: ProviderKind.orvixManaged);
      final own = _answers((call) => call.replyAll());
      final session = ManagedSession();
      final provider = KeyFallbackProvider(
          primary: orvix, fallback: own, session: session);
      final a = provider.translate(_request()).toList();
      final b = provider.translate(_request()).toList();
      await Future<void>.delayed(Duration.zero);
      expect(orvix.calls, hasLength(2));
      orvix.calls[0].fail(ErrorClass.dailyQuota);
      await a;
      orvix.calls[1].replyAll();
      expect((await b).whereType<ItemOk>(), hasLength(2));
      expect(own.calls, hasLength(1), reason: 'only the call that failed');
      expect(session.leftFor?.errorClass, ErrorClass.dailyQuota);
    });

    test('both providers share one time limit', () async {
      final orvix = ScriptedProvider(kind: ProviderKind.orvixManaged);
      final own = _answers((call) => call.replyAll());
      final provider = KeyFallbackProvider(primary: orvix, fallback: own);
      final request = TranslationRequest(
        prompt: _request().prompt,
        timeout: const Duration(seconds: 30),
      );
      final done = provider.translate(request).toList();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      orvix.calls.single.fail(ErrorClass.dailyQuota);
      await done;
      expect(own.calls.single.request.timeout,
          lessThanOrEqualTo(const Duration(milliseconds: 29950)));

      final late = KeyFallbackProvider(primary: orvix, fallback: own);
      final expired = late
          .translate(TranslationRequest(
            prompt: _request().prompt,
            timeout: const Duration(milliseconds: 20),
          ))
          .toList();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      orvix.calls.last.fail(ErrorClass.dailyQuota);
      expect(((await expired).single as BatchFailed).error.message, 'timeout');
      expect(own.calls, hasLength(1));
    });

    test('a server without the V2 path counts as out of reach', () {
      for (final code in <String>['quota_unavailable', 'ai_not_configured']) {
        expect(
          KeyFallbackProvider.isUnavailable(ErrorClassifier.fromHttp(
            status: 503,
            body: jsonEncode(<String, String>{'error': code}),
          )),
          isTrue,
        );
      }
      expect(
        KeyFallbackProvider.isUnavailable(
            ErrorClassifier.fromHttp(status: 503, body: 'busy')),
        isFalse,
      );
    });
  });

  group('AiSubtitleController with the default provider', () {
    late Directory support;
    late List<http.Request> requests;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      support = await Directory.systemTemp.createTemp('orvix_v2_single');
      requests = <http.Request>[];
    });
    tearDown(() => support.delete(recursive: true));

    String sse(String text) => 'data: ${jsonEncode(<String, Object>{
          'candidates': <Object>[
            <String, Object>{
              'content': <String, Object>{
                'parts': <Object>[
                  <String, Object>{'text': text},
                ],
              },
              'finishReason': 'STOP',
            },
          ],
        })}\r\n\r\n';

    AiSubtitleController controller({
      required String? legacyKey,
      required String? session,
      bool managed = true,
      int orvixStatus = 503,
      String orvixBody = '{"error":"quota_unavailable"}',
    }) {
      final time = ManualTimeSource();
      return AiSubtitleController(
        preferences: V2EnginePreferences(),
        keyVault: () => KeyVault(
          secure: _EmptyVault(),
          appSupportDirectory: () async => support,
          posix: true,
        ),
        registry: ProviderRegistry(
          clientFactory: () => MockClient((request) async {
            requests.add(request);
            if (request.url.host == 'orvix.example') {
              return http.Response(orvixBody, orvixStatus,
                  headers: const {'content-type': 'application/json'});
            }
            return http.Response.bytes(
              utf8.encode(sse('1|${fakeSinhalaFor('1')}\n')),
              200,
              headers: const {'content-type': 'text/event-stream'},
            );
          }),
        ),
        managedAuth: managed
            ? ManagedAuth(
                endpoint:
                    'https://orvix.example/functions/v1/translate-subtitle-si',
                publicApiKey: 'anon',
                accessToken: () async => session,
              )
            : null,
        savedGeminiKey: () async => legacyKey,
        storeRoot: () async => null,
        timerFactory: manualTimers(time),
        monotonicNow: () => time.now,
      )..attachClock(FakePlaybackClock(time: time));
    }

    Future<void> run(AiSubtitleController c) async {
      await c.startSession(mediaIdentity: 'tt1');
      await c.setTranscript(SubtitleTimeline(dialogueCues(1)),
          source: _embedded);
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    test('signed out: the saved key translates without asking Orvix',
        () async {
      final c = controller(legacyKey: _geminiKey, session: null);
      await run(c);
      expect(c.snapshot.translatedCueCount, 1);
      expect(requests.map((r) => r.url.host).toSet(),
          <String>{'generativelanguage.googleapis.com'});
      c.dispose();
    });

    test('server not ready: Orvix once, then the saved key', () async {
      final c = controller(legacyKey: _geminiKey, session: 'user-session');
      await run(c);
      expect(c.snapshot.translatedCueCount, 1);
      final orvix = requests.where((r) => r.url.host == 'orvix.example');
      expect(orvix, hasLength(1));
      for (final request in orvix) {
        expect('${request.headers}${request.body}${request.url}',
            isNot(contains(_geminiKey)),
            reason: 'the user key is never sent to Orvix');
      }
      c.dispose();
    });

    test('a longer transcript does not ask Orvix again', () async {
      final c = controller(legacyKey: _geminiKey, session: 'user-session');
      await run(c);
      await c.setTranscript(SubtitleTimeline(dialogueCues(2)),
          source: _embedded);
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(requests.where((r) => r.url.host == 'orvix.example'),
          hasLength(1));
      c.dispose();
    });

    test('daily limit without a key: the chip points to an own key', () async {
      final c = controller(
        legacyKey: null,
        session: 'user-session',
        orvixStatus: 429,
        orvixBody: '{"error":"daily_quota_exceeded"}',
      );
      await run(c);
      expect(c.snapshot.degradedReason, ErrorClass.dailyQuota);
      expect(aiSubtitleHudText(c.snapshot), contains('add your own AI key'));
      c.dispose();
    });

    test('no session and no key: English stays and the chip says what to do',
        () async {
      final c = controller(legacyKey: null, session: null);
      await run(c);
      expect(requests, isEmpty);
      expect(c.snapshot.phase, AiSubtitleSessionPhase.degraded);
      expect(aiSubtitleHudText(c.snapshot),
          'සිංහල paused • sign in to Orvix or add an AI key');
      expect(c.displayAt(const Duration(seconds: 1)).single.source.text,
          contains('spoken line number 1'));
      c.dispose();
    });

    test('no backend at all: the saved key is used directly', () async {
      final c =
          controller(legacyKey: _geminiKey, session: null, managed: false);
      await run(c);
      expect(c.snapshot.translatedCueCount, 1);
      c.dispose();
    });
  });

  group('who draws the subtitles', () {
    late ManualTimeSource time;
    late ScriptedProvider provider;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      time = ManualTimeSource();
      provider = ScriptedProvider();
    });

    AiSubtitleController controller({
      bool broken = false,
      Future<void>? Function()? setup,
      Future<Directory?> Function()? storeRoot,
      TranscriptSourcesFactory? sources,
    }) =>
        AiSubtitleController(
          preferences: V2EnginePreferences(),
          transcriptSources: sources,
          providerResolver: (_) async {
            await setup?.call();
            return broken
              ? throw const TranslationFailure(ClassifiedError(ErrorClass.auth))
              : ResolvedProvider(
                  provider: provider,
                  config: ProviderRegistry.gemini,
                );
          },
          storeRoot: storeRoot ?? () async => null,
          timerFactory: manualTimers(time),
          monotonicNow: () => time.now,
        )..attachClock(FakePlaybackClock(time: time));

    test('V2 only once it has a transcript, and never after it ended',
        () async {
      final c = controller();
      expect(c.ownsSubtitles, isFalse);
      await c.startSession(mediaIdentity: 'tt1');
      expect(c.ownsSubtitles, isFalse, reason: 'still looking');
      await c.setTranscript(SubtitleTimeline(dialogueCues(3)),
          source: _embedded);
      expect(c.ownsSubtitles, isTrue);
      await c.startSession(mediaIdentity: 'tt2');
      expect(c.ownsSubtitles, isFalse, reason: 'a new episode starts over');
      c.dispose();
      expect(c.ownsSubtitles, isFalse);
    });

    test('the player draws what has not been read from the video yet',
        () async {
      final c = controller();
      await c.startSession(mediaIdentity: 'tt1');
      final clock = c.clock! as FakePlaybackClock;
      clock.play();
      Future<void> readTo(int second) {
        final read = CoverageSet()
          ..add(Duration.zero, Duration(seconds: second));
        return c.setTranscript(
          SubtitleTimeline(
            dialogueCues(400).where((cue) => cue.start.inSeconds < second),
            read: read,
          ),
          source: _embedded,
        );
      }

      Future<void> playTo(int second) async {
        while (clock.position < Duration(seconds: second)) {
          time.advance(const Duration(milliseconds: 500));
          await pumpEventQueue();
        }
      }

      await readTo(9);
      expect(c.ownsSubtitles, isFalse, reason: 'it would soon run out');
      await readTo(60);
      expect(c.ownsSubtitles, isTrue);
      await playTo(58);
      expect(c.ownsSubtitles, isTrue);
      expect(c.displayAt(const Duration(seconds: 58)), hasLength(1));
      // The video cannot be read as fast as it plays.
      await playTo(59);
      expect(c.ownsSubtitles, isFalse);
      expect(c.displayAt(const Duration(seconds: 58)), isEmpty,
          reason: 'never two subtitles at once');
      await readTo(65);
      await pumpEventQueue();
      expect(c.ownsSubtitles, isFalse, reason: 'no back and forth');
      await readTo(70);
      await pumpEventQueue();
      expect(c.ownsSubtitles, isTrue);
      // A jump to a part that was not read.
      clock.seek(const Duration(minutes: 5));
      await playTo(301);
      expect(c.ownsSubtitles, isFalse);
      c.dispose();
    });

    test('Sinhala that is ready does not wait for more lines', () async {
      final c = controller();
      await c.startSession(mediaIdentity: 'tt1');
      await c.setTranscript(
        SubtitleTimeline(
          dialogueCues(2),
          read: CoverageSet()..add(Duration.zero, const Duration(seconds: 6)),
        ),
        source: _embedded,
      );
      expect(c.ownsSubtitles, isFalse);
      provider.calls.single.item('1');
      await pumpEventQueue();
      expect(c.ownsSubtitles, isTrue);
      expect(c.displayAt(const Duration(seconds: 1)).single.isTranslated,
          isTrue);
      c.dispose();
    });

    test('a provider that cannot start leaves the player subtitles', () async {
      final c = controller(broken: true);
      await c.startSession(mediaIdentity: 'tt1');
      await c.setTranscript(SubtitleTimeline(dialogueCues(3)),
          source: _embedded);
      expect(c.ownsSubtitles, isFalse);
      c.dispose();
    });

    test('a chosen subtitle file is used even right after the start', () async {
      final c = controller();
      unawaited(c.startSession(mediaIdentity: 'tt1'));
      final started = await c.useChosenTranscript(
        utf8.encode('1\n00:00:01,000 --> 00:00:03,000\nSay my name out loud.\n'),
        locator: 'os-1',
        label: 'Release A',
      );
      expect(started, isTrue);
      expect(c.ownsSubtitles, isTrue);
      expect(c.displayAt(const Duration(seconds: 2)).single.source.text,
          'Say my name out loud.');
      c.dispose();
    });

    test('an updated transcript never blanks the subtitles', () async {
      Completer<void>? hold;
      final c = controller(setup: () => hold?.future);
      await c.startSession(mediaIdentity: 'tt1');
      hold = Completer<void>();
      final first = c.setTranscript(SubtitleTimeline(dialogueCues(3)),
          source: _embedded);
      await Future<void>.delayed(Duration.zero);
      expect(c.ownsSubtitles, isFalse, reason: 'nothing to draw yet');
      hold.complete();
      await first;
      expect(c.ownsSubtitles, isTrue);

      hold = Completer<void>();
      final second = c.setTranscript(SubtitleTimeline(dialogueCues(6)),
          source: _embedded);
      await Future<void>.delayed(Duration.zero);
      expect(c.ownsSubtitles, isTrue);
      expect(c.displayAt(const Duration(seconds: 1)), isNotEmpty,
          reason: 'the previous lines stay until the new ones are ready');
      hold.complete();
      await second;
      expect(c.ownsSubtitles, isTrue);
      await c.stop();
      expect(c.ownsSubtitles, isFalse);
      c.dispose();
    });

    test('a chosen file stops a search that was only just starting', () async {
      final root = Completer<Directory?>();
      var searches = 0;
      final c = controller(
        storeRoot: () => root.isCompleted ? Future.value() : root.future,
        sources: (_) {
          searches++;
          return const <TranscriptSource>[];
        },
      );
      await c.startSession(
        mediaIdentity: 'tt1',
        media: MediaContext(mediaUrl: 'https://cdn.example.org/a.mkv'),
      );
      final chosen = c.useChosenTranscript(
        utf8.encode('1\n00:00:01,000 --> 00:00:03,000\nSay my name now.\n'),
        locator: 'os-1',
      );
      await Future<void>.delayed(Duration.zero);
      root.complete(null);
      expect(await chosen, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(searches, 0);
      expect(c.sourceResolver, isNull);
      c.dispose();
    });

    test('a chosen file does not wait for FFprobe', () async {
      final ffprobe = _SlowFfprobe();
      final c = controller(
        sources: (request) => <TranscriptSource>[
          EmbeddedProgressiveSource(
            backends: <ProgressiveExtractionBackend>[
              FfmpegKitTailBackend(
                  runner: ffprobe, platformSupported: () => true),
            ],
            playhead: request.playhead,
            isIos: () => false,
          ),
        ],
      );
      await c.startSession(
        mediaIdentity: 'tt1',
        media: MediaContext(mediaUrl: 'https://cdn.example.org/a.mkv'),
      );
      await ffprobe.started.future;
      final started = await c
          .useChosenTranscript(
            utf8.encode('1\n00:00:01,000 --> 00:00:03,000\nSay my name now.\n'),
            locator: 'os-1',
          )
          .timeout(const Duration(seconds: 2));
      expect(started, isTrue);
      expect(c.ownsSubtitles, isTrue);
      ffprobe.answer.complete(null);
      c.dispose();
    });

    test('a file without text is refused and nothing changes', () async {
      final c = controller();
      await c.startSession(mediaIdentity: 'tt1');
      expect(await c.useChosenTranscript(<int>[], locator: 'x'), isFalse);
      expect(c.ownsSubtitles, isFalse);
      c.dispose();
      expect(
        await c.useChosenTranscript(
          utf8.encode('1\n00:00:01,000 --> 00:00:03,000\nHello there.\n'),
          locator: 'x',
        ),
        isFalse,
      );
    });
  });

  group('MPV player: one engine at a time', () {
    final player = File('lib/screens/player_screen.dart').readAsStringSync();

    String method(String signature) {
      final start = player.indexOf(signature);
      expect(start, isNonNegative, reason: signature);
      final next = player.indexOf('\n  }\n', start);
      return player.substring(start, next);
    }

    test('opening with V2 keeps the legacy engine off', () {
      final open = method('Future<void> _open() async {');
      expect(open, contains('await V2EnginePreferences().isV2EngineEnabled()'));
      expect(open,
          contains('_aiPreferenceEnabled = aiSettingEnabled && !aiV2Selected'));
      expect(
        open,
        contains('final aiPreferred =\n          widget.allowAiSinhala && '
            'aiSettingEnabled && !aiV2Selected;'),
      );
      expect(open, isNot(contains('_aiPreferenceEnabled = aiSettingEnabled)')));
    });

    test('the AI Sinhala switch starts V2 or the legacy engine, not both', () {
      final toggle =
          method('Future<void> _setAiSinhalaEnabledFromPlayer(bool enabled)');
      final v2 = toggle.indexOf('if (v2) {');
      final stop = toggle.indexOf('return;', toggle.indexOf('_ensureNormal'));
      final legacy = toggle.indexOf('_activateProgressiveNativeCueAi(');
      expect(v2, isNonNegative);
      expect(v2 < stop && stop < legacy, isTrue);
      expect(toggle, contains('_aiPreferenceEnabled = enabled && !v2;'));
    });

    test('a chosen online subtitle goes to one engine', () {
      final chosen = method('Future<void> _activateAiSinhalaFromOnlineSubtitle(');
      final v2Call = chosen.indexOf(
          '_translateOnlineSubtitleWithAiV2(subtitle);\n      return;');
      final legacyCall =
          chosen.indexOf('prepareGeneratedSinhalaFromOnlineSubtitle');
      expect(v2Call, isNonNegative);
      expect(legacyCall, isNonNegative);
      expect(v2Call, lessThan(legacyCall));
      final v2 = method('Future<void> _translateOnlineSubtitleWithAiV2(');
      expect(v2, isNot(contains('AiSinhalaSubtitleService')));
      expect(v2, isNot(contains('.pause()')));
    });

    test('a slow subtitle download never undoes a later choice', () {
      final v2 = method('Future<void> _translateOnlineSubtitleWithAiV2(');
      expect(v2.indexOf('final action = _subtitleAction;'),
          inInclusiveRange(0, v2.indexOf('.materialize(')));
      expect(v2, contains('action != _subtitleAction) return;'));
      expect(method('void _detachAiV2()'), contains('_subtitleAction++;'));
      expect(method('Future<void> _attachAiV2IfEnabled('),
          contains('v2.setOffset(_subtitleDelay);'));
    });

    test('player subtitles hide only while V2 draws', () {
      expect(player, contains('visible: !_aiV2OwnsSubtitles &&'));
      expect(method('Future<void> _setNativeSubtitleVisibility('),
          contains('!_aiV2OwnsSubtitles &&'));
      expect(method('bool get _androidMobileFlutterTextSubtitleVisible {'),
          contains('_aiV2OwnsSubtitles'));
      expect(method('void _detachAiV2() {'),
          contains('_aiV2OwnsSubtitles = false;'));
    });

    test('English stands in while V2 has nothing to draw', () {
      final select = method('Future<void> _ensureNormalSubtitleSelection() ');
      final preferred = select.indexOf('chosen = preferredTracks.first;');
      final standIn =
          select.indexOf('chosen = MpvAiSubtitleV2.standInFrom(tracks);');
      expect(preferred, isNonNegative);
      expect(standIn, greaterThan(preferred),
          reason: 'the language the user prefers comes first');
      // Android phones hide tracks in a language that was not asked for.
      expect(method('Future<void> _setNativeSubtitleVisibility('),
          contains('_mayShowUnasked(selected)'));
      expect(method('bool get _androidMobileFlutterTextSubtitleVisible {'),
          contains('!_mayShowUnasked(track)'));
    });

    test('V2 knows where a resumed film goes on', () {
      expect(method('Future<void> _attachAiV2IfEnabled('),
          contains('_playbackStarted ? Duration.zero : await _resumePosition()'));
      expect(method('Future<void> _open() async {'),
          contains('final resume = await _resumePosition();'));
    });

    test('the subtitle delay reaches V2', () {
      expect(method('Future<void> _setSubtitleDelay(double seconds)'),
          contains('_aiV2?.setOffset(_subtitleDelay);'));
      expect(player, contains('userOffset: _subtitleDelay,'));
    });

    test('both players pass the Orvix sign-in to V2', () {
      for (final file in <String>[
        'lib/ai_subtitles/render/mpv_ai_subtitle_v2.dart',
        'lib/ai_subtitles/render/exo_ai_subtitle_v2.dart',
      ]) {
        expect(File(file).readAsStringSync(),
            contains('managedAuth: AppManagedAuth.current(),'),
            reason: file);
      }
    });
  });
}
