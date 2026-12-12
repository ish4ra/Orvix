// A scripted TranscriptSource for the AI Sinhala V2 acquisition tests: the
// test decides what it reports and when, and can see whether the resolver
// cancelled it.
import 'dart:async';

import 'package:orvix/ai_subtitles/acquire/media_context.dart';
import 'package:orvix/ai_subtitles/acquire/sources/transcript_source.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';

class FakeTranscriptSource implements TranscriptSource {
  FakeTranscriptSource(
    this.id, {
    required this.tier,
    this.trust = TimingTrust.exact,
    this.applies = true,
    this.onOpen,
  });

  @override
  final String id;

  @override
  final SourceTier tier;

  @override
  final TimingTrust trust;

  final bool applies;

  /// Called when the resolver opens the source.
  final void Function(FakeTranscriptSource source)? onOpen;

  StreamController<TranscriptUpdate>? _controller;
  CancelToken? token;
  int opens = 0;

  bool get opened => opens > 0;
  bool get cancelled => token?.isCancelled ?? false;
  bool get closed => _controller?.isClosed ?? false;

  @override
  bool appliesTo(MediaContext context) => applies;

  @override
  Stream<TranscriptUpdate> open(MediaContext context, CancelToken cancel) {
    opens++;
    token = cancel;
    final controller = StreamController<TranscriptUpdate>();
    _controller = controller;
    cancel.onCancel((_) {
      if (!controller.isClosed) unawaited(controller.close());
    });
    onOpen?.call(this);
    return controller.stream;
  }

  void emit(TranscriptUpdate update) {
    final controller = _controller;
    if (controller == null || controller.isClosed) return;
    controller.add(update);
  }

  Future<void> finish() async {
    final controller = _controller;
    if (controller == null || controller.isClosed) return;
    await controller.close();
  }
}
