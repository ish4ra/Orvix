import 'package:flutter/widgets.dart';
import 'package:flutter/scheduler.dart';

import '../ai_subtitle_controller.dart';
import '../core/normalized_cue.dart';
import '../schedule/session_state.dart';
import '../schedule/translation_scheduler.dart';
import '../translate/provider.dart';
import '../translate/validation/error_taxonomy.dart';

const Color _white = Color(0xFFFFFFFF);
const Color _black = Color(0xFF000000);

/// Look of the V2 Sinhala subtitles.
class SinhalaSubtitleStyle {
  const SinhalaSubtitleStyle({
    this.fontFamily = 'OrvixSubtitle',
    this.fontSize = 24,
    this.color = _white,
    this.fontWeight = FontWeight.w600,
    this.lineHeight = 1.35,
    this.background = false,
    this.backgroundOpacity = 0.55,
    this.bottomPadding = 48,
    this.topPadding = 32,
    this.horizontalPadding = 20,
    this.fallbackOpacity = 0.6,
    this.dualScale = 0.62,
    this.dualOpacity = 0.75,
  });

  /// The bundled Noto Sans Sinhala family.
  final String fontFamily;
  final double fontSize;
  final Color color;
  final FontWeight fontWeight;
  final double lineHeight;
  final bool background;
  final double backgroundOpacity;
  final double bottomPadding;
  final double topPadding;
  final double horizontalPadding;

  /// Opacity of English shown while Sinhala is catching up.
  final double fallbackOpacity;

  /// Size of the English line in dual subtitles, relative to [fontSize].
  final double dualScale;
  final double dualOpacity;

  SinhalaSubtitleStyle copyWith({
    double? fontSize,
    bool? background,
    double? backgroundOpacity,
    double? bottomPadding,
    double? topPadding,
    double? horizontalPadding,
  }) =>
      SinhalaSubtitleStyle(
        fontFamily: fontFamily,
        fontSize: fontSize ?? this.fontSize,
        color: color,
        fontWeight: fontWeight,
        lineHeight: lineHeight,
        background: background ?? this.background,
        backgroundOpacity: backgroundOpacity ?? this.backgroundOpacity,
        bottomPadding: bottomPadding ?? this.bottomPadding,
        topPadding: topPadding ?? this.topPadding,
        horizontalPadding: horizontalPadding ?? this.horizontalPadding,
        fallbackOpacity: fallbackOpacity,
        dualScale: dualScale,
        dualOpacity: dualOpacity,
      );
}

/// The status chip text for [snapshot], or null when no chip is shown.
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

/// Draws one subtitle line block in the player's own style. [scale] is 1 for
/// the main line and smaller for the English line of dual subtitles.
typedef SubtitleTextBuilder = Widget Function(
  BuildContext context,
  String text,
  double scale,
);

/// Engine-agnostic Sinhala subtitle overlay, driven by an
/// [AiSubtitleController] and its [PlaybackClock].
///
/// A vsync ticker reads the clock every frame but rebuilds only when the
/// cues on screen or the status chip change. The layer never takes focus or
/// pointer input, so it cannot steal a TV remote's DPAD focus or a tap from
/// the player controls.
class SinhalaSubtitleLayer extends StatefulWidget {
  const SinhalaSubtitleLayer({
    super.key,
    required this.controller,
    this.style = const SinhalaSubtitleStyle(),
    this.showHud = true,
    this.hudAutoHide = const Duration(seconds: 5),
    this.hudPadding = const EdgeInsets.only(top: 16, right: 16),
    this.hudFontSize = 12,
    this.textBuilder,
    this.alignment = Alignment.center,
  });

  final AiSubtitleController controller;
  final SinhalaSubtitleStyle style;
  final bool showHud;

  /// The chip hides after its text has not changed for this long, unless
  /// there is no Sinhala to show: then nothing else on screen says why.
  final Duration hudAutoHide;
  final EdgeInsets hudPadding;
  final double hudFontSize;

