// A reply that stops coming. On a television that loses its Wi-Fi for a
// moment the connection dies without a word: nothing fails, nothing ends.
// Up to 40 lines then waited for the 90 second limit of the request, and
// none of them was on screen in time.
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/translate/contract/prompt_builder.dart';
import 'package:orvix/ai_subtitles/translate/provider.dart';
import 'package:orvix/ai_subtitles/translate/providers/stall_guard.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';

import 'fakes/manual_time_source.dart';
import 'fakes/scripted_provider.dart';

/// A model on the user's own computer.
class _LocalProvider extends ScriptedProvider {
  @override
  ProviderDescriptor get descriptor => const ProviderDescriptor(
        kind: ProviderKind.openAiCompatible,
        id: 'local',
        displayName: 'Local',
        isLocalExperimental: true,
      );
}

void main() {
  late ManualTimeSource time;

  setUp(() => time = ManualTimeSource());

  StallGuard guard(ScriptedProvider inner) => StallGuard(
        inner,
        startTimer: (delay, callback) => time.schedule(delay, callback).cancel,
        monotonicNow: () => time.now,
      );

  TranslationRequest request({
    ResponseProtocol protocol = ResponseProtocol.lines,
    CancelToken? cancel,
  }) =>
      TranslationRequest(
        prompt: const PromptBuilder().build(items: const <PromptItem>[
          PromptItem('1', 'Say my name.'),
          PromptItem('2', 'You are right.'),
          PromptItem('3', 'I am the one who knocks.'),
        ], protocol: protocol),
        cancel: cancel ?? CancelToken.none,
      );

  Future<void> pass(int seconds) async {
    await pumpEventQueue();
    time.advance(Duration(seconds: seconds));
    await pumpEventQueue();
  }

  /// Sends a request; the list fills with what comes back.
  List<TranslatedItem> send(StallGuard provider, TranslationRequest request) {
    final events = <TranslatedItem>[];
    provider.translate(request).listen(events.add);
    return events;
  }

  Matcher stalled = isA<BatchFailed>()
      .having((e) => e.error.errorClass, 'class', ErrorClass.transient)
      .having((e) => e.error.message, 'message', 'stalled');

  test('no first line after 15 seconds: given up', () async {
    final service = ScriptedProvider();
    final events = send(guard(service), request());
    await pass(14);
    expect(events, isEmpty);
    await pass(1);
    expect(events.single, stalled);
    expect(service.calls.single.cancelled, isTrue);
    expect(time.pendingTimers, 0);
  });

  test('silence after a few lines: given up, and the lines stay', () async {
    final service = ScriptedProvider();
    final events = send(guard(service), request());
    await pass(5);
    service.calls.single.item('1');
    await pass(11);
    service.calls.single.item('2');
    await pass(11);
    expect(events, hasLength(2), reason: 'every line starts it over');
    await pass(1);
    expect(events, hasLength(3));
    expect(events.last, stalled);
  });

  test('a reply that ends is left alone', () async {
    final service = ScriptedProvider();
    final events = send(guard(service), request());
    await pass(5);
    service.calls.single.replyAll();
    await pass(100);
    expect(events, hasLength(3));
    expect(events, everyElement(isA<ItemOk>()));
    expect(service.calls.single.cancelled, isFalse);
    expect(time.pendingTimers, 0);
  });

  test('a service that is simply slow gets the time it needs', () async {
    final service = ScriptedProvider();
    final provider = guard(service);
    send(provider, request());
    await pass(14);
    service.last.replyAll();
    await pass(0);
    // Twice as long as what turned out well.
    final events = send(provider, request());
    await pass(27);
    expect(events, isEmpty);
    await pass(1);
    expect(events.single, stalled);
    // And twice as long again after every one that was given up.
    final next = send(provider, request());
    await pass(55);
    expect(next, isEmpty);
    service.last.replyAll();
    await pass(0);
    expect(next, hasLength(3));
  });

  test('a reply in one piece may take 45 seconds', () async {
    final service = ScriptedProvider();
    final events =
        send(guard(service), request(protocol: ResponseProtocol.json));
    await pass(44);
    expect(events, isEmpty);
    await pass(1);
    expect(events.single, stalled);
  });

  test('a model on the own computer is never hurried', () async {
    final service = _LocalProvider();
    final events = send(guard(service), request());
    await pass(80);
    expect(events, isEmpty);
    service.last.replyAll();
    await pass(0);
    expect(events, hasLength(3));
  });

  test('a cancelled request leaves no timer behind', () async {
    final service = ScriptedProvider();
    final cancel = CancelTokenSource();
    final reply =
        guard(service).translate(request(cancel: cancel.token)).listen((_) {});
    await pass(3);
    await reply.cancel();
    expect(service.last.cancelled, isTrue);
    expect(time.pendingTimers, 0);
  });
}
