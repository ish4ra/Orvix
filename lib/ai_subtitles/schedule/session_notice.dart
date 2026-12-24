import '../translate/provider.dart';
import '../translate/validation/error_taxonomy.dart';
import 'session_state.dart';

/// What a session is doing in a few words, for the subtitle menu, or null
/// when there is none.
///
/// The copy is fixed text chosen from the phase and [ErrorClass] alone, so
/// it can never contain a key, a URL or provider output.
String? aiSubtitleHudText(AiSubtitleSessionSnapshot snapshot,
    {Duration target = const Duration(seconds: 30)}) {
  switch (snapshot.phase) {
    case AiSubtitleSessionPhase.idle:
    case AiSubtitleSessionPhase.stopped:
      return null;
    case AiSubtitleSessionPhase.acquiring:
      if (snapshot.acquisitionExhausted) {
        return 'සිංහල • no English subtitles found';
      }
      return 'සිංහල • preparing';
    case AiSubtitleSessionPhase.catchingUp:
      if (snapshot.translatedCueCount == 0) return 'සිංහල • preparing';
      final share = target <= Duration.zero
          ? 1.0
          : snapshot.readyAhead.inMilliseconds / target.inMilliseconds;
      final pct = (share.clamp(0.0, 1.0) * 10).floor() * 10;
      return 'සිංහල • $pct% ready ahead';
    case AiSubtitleSessionPhase.ready:
      return 'සිංහල • ready';
    case AiSubtitleSessionPhase.degraded:
      switch (snapshot.degradedReason) {
        case ErrorClass.auth:
          if (snapshot.activeProviderKind == ProviderKind.orvixManaged) {
            return 'සිංහල paused • sign in to Orvix or add an AI key';
          }
          return 'සිංහල paused • check your AI key in Settings';
        case ErrorClass.dailyQuota:
          if (snapshot.activeProviderKind == ProviderKind.orvixManaged) {
            return 'සිංහල paused • daily limit reached, add your own AI key';
          }
          return 'සිංහල paused • daily limit reached';
        case ErrorClass.config:
          if (snapshot.activeProviderKind == ProviderKind.orvixManaged) {
            return 'සිංහල paused • add your own AI key in Settings';
          }
          return 'සිංහල paused • check AI provider settings';
        case ErrorClass.offline:
          return 'සිංහල paused • offline, showing English';
        case ErrorClass.rateLimited:
          return 'සිංහල • slowing down for the provider';
        case ErrorClass.transient:
          return 'සිංහල • retrying';
        case ErrorClass.malformed:
        case ErrorClass.refusal:
          return 'සිංහල • some lines stay in English';
        case null:
          return 'සිංහල stopped • unexpected error, start it again';
        case ErrorClass.cancelled:
          return null;
      }
  }
}

/// Decides what is said about AI Sinhala over the picture, and when.
///
/// People are watching a film, so that is next to nothing: that Sinhala is
/// being prepared, for a few seconds at the start, and a reason why there is
/// none, once. Everything else, like how far ahead the translation is, only
/// stands in the subtitle menu.
class SessionNotice {
  /// How long the first notice of a session stays while nothing happens.
  static const Duration preparingFor = Duration(seconds: 8);

  /// How long a reason stays on screen.
  static const Duration reasonFor = Duration(seconds: 8);

  /// Trouble that may pass by itself is only worth a word once Sinhala has
  /// been missing for this long.
  static const Duration patience = Duration(seconds: 30);

  final Set<String> _said = <String>{};
  Duration _prepared = Duration.zero;
  Duration _missing = Duration.zero;
  String? _reason;
  Duration _reasonShown = Duration.zero;
  String? _text;

  /// The words to show, or null for none.
  String? get text => _text;

  /// Takes the session's state after [watched] more playing time. Only time
  /// that the film was playing counts: before that, a loading screen may
  /// cover the notice, and nobody would get to read it. Returns whether
  /// [text] changed.
  bool update(AiSubtitleSessionSnapshot snapshot, Duration watched) {
    _missing = snapshot.lacksSinhala ? _missing + watched : Duration.zero;
    final (reason, passing) = _reasonIn(snapshot);
    if (_reason != null) _reasonShown += watched;
    if (_reason != reason ||
        !snapshot.lacksSinhala ||
        _reasonShown >= reasonFor) {
      _reason = null;
    }
    if (reason != null &&
        snapshot.lacksSinhala &&
        (!passing || _missing >= patience) &&
        _said.add(reason)) {
      _reason = reason;
      _reasonShown = Duration.zero;
    }
    final preparing = reason == null &&
        _said.isEmpty &&
        snapshot.isActive &&
        snapshot.translatedCueCount == 0 &&
        _prepared < preparingFor;
    if (preparing) {
      _prepared += watched;
    } else if (snapshot.translatedCueCount > 0) {
      _prepared = preparingFor;
    }
    final before = _text;
    _text = _reason != null
        ? aiSubtitleHudText(snapshot)
        : preparing
            ? 'සිංහල • preparing'
            : null;
    return _text != before;
  }

  /// Why there is no Sinhala, as a word to tell reasons apart, and whether
  /// it may pass by itself.
  static (String?, bool) _reasonIn(AiSubtitleSessionSnapshot snapshot) {
    switch (snapshot.phase) {
      case AiSubtitleSessionPhase.idle:
      case AiSubtitleSessionPhase.stopped:
      case AiSubtitleSessionPhase.catchingUp:
      case AiSubtitleSessionPhase.ready:
        return (null, false);
      case AiSubtitleSessionPhase.acquiring:
        return (snapshot.acquisitionExhausted ? 'no subtitles' : null, false);
      case AiSubtitleSessionPhase.degraded:
        final reason = snapshot.degradedReason;
        switch (reason) {
          case ErrorClass.auth:
          case ErrorClass.dailyQuota:
          case ErrorClass.config:
          case null:
            return (reason?.name ?? 'unexpected', false);
          case ErrorClass.offline:
          case ErrorClass.rateLimited:
          case ErrorClass.transient:
          case ErrorClass.malformed:
          case ErrorClass.refusal:
            return (reason.name, true);
          case ErrorClass.cancelled:
            return (null, false);
        }
    }
  }
}