  /// Replaces the layer's own text look, so subtitles keep the style the
  /// user set in the player. Null uses [style].
  final SubtitleTextBuilder? textBuilder;

  /// Horizontal placement of the lines.
  final Alignment alignment;

  @override
  State<SinhalaSubtitleLayer> createState() => _SinhalaSubtitleLayerState();
}

class _Frame {
  const _Frame(this.cues, this.signature, this.hud, this.dimFallback,
      {this.hudStays = false});

  final List<AiDisplayCue> cues;
  final String signature;
  final String? hud;
  final bool hudStays;
  final bool dimFallback;
}

class _SinhalaSubtitleLayerState extends State<SinhalaSubtitleLayer>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  _Frame _frame = const _Frame(<AiDisplayCue>[], '', null, false);
  String? _hudShownText;
  Duration _hudSince = Duration.zero;
  Duration _elapsed = Duration.zero;
  bool _hudVisible = false;

  // The session snapshot walks the transcript, so it is not read every
  // frame: only when the controller changed, or twice a second for the
  // ready-ahead share.
  int _snapshotRevision = -1;
  Duration _snapshotAt = Duration.zero;
  AiSubtitleSessionSnapshot _snapshot = AiSubtitleSessionSnapshot.initial;
  static const Duration _snapshotInterval = Duration(milliseconds: 500);

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    widget.controller.addListener(_onControllerChanged);
    _frame = _compute();
    _syncHud(_frame);
    _ticker.start();
  }

  @override
  void didUpdateWidget(SinhalaSubtitleLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _refresh();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) _refresh();
  }

  void _onTick(Duration elapsed) {
    _elapsed = elapsed;
    _refresh();
  }

  void _syncHud(_Frame frame) {
    if (frame.hud != _hudShownText) {
      _hudShownText = frame.hud;
      _hudSince = _elapsed;
    }
    _hudVisible = frame.hud != null &&
        (frame.hudStays || _elapsed - _hudSince < widget.hudAutoHide);
  }

  void _refresh() {
    final next = _compute();
    final hudWasVisible = _hudVisible;
    final hudWas = _hudShownText;
    _syncHud(next);
    final hudChanged = hudWasVisible != _hudVisible || hudWas != _hudShownText;
    if (next.signature == _frame.signature && !hudChanged) return;
    setState(() => _frame = next);
  }

  _Frame _compute() {
    final controller = widget.controller;
    final clock = controller.clock;
    if (controller.revision != _snapshotRevision ||
        _elapsed - _snapshotAt >= _snapshotInterval ||
        _elapsed < _snapshotAt) {
      _snapshotRevision = controller.revision;
      _snapshotAt = _elapsed;
      _snapshot = controller.snapshot;
    }
    final snapshot = _snapshot;
    final hud = widget.showHud ? aiSubtitleHudText(snapshot) : null;
    final hudStays = snapshot.lacksSinhala &&
        snapshot.phase != AiSubtitleSessionPhase.ready;
    final dim = snapshot.phase == AiSubtitleSessionPhase.catchingUp;
    if (clock == null || controller.isDisposed) {
      return _Frame(const <AiDisplayCue>[], 'none|$dim', hud, dim,
          hudStays: hudStays);
    }
    final cues = controller.displayAt(clock.position);
    final signature = StringBuffer('${controller.dualSubtitles}|$dim|');
    for (final cue in cues) {
      signature
        ..write(identityHashCode(cue.source))
        ..write(cue.isTranslated ? 's' : 'e')
        ..write(identityHashCode(cue.sinhala))
        ..write(';');
    }
    return _Frame(cues, signature.toString(), hud, dim, hudStays: hudStays);
  }

  TextStyle _textStyle({
    required double size,
    required double opacity,
    required bool italic,
  }) {
    final style = widget.style;
    return TextStyle(
      fontFamily: style.fontFamily,
      fontSize: size,
      height: style.lineHeight,
      fontWeight: style.fontWeight,
      fontStyle: italic ? FontStyle.italic : FontStyle.normal,
      color: style.color.withValues(alpha: opacity),
      backgroundColor: style.background
          ? _black.withValues(alpha: style.backgroundOpacity)
          : null,
      shadows: const <Shadow>[Shadow(color: _black, blurRadius: 7)],
    );
  }

  Widget _cueBlock(AiDisplayCue cue) {
    final style = widget.style;
    final sinhala = cue.sinhala;
    final shown = sinhala ?? cue.source;
    final italic = cue.source.flags.italicAll;
    final english = sinhala == null;
    final opacity = english && _frame.dimFallback ? style.fallbackOpacity : 1.0;
    final builder = widget.textBuilder;
    if (builder != null) {
      Widget styled(String key, NormalizedCue text, double scale, double alpha) {
        Widget child = DefaultTextStyle.merge(
          style: TextStyle(
            fontStyle: italic ? FontStyle.italic : FontStyle.normal,
          ),
          child: Builder(
            builder: (context) => builder(context, _displayText(text), scale),
          ),
        );
        if (alpha < 1) child = Opacity(opacity: alpha, child: child);
        return KeyedSubtree(key: ValueKey<String>(key), child: child);
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          styled(english ? 'ai-sub-en' : 'ai-sub-si', shown, 1, opacity),
          if (!english && widget.controller.dualSubtitles)
            styled('ai-sub-dual-en', cue.source, style.dualScale,
                style.dualOpacity),
        ],
      );
    }
    final children = <Widget>[
      Text(
        _displayText(shown),
        key: ValueKey<String>(english ? 'ai-sub-en' : 'ai-sub-si'),
        textAlign: TextAlign.center,
        softWrap: true,
        style: _textStyle(
          size: style.fontSize,
          opacity: opacity,
          italic: italic,
        ),
      ),
      if (!english && widget.controller.dualSubtitles)
        Text(
          _displayText(cue.source),
          key: const ValueKey<String>('ai-sub-dual-en'),
          textAlign: TextAlign.center,
          softWrap: true,
          style: _textStyle(
            size: style.fontSize * style.dualScale,
            opacity: style.dualOpacity,
            italic: italic,
          ),
        ),
    ];
    return Column(mainAxisSize: MainAxisSize.min, children: children);
  }

  /// Lines as displayed. Text passes through unchanged, so Sinhala ZWJ
  /// conjuncts (ක්‍ර, ශ්‍රී, ක්‍ය) are never split.
  static String _displayText(NormalizedCue cue) =>
      cue.lines.map((line) => line.display).join('\n');

  Widget _stack(List<AiDisplayCue> cues, {required bool top}) {
    if (cues.isEmpty) return const SizedBox.shrink();
    final style = widget.style;
    return Align(
      alignment: Alignment(widget.alignment.x, top ? -1 : 1),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          style.horizontalPadding,
          top ? style.topPadding : 0,
          style.horizontalPadding,
          top ? 0 : style.bottomPadding,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[for (final cue in cues) _cueBlock(cue)],
        ),
      ),
    );
  }

  Widget _hud(String text) => Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: widget.hudPadding,
          child: DecoratedBox(
            key: const ValueKey<String>('ai-sub-hud'),
            decoration: BoxDecoration(
              color: _black.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Text(
                text,
                style: TextStyle(
                  fontFamily: widget.style.fontFamily,
                  fontSize: widget.hudFontSize,
                  color: _white.withValues(alpha: 0.9),
                ),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final cues = _frame.cues;
    final top = <AiDisplayCue>[
      for (final cue in cues)
        if (cue.source.flags.top) cue,
    ];
    final bottom = <AiDisplayCue>[
      for (final cue in cues)
        if (!cue.source.flags.top) cue,
    ];
    final hud = _hudVisible ? _hudShownText : null;
    return RepaintBoundary(
      child: IgnorePointer(
        child: ExcludeFocus(
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              _stack(bottom, top: false),
              _stack(top, top: true),
              if (hud != null) _hud(hud),
            ],
          ),
        ),
      ),
    );
  }
}
