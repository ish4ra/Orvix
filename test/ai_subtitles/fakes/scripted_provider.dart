// A test-controlled SubtitleTranslationProvider for the AI Sinhala V2
// scheduler and controller tests. Every translate() call is recorded and
// stays open until the test replies, fails or closes it, so tests decide
// exactly when and in which order items arrive.
import 'dart:async';

import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/schedule/translation_scheduler.dart';
import 'package:orvix/ai_subtitles/translate/contract/prompt_builder.dart';
import 'package:orvix/ai_subtitles/translate/provider.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';

import 'manual_time_source.dart';

/// Sinhala that passes CueValidator for any English item: unique per id,
/// so no two items look like an alignment slip.
String fakeSinhalaFor(String id) => 'ඔබට මේ වචන තේරෙනවද මිත්‍රයා අංක $id';

/// One recorded translate() call.
class ScriptedCall {
  ScriptedCall(this.request, {bool honorCancel = true})
      : _controller = StreamController<TranslatedItem>() {
    request.cancel.onCancel((_) {
      cancelled = true;
      if (honorCancel && !_controller.isClosed) {
        _controller.add(const BatchFailed(
          ClassifiedError(ErrorClass.cancelled),
        ));
        unawaited(_controller.close());
      }
    });
  }

  final TranslationRequest request;
  final StreamController<TranslatedItem> _controller;
  bool cancelled = false;

  Stream<TranslatedItem> get stream => _controller.stream;

  bool get isOpen => !_controller.isClosed;

  List<String> get ids =>
      request.items.map((item) => item.id).toList(growable: false);

  ResponseProtocol get protocol => request.protocol;

  /// The cue numbers (1-based) in this call.
  List<int> get cueNumbers => <int>{
        for (final id in ids) int.parse(id.replaceAll(RegExp('[a-z]'), '')),
      }.toList(growable: false);

  void item(String id, [String? text]) {
    if (_controller.isClosed) return;
    _controller.add(ItemOk(id, text ?? fakeSinhalaFor(id)));
  }

  /// Replies to every requested id except [skip], then closes.
  void replyAll({Set<String> skip = const <String>{}}) {
    for (final id in ids) {
      if (!skip.contains(id)) item(id);
    }
    close();
  }

  void fail(ErrorClass errorClass, {Duration? retryAfter}) {
    if (_controller.isClosed) return;
    _controller.add(BatchFailed(
      ClassifiedError(errorClass, retryAfter: retryAfter),
    ));
    close();
  }

  void close() {
    if (!_controller.isClosed) unawaited(_controller.close());
  }
}

class ScriptedProvider implements SubtitleTranslationProvider {
  ScriptedProvider({
    this.kind = ProviderKind.geminiDirect,
    this.onCall,
    this.honorCancel = true,
  });

  final ProviderKind kind;

  /// When false, a cancelled call keeps its stream open, like a provider
  /// that ignores cancellation; the scheduler must still drop its items.
  final bool honorCancel;

  /// Called synchronously for each new call, before it is returned.
  final void Function(ScriptedCall call)? onCall;

  final List<ScriptedCall> calls = <ScriptedCall>[];

  ScriptedCall get last => calls.last;

  List<ScriptedCall> get open =>
      calls.where((call) => call.isOpen).toList(growable: false);

  @override
  ProviderDescriptor get descriptor => ProviderDescriptor(
        kind: kind,
        id: 'scripted',
        displayName: 'Scripted',
      );

  @override
  Stream<TranslatedItem> translate(TranslationRequest request) {
    final call = ScriptedCall(request, honorCancel: honorCancel);
    calls.add(call);
    onCall?.call(call);
    return call.stream;
  }

  @override
  Future<ProbeResult> probe({CancelToken? cancel}) async =>
      const ProbeResult(ok: true);
}

/// Adapts a ManualTimeSource to the scheduler's timer factory.
class ManualSchedulerTimer implements SchedulerTimer {
  ManualSchedulerTimer(this._timer);

  final ManualTimer _timer;

  @override
  void cancel() => _timer.cancel();
}

/// A [SchedulerTimerFactory] driven by [time].
SchedulerTimerFactory manualTimers(ManualTimeSource time) =>
    (delay, callback) => ManualSchedulerTimer(time.schedule(delay, callback));

/// `count` dialogue cues, one every [spacing], each [length] long, with
/// three or more English words so the Sinhala-share check applies.
List<NormalizedCue> dialogueCues(
  int count, {
  Duration spacing = const Duration(seconds: 3),
  Duration length = const Duration(seconds: 2),
  Duration start = Duration.zero,
}) =>
    <NormalizedCue>[
      for (var i = 0; i < count; i++)
        NormalizedCue(
          start: start + spacing * i,
          end: start + spacing * i + length,
          lines: <CueLine>[CueLine('This is spoken line number ${i + 1} here')],
        ),
    ];
