import 'dart:async';

import 'package:flutter/widgets.dart';

import '../ai_subtitle_controller.dart';
import '../schedule/full_translation.dart';

/// How the wait for a full translation ended.
enum FullTranslationRelease {
  /// Every line is translated and saved.
  ready,

  /// The viewer starts with what is there; the rest follows in the
  /// background.
  early,

  /// The viewer left.
  cancelled,
}

/// Keeps a player from opening its video until the whole subtitle is
/// translated, or the viewer decides otherwise ("Translate full subtitle
/// before playing").
///
/// The player shows a [FullTranslationScreen] while [isVisible] and goes on
/// once [released] completes, which it does exactly once.
class FullTranslationHold extends ChangeNotifier with WidgetsBindingObserver {
  FullTranslationHold(
    this.controller, {
    Duration showAfter = const Duration(milliseconds: 600),
    this.slowAfter = const Duration(seconds: 45),
  }) {
    _progress = controller.fullTranslation;
    controller.addListener(_look);
    WidgetsBinding.instance.addObserver(this);
    _showTimer = Timer(showAfter, () {
      if (_isOver || _isSaving) return;
      _isVisible = true;
      notifyListeners();
    });
    _watchForStall();
    _look();
  }

  final AiSubtitleController controller;

  /// Without any progress for this long the screen says that it takes longer
  /// than usual.
  final Duration slowAfter;

  final Completer<FullTranslationRelease> _released =
      Completer<FullTranslationRelease>();
  late FullTranslationProgress _progress;
  Timer? _showTimer;
  Timer? _stallTimer;
  bool _isVisible = false;
  bool _isSaving = false;
  bool _isSaved = false;
  bool _isSlow = false;
  bool _isDisposed = false;

  Future<FullTranslationRelease> get released => _released.future;

  bool get _isOver => _released.isCompleted;

  /// False for the first moment, so that a title translated earlier starts
  /// without a flash of this screen.
  bool get isVisible => _isVisible && !_isOver;

  FullTranslationProgress get progress => _progress;

  /// Nothing has moved for a while.
  bool get isSlow => _isSlow;

  /// Starts the video with what is ready.
  void playNow() => _release(FullTranslationRelease.early);

  /// Leaves the player.
  void cancel() => _release(FullTranslationRelease.cancelled);

  void _look() {
    if (_isOver) return;
    final now = controller.fullTranslation;
    if (now != _progress) {
      if (now.translated != _progress.translated ||
          now.total != _progress.total ||
          now.readShare != _progress.readShare) {
        _isSlow = false;
        _watchForStall();
      }
      _progress = now;
      notifyListeners();
    }
    if (now.isDone) unawaited(_finish());
  }

  Future<void> _finish() async {
    if (_isSaving) return;
    _isSaving = true;
    await controller.flushTranslations();
    _isSaved = true;
    _startWhenSeen();
  }

  /// A film must not start by itself behind another app or a locked screen.
  void _startWhenSeen() {
    final state = WidgetsBinding.instance.lifecycleState;
    final isAway = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (!isAway) _release(FullTranslationRelease.ready);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isSaved) _startWhenSeen();
  }

  void _watchForStall() {
    _stallTimer?.cancel();
    _stallTimer = Timer(slowAfter, () {
      if (_isOver) return;
      _isSlow = true;
      notifyListeners();
    });
  }

  void _release(FullTranslationRelease how) {
    if (_isOver) return;
    _stop();
    if (how != FullTranslationRelease.cancelled) controller.endPreparation();
    _released.complete(how);
    if (!_isDisposed) notifyListeners();
  }

  void _stop() {
    _showTimer?.cancel();
    _stallTimer?.cancel();
    controller.removeListener(_look);
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void dispose() {
    _isDisposed = true;
    cancel();
    super.dispose();
  }
}
