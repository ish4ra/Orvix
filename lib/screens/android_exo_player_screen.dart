import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../ai_subtitles/render/exo_ai_subtitle_v2.dart';
import '../ai_subtitles/render/full_translation_hold.dart';
import '../ai_subtitles/render/full_translation_screen.dart';
import '../ai_subtitles/render/sinhala_subtitle_layer.dart';
import '../ai_subtitles/schedule/session_report.dart';
import '../ai_subtitles/schedule/session_state.dart';
import '../ai_subtitles/v2_engine_preferences.dart';
import '../models/media_item.dart';
import '../services/ai_sinhala_preferences_service.dart';
import '../services/exo_playback_diagnostics.dart';
import '../services/exo_player_preferences_service.dart';
import '../services/external_subtitle_track.dart';
import '../services/subtitle_text_cleanup.dart';
import '../services/local_p2p_startup_policy.dart';
import '../services/local_torrent_service.dart';
import '../services/media_state_service.dart';
import '../services/online_subtitle_service.dart';
import '../services/orvix_exo_player.dart';
import '../services/platform_profile.dart';
import '../services/player_orientation_controller.dart';
import '../services/screen_awake_service.dart';
import '../services/skip_segment_service.dart';
import '../services/subtitle_file_picker.dart';
import '../services/subtitle_preferences_service.dart';
import '../services/watch_party/watch_party_player_adapter.dart';
import '../services/watch_party/watch_party_service.dart';
import '../services/watch_party/watch_party_session.dart';
import '../tv/tv_theme.dart';
import '../tv/tv_widgets.dart';
import '../widgets/exo_direct_surface.dart';
import '../widgets/exo_subtitle_view.dart';
import '../widgets/player_loading_overlay.dart';
import '../widgets/watch_party_player_overlay.dart';

export '../services/exo_player_preferences_service.dart' show ExoAspectMode;

class AndroidExoPlayerResult {
  const AndroidExoPlayerResult({
    this.failed = false,
    this.switchToMpv = false,
    this.started = false,
    this.playNext = false,
    this.error,
  });

  final bool failed;
  final bool switchToMpv;
  final bool started;

  /// The user asked for the next episode from the player.
  final bool playNext;
  final String? error;
}

/// Orvix palette for the ExoPlayer screen.
class ExoPlayerColors {
  ExoPlayerColors._();

  static const lime = Color(0xFFB9FF45);
  static const lightLime = Color(0xFFCBFF75);
  static const background = Color(0xFF050806);
  static const canvas = Color(0xFF070A08);
  static const surface = Color(0xFF0B0F0C);
  static const card = Color(0xFF0D120E);
  static const text = Color(0xFFF2F5F1);
  static const muted = Color(0xFF9AA39C);
}

/// The palette of the parts that Android Mobile and Android TV share. A phone
/// uses [ExoPlayerColors]; a TV uses the neutral [TvColors] over true black.
class _Chrome {
  _Chrome._();

  static bool get tv => PlatformProfile.isAndroidTv;

  static Color get background =>
      tv ? TvColors.canvas : ExoPlayerColors.background;
  static Color get surface => tv ? TvColors.surface : ExoPlayerColors.surface;
  static Color get card => tv ? TvColors.cardRaised : ExoPlayerColors.card;
  static Color get text => tv ? TvColors.text : ExoPlayerColors.text;
  static Color get muted => tv ? TvColors.textMuted : ExoPlayerColors.muted;

  /// The accent: the TV has its own, richer lime.
  static Color get lime => tv ? TvColors.primary : ExoPlayerColors.lime;

  /// Text and icons on a lime fill.
  static Color get onLime =>
      tv ? TvColors.onPrimary : ExoPlayerColors.background;
}

extension ExoAspectModeLabel on ExoAspectMode {
  String get label => switch (this) {
        ExoAspectMode.fit => 'Fit',
        ExoAspectMode.fill => 'Fill',
        ExoAspectMode.zoom => 'Zoom',
      };

  /// Fit shows the whole picture; Fill covers the screen and crops the
  /// overflow; Zoom enlarges the fitted picture. None of them stretch.
  BoxFit get fit => switch (this) {
        ExoAspectMode.fit => BoxFit.contain,
        ExoAspectMode.fill => BoxFit.cover,
        ExoAspectMode.zoom => BoxFit.contain,
      };
}

/// Where the picture lands in [box] for a video of [videoAspect] in [mode].
/// Shared by the video layer and the image-subtitle layer so both agree.
@visibleForTesting
Rect exoVideoRect(
  Size box,
  double videoAspect,
  ExoAspectMode mode, {
  double zoom = 1.0,
}) {
  if (box.isEmpty || videoAspect <= 0 || !videoAspect.isFinite) {
    return Offset.zero & box;
  }
  final boxAspect = box.width / box.height;
  final cover = mode == ExoAspectMode.fill;
  final widthBound = cover ? videoAspect < boxAspect : videoAspect >= boxAspect;
  var width = widthBound ? box.width : box.height * videoAspect;
  var height = widthBound ? box.width / videoAspect : box.height;
  if (mode == ExoAspectMode.zoom) {
    width *= zoom;
    height *= zoom;
  }
  return Rect.fromLTWH(
    (box.width - width) / 2,
    (box.height - height) / 2,
    width,
    height,
  );
}

enum _ExoPanel {
  none,
  subtitles,
  onlineSubtitles,
  subtitleStyle,

  /// Pick an English online subtitle for AI Sinhala V2 to translate.
  translateOnline,
  audio,
  speed,
  settings,
  info,
}

/// The one button offered over the picture on its own.
enum _ExoPrompt { none, skipSegment, nextEpisode }

class AndroidExoPlayerScreen extends StatefulWidget {
  const AndroidExoPlayerScreen({
    super.key,
    required this.url,
    required this.title,
    this.mediaState,
    this.item,
    this.episode,
    this.httpHeaders,
    this.autoFallbackToMpv = false,
    this.onStartupStage,
    this.nextEpisodeLabel,
    this.releaseHint,
    this.expectedSizeBytes,
    this.expectedVideoHash,
    this.allowAiSinhalaV2 = false,
    this.aiSourceUrl,
  });

  /// Answers whether the local torrent engine is alive. Tests replace it.
  @visibleForTesting
  static Future<bool> Function() debugEngineAnswering =
      LocalTorrentService.instance.engineAnswering;

  /// Searches OpenSubtitles. Tests replace it.
  @visibleForTesting
  static Future<List<OnlineSubtitleResult>> Function({
    required MediaItem item,
    EpisodeItem? episode,
    String? releaseHint,
    int? videoSize,
    String? videoHash,
    String preferredLanguage,
  }) debugSearchSubtitles = OnlineSubtitleService.search;

  /// Downloads one OpenSubtitles result as text. Tests replace it.
  @visibleForTesting
  static Future<String> Function(OnlineSubtitleResult result)
      debugDownloadSubtitle = _downloadSubtitle;

  /// Loads intro, recap and credits times. Tests replace it.
  @visibleForTesting
  static Future<List<SkipSegment>> Function({
    required String imdbId,
    int? season,
    int? episode,
  }) debugSkipSegments = _introDbSegments;

  static Future<List<SkipSegment>> _introDbSegments({
    required String imdbId,
    int? season,
    int? episode,
  }) =>
      IntroDbService()
          .segments(imdbId: imdbId, season: season, episode: episode);

  /// Replaces SystemChrome orientation/system-UI calls in tests.
  @visibleForTesting
  static PlayerOrientationController Function(bool isTv)?
      debugOrientationController;

  static Future<String> _downloadSubtitle(OnlineSubtitleResult result) async {
    final file = await OnlineSubtitleService.materialize(result);
    return decodeSubtitleBytes(await file.readAsBytes());
  }

  /// Subtitle files are often Windows-1252 rather than UTF-8, and some are
  /// UTF-16. See [SubtitleTextCleanup.decode].
  @visibleForTesting
  static String decodeSubtitleBytes(List<int> bytes) =>
      SubtitleTextCleanup.decode(bytes);

  /// No timer ends a stream that Media3 is still loading. These only change
  /// the wording of the loading screen.
  static const slowRemoteNoticeAfter = Duration(seconds: 20);
  static const slowBufferNoticeAfter = Duration(seconds: 8);

  /// Android TV offers the next episode this long before the end, and after
  /// the end counts this down before opening it.
  static const nextEpisodeLead = Duration(seconds: 40);
  static const nextEpisodeCountdown = 8;

  final String url;
  final String title;
  final MediaStateService? mediaState;
  final MediaItem? item;
  final EpisodeItem? episode;
  final Map<String, String>? httpHeaders;

  /// Close with [AndroidExoPlayerResult.switchToMpv] on a failure before the
  /// first frame. Orvix's own routes no longer use it (the error screen
  /// offers MPV as an explicit choice); kept for callers that ask for it.
  final bool autoFallbackToMpv;

  /// Privacy-safe startup stages for the Free P2P playback trace.
  final void Function(String stage, String result, Map<String, Object?> detail)?
      onStartupStage;

  /// When set, the player offers the next episode.
  final String? nextEpisodeLabel;
  final String? releaseHint;
  final int? expectedSizeBytes;
  final String? expectedVideoHash;

  /// AI Sinhala V2 may run over this player. Only the title screen sets it,
  /// and only when the V2 kill switch `orvix_ai_sub_engine_v2_v1` (default
  /// off) and AI Sinhala are both on; the screen checks both again before
  /// it creates anything. False (the default) leaves the player unchanged.
  final bool allowAiSinhalaV2;

  /// The provider URL behind a local proxy, for AI Sinhala V2's transcript
  /// sources.
  final String? aiSourceUrl;

  @override
  State<AndroidExoPlayerScreen> createState() => _AndroidExoPlayerScreenState();
}

class _AndroidExoPlayerScreenState extends State<AndroidExoPlayerScreen>
    with WidgetsBindingObserver {
  // The full-screen video surface takes focus only when asked (controls
  // hidden). As a traversal candidate its centre could win a DPAD move on a
  // wide screen, and focus would vanish from the controls.
  final FocusNode _surfaceFocus =
      FocusNode(debugLabel: 'exo-surface', skipTraversal: true);
  final FocusNode _backFocus = FocusNode(debugLabel: 'exo-back');
  final FocusNode _timelineFocus = FocusNode(debugLabel: 'exo-timeline');
  final FocusNode _rewindFocus = FocusNode(debugLabel: 'exo-rewind');
  final FocusNode _playFocus = FocusNode(debugLabel: 'exo-play');
  final FocusNode _forwardFocus = FocusNode(debugLabel: 'exo-forward');
  final FocusNode _subtitlesFocus = FocusNode(debugLabel: 'exo-subtitles');
  final FocusNode _audioFocus = FocusNode(debugLabel: 'exo-audio');
  final FocusNode _speedFocus = FocusNode(debugLabel: 'exo-speed');
  final FocusNode _aspectFocus = FocusNode(debugLabel: 'exo-aspect');
  final FocusNode _settingsFocus = FocusNode(debugLabel: 'exo-settings');
  final FocusNode _switchFocus = FocusNode(debugLabel: 'exo-switch');
  final FocusNode _panelFocus = FocusNode(debugLabel: 'exo-panel-first');
  final FocusNode _errorFocus = FocusNode(debugLabel: 'exo-error-primary');
  final FocusNode _promptFocus = FocusNode(debugLabel: 'exo-prompt');
  final FocusScopeNode _panelScope = FocusScopeNode(debugLabel: 'exo-panel');

  OrvixExoController? _controller;
  OrvixExoValue _value = const OrvixExoValue();
  Timer? _hideTimer;
  Timer? _saveTimer;
  Timer? _slowTimer;
  Timer? _autoSubtitleTimer;
  Timer? _noticeTimer;
  Timer? _scrubTimer;
  // External subtitles are timed in Dart: the native position arrives every
  // 500 ms, so it is extrapolated between reports and repainted often.
  final Stopwatch _sinceState = Stopwatch()..start();
  final Stopwatch _bufferingFor = Stopwatch();

  /// Bytes received when the current mid-playback buffering began, so the
  /// buffering indicator can tell "data is arriving" from "nothing yet".
  int _bufferStartBytes = 0;
  Timer? _externalSubtitleTimer;
  LocalP2pStartupMonitor? _p2pStartup;
  final ExoP2pRetryPolicy _p2pRetry = ExoP2pRetryPolicy();
  late final ExoDiagnosticsLog _log;
  late final PlayerOrientationController _orientation;
  bool _controlsVisible = true;
  bool _closing = false;
  bool _started = false;
  // Set only while a Watch Party room is joined; null leaves this player
  // exactly as it is for solo playback.
  WatchPartyPlayerBinding? _watchParty;
  bool _reopening = false;

  // A cloud or HTTP stream that failed mid-film is reopened at the same
  // position. While that happens this says so over the picture.
  final ExoStreamRecovery _recovery = ExoStreamRecovery();
  String? _recovering;

  /// What the user picked, put back on a reopened stream.
  double _speed = 1.0;
  OrvixExoTrack? _chosenAudio;
  OrvixExoTrack? _chosenText;
  bool _restoreTracks = false;

  /// Android TV: draw into a native surface that can show HDR.
  bool _directOutput = false;
  bool _audioChecked = false;
  bool _hdrChecked = false;
  Duration? _resumedFrom;

  // Near the end of an episode on TV.
  bool _endHandled = false;
  bool _nextDismissed = false;
  int _nextCountdown = 0;
  Timer? _nextTimer;
  _ExoPrompt _lastPrompt = _ExoPrompt.none;
  bool _slowStartNotice = false;
  String? _error;
  ExoErrorDiagnosis? _errorDiagnosis;
  String? _notice;
  Duration _lastPosition = Duration.zero;
  Timer? _attemptTimer;
  bool _attemptWasLong = false;
  int _attempts = 0;
  ExoStartupStage? _loggedStage;
  Duration? _scrubTarget;

  // Android local Free P2P: a torrent that has not delivered video yet is
  // still connecting. The native player retries reads for as long as it is
  // open, and only real terminal evidence ends the attempt.
  late final bool _localP2p =
      LocalP2pStartupPolicy.appliesTo(localEngine: true, url: widget.url);

  _ExoPanel _panel = _ExoPanel.none;
  FocusNode? _panelOpener;
  ExoAspectMode _aspect = ExoAspectMode.fit;
  double _zoom = ExoPlayerPreferencesService.defaultZoom;
  int _seekStepSeconds = ExoPlayerPreferencesService.defaultSeekStep;
  ExternalSubtitleTrack? _external;
  bool _subtitlesOff = false;
  bool _userChoseSubtitle = false;
  Duration _subtitleOffset = Duration.zero;
  ExoSubtitleStyle _style = const ExoSubtitleStyle();
  String _preferredLanguage = SubtitlePreferencesService.defaultPreferredLanguage;
  String? _savedSubtitleLanguage;
  String? _savedAudioLanguage;
  Future<List<OnlineSubtitleResult>>? _onlineSearch;
  bool _loadingSubtitle = false;

  List<SkipSegment> _skipSegments = const [];
  SkipSegment? _activeSkipSegment;
  SkipSegment? _skippedSegment;
  bool _skipDismissed = false;

  // AI Sinhala V2, behind the kill switch orvix_ai_sub_engine_v2_v1
  // (default off). Null unless widget.allowAiSinhalaV2, the switch and AI
  // Sinhala are all on; while null the player is exactly as before.
  ExoAiSubtitleV2? _aiV2;
  int _aiV2Gen = 0;

  /// "Translate full subtitle before playing": the film is not opened before
  /// this lets it go. Null at any other time, and always with the option off.
  FullTranslationHold? _fullTranslation;
  bool _translateFullFirst = false;
  Future<void>? _aiV2FirstAttach;

  /// Counts subtitle choices, so a slow download never undoes a later one.
  int _subtitleAction = 0;
  // V2 attached once in this session, so the subtitle menu offers it again
  // after the user picked another track.
  bool _aiV2Offered = false;

  /// The V2 kill switch, for offering AI Sinhala in the subtitle menu.
  bool _aiV2Switch = false;

  /// The V2 state noted last in the playback report.
  String? _aiV2Logged;

  /// V2 is drawing the subtitles. Until it has a transcript the player's own
  /// subtitles stay on screen.
  bool _aiV2Owns = false;
  String? _aiV2Status;

  /// Whether this stream was searched for a track that stands in for V2.
  bool _standInChecked = false;

  bool get _tv => PlatformProfile.isAndroidTv;
  Duration get _seekStep => Duration(seconds: _seekStepSeconds);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _log = ExoDiagnosticsLog(
      platform: _tv ? 'Android TV' : 'Android Mobile',
      mediaKind: exoMediaKind(widget.url),
    );
    _orientation = AndroidExoPlayerScreen.debugOrientationController?.call(_tv) ??
        PlayerOrientationController(isTv: _tv);
    unawaited(_start());
    unawaited(_loadSkipSegments());
    if (widget.allowAiSinhalaV2) {
      _aiV2FirstAttach = _attachAiV2IfEnabled(beforePlayback: true);
    }
  }

  bool _fullscreenRequested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Phones play in landscape fullscreen (MPV does the same); tablets keep
    // their orientation; TV is landscape already.
    if (!_fullscreenRequested) {
      _fullscreenRequested = true;
      unawaited(_orientation.enter(MediaQuery.sizeOf(context).shortestSide));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_closing) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(_orientation.resume());
      _log.add('app', {'state': 'resumed'});
    } else if (state == AppLifecycleState.paused) {
      _log.add('app', {'state': 'paused'});
      // A film that is already playing pauses with the app (Home on a TV
      // remote, switching apps on a phone). A stream that is still starting
      // keeps loading so it is ready when the user returns.
      if (_started && (_value.playing || _value.playWhenReady)) {
        unawaited(_controller?.pause());
      }
      if (_nextCountdown > 0) _dismissNextEpisode();
    }
  }

  Future<void> _start() async {
    await _loadPreferences();
    if (!mounted || _closing) return;
    if (_translateFullFirst) {
      await _waitForFullTranslation();
      if (!mounted || _closing) return;
    }
    await _open();
  }

  /// Keeps the film closed until its whole subtitle is translated or the
  /// viewer starts it. Returns at once when AI Sinhala V2 is not running.
  Future<void> _waitForFullTranslation() async {
    try {
      await _aiV2FirstAttach;
    } catch (_) {}
    final v2 = _aiV2;
    if (!mounted || _closing || v2 == null || !v2.controller.isPreparing) {
      return;
    }
    final hold = FullTranslationHold(v2.controller);
    hold.addListener(_onFullTranslationChanged);
    setState(() => _fullTranslation = hold);
    unawaited(ScreenAwakeService.hold(true));
    final release = await hold.released;
    unawaited(ScreenAwakeService.hold(false));
    _log.add('aiV2', {'fullTranslation': release.name});
    if (mounted && !_closing) {
      setState(() => _fullTranslation = null);
      if (release == FullTranslationRelease.cancelled) {
        unawaited(_close());
      } else {
        _surfaceFocus.requestFocus();
      }
    }
    hold.dispose();
  }

  void _onFullTranslationChanged() {
    if (mounted && !_closing) setState(() {});
  }

  Future<void> _loadPreferences() async {
    try {
      final style = await ExoPlayerPreferencesService.subtitleStyle();
      final language = await SubtitlePreferencesService.preferredLanguage();
      final aspect = await ExoPlayerPreferencesService.aspectMode();
      final zoom = await ExoPlayerPreferencesService.zoom();
      final seekStep = await ExoPlayerPreferencesService.seekStepSeconds();
      final enabled = await ExoPlayerPreferencesService.subtitlesEnabled();
      final subtitleLanguage =
          await ExoPlayerPreferencesService.subtitleLanguage();
      final audioLanguage = await ExoPlayerPreferencesService.audioLanguage();
      final directOutput =
          _tv && await ExoPlayerPreferencesService.directOutput();
      final aiV2Switch = await V2EnginePreferences().isV2EngineEnabled();
      final translateFullFirst = widget.allowAiSinhalaV2 &&
          aiV2Switch &&
          await V2EnginePreferences().isPretranslateFullEnabled();
      if (!mounted) return;
      setState(() {
        _style = style;
        _preferredLanguage = language;
        _aspect = aspect;
        _zoom = zoom;
        _seekStepSeconds = seekStep;
        _subtitlesOff = !enabled;
        _savedSubtitleLanguage = subtitleLanguage;
        _savedAudioLanguage = audioLanguage;
        _directOutput = directOutput;
        _aiV2Switch = aiV2Switch;
        _translateFullFirst = translateFullFirst;
      });
    } catch (_) {
      // Defaults stay in place; playback and subtitles still work.
    }
  }

  Future<Duration> _resumePosition() async {
    final mediaState = widget.mediaState;
    final item = widget.item;
    if (mediaState == null || item == null) return Duration.zero;
    try {
      final resume =
          await mediaState.resumePosition(item, episode: widget.episode);
      if (resume != null && resume > const Duration(seconds: 5)) return resume;
    } catch (_) {}
    return Duration.zero;
  }

  Future<void> _open({Duration? resumeAt}) async {
    final start = resumeAt ?? await _resumePosition();
    if (!mounted || _closing) return;
    _attempts++;
    _standInChecked = false;
    if (!_started && start > Duration.zero) _resumedFrom = start;
    final controller = OrvixExoController(
      url: widget.url,
      headers: widget.httpHeaders ?? const <String, String>{},
      patientStartup: _localP2p,
      preferredTextLanguage: _savedSubtitleLanguage ?? _preferredLanguage,
      preferredAudioLanguage: _savedAudioLanguage ?? 'en',
      textDisabled: _subtitlesOff,
      directOutput: _directOutput,
      // A Watch Party keeps players in step, so it needs exact seeks.
      fastSeek: _tv && WatchPartyService.instance.current == null,
      startPosition: start,
    );
    controller.onDiagnostic = (event) {
      _log.add(event['kind']?.toString() ?? 'diag', event);
    };
    _controller = controller;
    _aiV2?.bindPlayer(controller);
    controller.addListener(_onValue);
    _log.add('open', {
      'attempt': _attempts,
      'patient': _localP2p,
      'resumeS': start.inSeconds,
    });
    _attemptWasLong = false;
    _attemptTimer?.cancel();
    _attemptTimer = Timer(_p2pRetry.rapidFailure, () => _attemptWasLong = true);
    try {
      await controller.open();
    } catch (error) {
      if (!mounted || _closing || !identical(_controller, controller)) return;
      _log.add('openFailed', {'error': error.runtimeType});
      await _fail(
        'The Android player could not be created on this device.',
        diagnosis: const ExoErrorDiagnosis(
          category: ExoErrorCategory.lifecycle,
          title: 'Player could not start',
          message: 'The Android player could not be created on this device.',
          suggestMpv: true,
          transientOnLocalP2p: false,
        ),
      );
      return;
    }
    if (!mounted || _closing || !identical(_controller, controller)) return;
    if (_subtitleOffset != Duration.zero) {
      unawaited(controller.setSubtitleOffset(_subtitleOffset));
    }
    if (_subtitlesOff || _external != null) {
      unawaited(controller.selectTextTrack(null));
    }
    if (_speed != 1.0) unawaited(controller.setSpeed(_speed));
    if (_started) return;
    if (_localP2p) {
      _p2pStartup ??= LocalP2pStartupMonitor(
        playerGaveUp: () async => false,
        engineAnswering: () => AndroidExoPlayerScreen.debugEngineAnswering(),
        started: () => _started || _closing,
        onSlow: () {
          if (mounted && !_closing) setState(() => _slowStartNotice = true);
        },
        onTerminal: (reason) => unawaited(_fail(reason)),
        onStage: widget.onStartupStage,
      )..begin();
    } else {
      // Not a deadline: Media3's own connect/read timeouts and retry policy
      // decide when a remote stream has failed. This only changes the text.
      _slowTimer ??= Timer(AndroidExoPlayerScreen.slowRemoteNoticeAfter, () {
        if (_started || _closing || !mounted) return;
        _log.add('slowStart', {'stage': _value.startupStage.name});
        setState(() => _slowStartNotice = true);
      });
    }
  }

  void _onValue() {
    final controller = _controller;
    if (controller == null || !mounted || _closing) return;
    final value = controller.value;
    if (value.position > Duration.zero) _lastPosition = value.position;

    final stage = value.startupStage;
    if (!_started && stage != _loggedStage) {
      _loggedStage = stage;
      _log.add('stage', {
        'stage': stage.name,
        'bytes': value.bytesLoaded,
        'http': value.httpStatus,
      });
    }

    if (!_started && value.started) {
      _started = true;
      _slowTimer?.cancel();
      _p2pStartup?.stop();
      _attemptTimer?.cancel();
      _slowStartNotice = false;
      _log.add('playing', {
        'firstFrameMs': value.firstFrame?.inMilliseconds,
        'firstByteMs': value.firstByte?.inMilliseconds,
      });
      _saveTimer?.cancel();
      _saveTimer = Timer.periodic(
        const Duration(seconds: 10),
        (_) => unawaited(_persistProgress()),
      );
      _scheduleAutoSubtitle();
      // On TV the remote lands on Play/Pause; touch keeps the surface.
      _showControls(focusPlay: _tv);
      final resumed = _resumedFrom;
      if (resumed != null) _showNotice('Resuming from ${_format(resumed)}');
      // The screen replaces its controller when it retries a stream, so the
      // adapter looks it up each time.
      _watchParty ??= WatchPartyService.instance.attachPlayer(
        ExoWatchPartyAdapter(() => _controller),
        item: widget.item,
        episode: widget.episode,
      );
    }

    if (_recovering != null && value.started) _recovering = null;
    if (value.started && value.playing) _recovery.playing();
    if (value.tracks.isNotEmpty) {
      _onTracks(controller, value);
      _standInForAiV2(value);
    }

    if (_started && value.buffering) {
      if (!_bufferingFor.isRunning) {
        _bufferStartBytes = value.bytesLoaded;
        _bufferingFor
          ..reset()
          ..start();
        _log.add('buffering', {'atS': value.position.inSeconds});
      }
    } else if (_bufferingFor.isRunning) {
      _log.add('bufferingEnded', {'ms': _bufferingFor.elapsedMilliseconds});
      _bufferingFor
        ..stop()
        ..reset();
    }

    if (value.hasError && !_reopening && _error == null) {
      unawaited(_handleError(controller, value));
    }
    _updateSkipSegment(value.position);
    if (value.position != _value.position || value.playing != _value.playing) {
      _sinceState.reset();
    }
    setState(() => _value = value);
    _onEndedChanged(value.state == OrvixExoState.ended);
    if (!_nextEpisodeDue) _nextDismissed = false;
    _syncPrompt();
  }

  /// Once per stream: put the user's tracks back after a reopen, and say
  /// what this device cannot do instead of staying silent.
  void _onTracks(OrvixExoController controller, OrvixExoValue value) {
    if (_restoreTracks) {
      _restoreTracks = false;
      OrvixExoTrack? same(OrvixExoTrack? wanted) => wanted == null
          ? null
          : value.tracks
              .where((t) =>
                  t.type == wanted.type &&
                  t.group == wanted.group &&
                  t.track == wanted.track &&
                  t.mimeType == wanted.mimeType)
              .firstOrNull;
      final audio = same(_chosenAudio);
      if (audio != null) unawaited(controller.selectAudioTrack(audio));
      final text = same(_chosenText);
      if (text != null && !_subtitlesOff && _external == null) {
        unawaited(controller.selectTextTrack(text));
      }
    }
    if (!_started) return;
    if (!_audioChecked) {
      _audioChecked = true;
      final audio = value.audioTracks;
      if (audio.isNotEmpty && audio.every((t) => !t.supported)) {
        _log.add('audioUnsupported', {'mime': audio.first.mimeType});
        _showNotice(
          'No sound: this device cannot play '
          '${audio.first.codecName ?? 'this audio format'}. '
          'Switch to MPV to hear it.',
          lasting: const Duration(seconds: 10),
        );
        return;
      }
    }
    if (_tv && !_hdrChecked && !_directOutput) {
      final hdr = _selectedVideo(value)?.hdr;
      if (hdr != null) {
        _hdrChecked = true;
        unawaited(_offerDirectOutput(hdr));
      }
    }
  }

  static OrvixExoTrack? _selectedVideo(OrvixExoValue value) =>
      value.videoTracks.where((t) => t.selected).firstOrNull;

  /// Tells the user once, on their first HDR film, where HDR output is.
  Future<void> _offerDirectOutput(String hdr) async {
    try {
      if (await ExoPlayerPreferencesService.hdrHintShown()) return;
      await ExoPlayerPreferencesService.setHdrHintShown();
    } catch (_) {
      return;
    }
    if (!mounted || _closing) return;
    _showNotice(
      '$hdr film: for real HDR, set Video output to Direct in Player settings',
      lasting: const Duration(seconds: 10),
    );
  }

  /// Opens the same stream again at the last position and keeps everything
  /// the user set: paused or playing, speed, audio, subtitles and timing.
  Future<void> _reopen({
    required String message,
    Duration wait = Duration.zero,
  }) async {
    if (_reopening) return;
    _reopening = true;
    final old = _controller;
    final paused = !_value.playWhenReady;
    final at = _value.state == OrvixExoState.ended
        ? _value.position
        : _lastPosition;
    _controller = null;
    _scrubTimer?.cancel();
    _scrubTarget = null;
    setState(() {
      _recovering = message;
      _value = OrvixExoValue(
        state: OrvixExoState.buffering,
        position: at,
        duration: _value.duration,
        playWhenReady: !paused,
        speed: _speed,
        tracks: _value.tracks,
      );
    });
    try {
      if (old != null) {
        old.removeListener(_onValue);
        await old.close();
      }
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      if (!mounted || _closing) return;
      _restoreTracks = true;
      await _open(resumeAt: at);
      if (paused) await _controller?.pause();
    } finally {
      _reopening = false;
    }
  }

  // ------------------------------------------------------------ next episode

  bool get _nextEpisodeDue {
    if (!_tv || widget.nextEpisodeLabel == null || !_started) return false;
    final value = _value;
    if (value.state == OrvixExoState.ended) return true;
    final duration = value.duration;
    if (duration < const Duration(minutes: 5)) return false;
    if (duration - value.position <= AndroidExoPlayerScreen.nextEpisodeLead) {
      return true;
    }
    // Closing credits that run to the end of the file.
    final segment = _activeSkipSegment;
    return segment?.type == SkipSegmentType.outro &&
        duration - segment!.end <= const Duration(minutes: 2);
  }

  void _onEndedChanged(bool ended) {
    if (ended == _endHandled) return;
    _endHandled = ended;
    if (!ended) {
      _cancelNextCountdown();
      return;
    }
    _log.add('ended');
    unawaited(_persistProgress());
    if (_tv &&
        widget.nextEpisodeLabel != null &&
        !_nextDismissed &&
        _panel == _ExoPanel.none) {
      _hideTimer?.cancel();
      setState(() => _nextCountdown = AndroidExoPlayerScreen.nextEpisodeCountdown);
      _nextTimer?.cancel();
      _nextTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || _closing) {
          timer.cancel();
          return;
        }
        if (_nextCountdown <= 1) {
          timer.cancel();
          unawaited(_close(playNext: true));
        } else {
          setState(() => _nextCountdown--);
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _nextCountdown > 0) _promptFocus.requestFocus();
      });
    } else {
      _showControls(focusPlay: _tv && _panel == _ExoPanel.none);
    }
  }

  void _cancelNextCountdown() {
    _nextTimer?.cancel();
    _nextTimer = null;
    if (_nextCountdown != 0 && mounted) setState(() => _nextCountdown = 0);
  }

  void _dismissNextEpisode() {
    _cancelNextCountdown();
    setState(() => _nextDismissed = true);
    if (_value.state == OrvixExoState.ended) {
      _showControls(focusPlay: _tv);
    } else {
      _focusIdle();
    }
    _syncPrompt();
  }

  _ExoPrompt get _prompt {
    if (!_started || _error != null || _panel != _ExoPanel.none) {
      return _ExoPrompt.none;
    }
    if (_nextEpisodeDue && !_nextDismissed) return _ExoPrompt.nextEpisode;
    if (_activeSkipSegment != null && !_skipDismissed) {
      return _ExoPrompt.skipSegment;
    }
    return _ExoPrompt.none;
  }

  /// On TV a prompt that appears while the controls are hidden takes the
  /// remote, so one press of OK skips or plays the next episode. It never
  /// takes focus away from the controls.
  void _syncPrompt() {
    final prompt = _prompt;
    if (prompt == _lastPrompt) return;
    final hadFocus = _promptFocus.hasFocus;
    _lastPrompt = prompt;
    if (!_tv || _panel != _ExoPanel.none || _error != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _panel != _ExoPanel.none || _error != null) return;
      if (prompt != _ExoPrompt.none) {
        if (!_controlsVisible) _promptFocus.requestFocus();
      } else if (hadFocus) {
        (_controlsVisible ? _playFocus : _surfaceFocus).requestFocus();
      }
    });
  }

  /// Focus while the controls are hidden: the prompt if there is one, else
  /// the picture.
  void _focusIdle() {
    if (_tv && _prompt != _ExoPrompt.none) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_controlsVisible && _prompt != _ExoPrompt.none) {
          _promptFocus.requestFocus();
        }
      });
      return;
    }
    _surfaceFocus.requestFocus();
  }

  Future<void> _handleError(
    OrvixExoController controller,
    OrvixExoValue value,
  ) async {
    final error = value.error ??
        OrvixExoError(
          code: value.errorCode ?? 'ERROR_CODE_UNSPECIFIED',
          message: value.errorMessage ?? '',
        );
    final diagnosis = ExoErrorClassifier.classify(error);
    _log.add('error', {
      'code': error.code,
      'category': diagnosis.category.name,
      'http': error.httpStatus,
      'type': error.errorType,
      'causes': error.causes,
      'renderer': error.rendererMime,
      'support': error.rendererSupport,
    });
    final message = value.errorMessage?.trim().isNotEmpty == true
        ? value.errorMessage!
        : 'ExoPlayer reported a playback error.';
    if (!_localP2p) {
      // The film was playing: a dropped connection or a decoder the TV took
      // away is worth reopening. A stream that never started is not.
      final wait = _started
          ? _recovery.next(diagnosis, httpStatus: error.httpStatus)
          : null;
      if (wait == null) {
        await _fail(diagnosis.message, diagnosis: diagnosis);
        return;
      }
      _log.add('recover', {
        'category': diagnosis.category.name,
        'count': _recovery.attempts,
        'atS': _lastPosition.inSeconds,
      });
      await _reopen(message: 'Reconnecting…', wait: wait);
      return;
    }
    // Local torrent: errors a slow swarm causes reopen the same stream at the
    // same position; genuine errors end the attempt.
    _reopening = true;
    try {
      final terminal = LocalP2pStartupPolicy.exoErrorCodeIsTerminal(
            value.errorCode,
          ) ||
          LocalP2pStartupPolicy.exoErrorIsTerminal(message);
      final engineUp = await AndroidExoPlayerScreen.debugEngineAnswering();
      if (!mounted || _closing || !identical(_controller, controller)) return;
      final retry = !terminal &&
          _p2pRetry.shouldRetry(
            description: message,
            attemptWasLong: _attemptWasLong,
            engineAnswering: engineUp,
          );
      if (!retry) {
        widget.onStartupStage?.call('playerStart', 'terminal', {
          'code': value.errorCode,
          'engineAnswering': engineUp,
        });
        await _fail(
          engineUp
              ? diagnosis.message
              : 'The local torrent engine stopped answering.',
          diagnosis: diagnosis,
        );
        return;
      }
      if (_p2pRetry.attempts <= 3) {
        widget.onStartupStage?.call('playerError', 'transient', {
          'code': value.errorCode,
          'count': _p2pRetry.attempts,
        });
      }
      _log.add('reopen', {'reason': value.errorCode, 'count': _p2pRetry.attempts});
      controller.removeListener(_onValue);
      _controller = null;
      controller.dispose();
      if (mounted && !_started) setState(() => _slowStartNotice = true);
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted || _closing) return;
      await _open(resumeAt: _started ? _lastPosition : null);
    } finally {
      _reopening = false;
    }
  }

  Future<void> _fail(String message, {ExoErrorDiagnosis? diagnosis}) async {
    if (!mounted || _closing) return;
    _slowTimer?.cancel();
    _p2pStartup?.stop();
    _hideTimer?.cancel();
    _log.add('failed', {
      'category': diagnosis?.category.name ?? 'startup',
      'started': _started,
    });
    setState(() {
      _error = message;
      _errorDiagnosis = diagnosis;
      _recovering = null;
      _slowStartNotice = false;
      _panel = _ExoPanel.none;
    });

    if (widget.autoFallbackToMpv && !_started) {
      await Future<void>.delayed(const Duration(milliseconds: 650));
      if (!mounted || _closing) return;
      await _close(failed: true, switchToMpv: true, error: message);
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _errorFocus.requestFocus();
    });
  }

  /// Opens the same source again in ExoPlayer, at the last position.
  Future<void> _retry() async {
    final old = _controller;
    _controller = null;
    if (old != null) {
      old.removeListener(_onValue);
      await old.close();
    }
    if (!mounted || _closing) return;
    _log.add('retry', {'byUser': true});
    _p2pStartup = null;
    _slowTimer = null;
    _recovery.reset();
    _restoreTracks = true;
    setState(() {
      _error = null;
      _errorDiagnosis = null;
      _value = const OrvixExoValue();
      _slowStartNotice = false;
    });
    _surfaceFocus.requestFocus();
    await _open(resumeAt: _started ? _lastPosition : null);
  }

  Future<void> _loadSkipSegments() async {
    try {
      if (!await SkipSegmentPreferencesService.isEnabled()) return;
      final item = widget.item;
      if (item == null) return;
      final imdb = IntroDbService.imdbIdFrom(item.id) ??
          IntroDbService.imdbIdFrom(widget.episode?.id ?? '');
      if (imdb == null) return;
      final episode = widget.episode;
      final segments = await AndroidExoPlayerScreen.debugSkipSegments(
        imdbId: imdb,
        season: episode?.season,
        episode: episode?.episode,
      );
      if (!mounted || _closing) return;
      setState(() => _skipSegments = segments);
    } catch (_) {}
  }

  void _updateSkipSegment(Duration position) {
    if (_skipSegments.isEmpty) return;
    // A skip may land just before the end of the segment (see fastSeek).
    bool justSkipped(SkipSegment segment) =>
        identical(segment, _skippedSegment) &&
        segment.end - position < const Duration(seconds: 5);
    final current = _skipSegments.cast<SkipSegment?>().firstWhere(
          (segment) => segment!.contains(position) && !justSkipped(segment),
          orElse: () => null,
        );
    if (identical(current, _activeSkipSegment)) return;
    _activeSkipSegment = current;
    _skipDismissed = false;
  }

  Future<void> _skipActiveSegment() async {
    final segment = _activeSkipSegment;
    if (segment == null) return;
    var target = segment.end;
    final duration = _value.duration;
    if (duration > Duration.zero && target >= duration) {
      target = duration - const Duration(milliseconds: 1);
    }
    await _controller?.seekTo(target);
    if (!mounted) return;
    setState(() {
      _skippedSegment = segment;
      _activeSkipSegment = null;
      _skipDismissed = true;
    });
    // On TV the film simply carries on after a skip.
    if (!_tv) _showControls();
    _syncPrompt();
  }

  // ---------------------------------------------------------------- subtitles

  void _scheduleAutoSubtitle() {
    _autoSubtitleTimer?.cancel();
    _autoSubtitleTimer = Timer(const Duration(seconds: 6), () {
      unawaited(_autoSelectSubtitle());
    });
  }

  /// Never leaves the user silently without subtitles: when the stream has
  /// no selected subtitle track, the best OpenSubtitles match in the
  /// preferred language is loaded, as the MPV player does. A user who turned
  /// subtitles off keeps them off.
  Future<void> _autoSelectSubtitle() async {
    if (!mounted || _closing || _userChoseSubtitle || _subtitlesOff) return;
    if (_external != null || _aiV2Owns) return;
    final text = _value.textTracks;
    if (text.any((track) => track.selected)) return;
    final wanted = OnlineSubtitleService.normalizeLanguage(
      _savedSubtitleLanguage ?? _preferredLanguage,
    );
    final preferred = text.where(
      (track) =>
          track.supported &&
          OnlineSubtitleService.normalizeLanguage(track.language ?? '') ==
              wanted,
    );
    if (preferred.isNotEmpty) {
      await _selectEmbedded(preferred.first, userChoice: false);
      return;
    }
    final item = widget.item;
    if (item == null) return;
    try {
      final results = await _searchOnline();
      if (!mounted || _closing || _userChoseSubtitle || _external != null) {
        return;
      }
      final match = results.where((r) => r.language == wanted).toList();
      if (match.isEmpty || _aiV2Owns) return;
      await _loadOnline(match.first, userChoice: false);
    } catch (_) {
      // Automatic subtitles are best effort; the panel still offers them.
    }
  }

  Future<List<OnlineSubtitleResult>> _searchOnline() {
    final item = widget.item;
    if (item == null) return Future.value(const <OnlineSubtitleResult>[]);
    return _onlineSearch ??= AndroidExoPlayerScreen.debugSearchSubtitles(
      item: item,
      episode: widget.episode,
      releaseHint: widget.releaseHint,
      videoSize: widget.expectedSizeBytes,
      videoHash: widget.expectedVideoHash,
      preferredLanguage: _preferredLanguage,
    );
  }

  void _rememberSubtitleChoice({required bool enabled, String? language}) {
    unawaited(ExoPlayerPreferencesService.setSubtitlesEnabled(enabled)
        .catchError((Object _) {}));
    if (enabled && language != null && language.trim().isNotEmpty) {
      _savedSubtitleLanguage = language;
      unawaited(ExoPlayerPreferencesService.setSubtitleLanguage(language)
          .catchError((Object _) {}));
    }
  }

  Future<void> _selectEmbedded(
    OrvixExoTrack track, {
    bool userChoice = true,
  }) async {
    if (userChoice) {
      _detachAiV2();
      _userChoseSubtitle = true;
      _rememberSubtitleChoice(enabled: true, language: track.language);
    }
    _chosenText = track;
    setState(() {
      _external = null;
      _subtitlesOff = false;
    });
    _syncExternalSubtitleTimer();
    await _controller?.selectTextTrack(track);
    _log.add('subtitle', {'kind': 'embedded', 'mime': track.mimeType});
    if (userChoice) {
      _showNotice('Subtitles: ${track.displayName}');
      _closePanel();
    }
  }

  Future<void> _subtitlesOffNow() async {
    _detachAiV2();
    _userChoseSubtitle = true;
    _rememberSubtitleChoice(enabled: false);
    setState(() {
      _external = null;
      _subtitlesOff = true;
    });
    _syncExternalSubtitleTimer();
    await _controller?.selectTextTrack(null);
    _showNotice('Subtitles off');
    _closePanel();
  }

  Future<void> _applyExternal(
    ExternalSubtitleTrack track, {
    bool userChoice = true,
  }) async {
    if (track.isEmpty) {
      _showNotice('That subtitle file has no readable lines.');
      return;
    }
    if (userChoice) {
      _detachAiV2();
      _userChoseSubtitle = true;
      _rememberSubtitleChoice(enabled: true, language: track.language);
    }
    setState(() {
      _external = track;
      _subtitlesOff = false;
    });
    _syncExternalSubtitleTimer();
    await _controller?.selectTextTrack(null);
    _log.add('subtitle', {'kind': 'external', 'source': track.source});
    _showNotice('Subtitles: ${track.label}');
  }

  Future<void> _loadOnline(
    OnlineSubtitleResult result, {
    bool userChoice = true,
  }) async {
    if (_loadingSubtitle) return;
    setState(() => _loadingSubtitle = true);
    try {
      final text = await AndroidExoPlayerScreen.debugDownloadSubtitle(result);
      if (!mounted || _closing) return;
      await _applyExternal(
        ExternalSubtitleTrack.parse(
          text,
          label: '${result.languageLabel} • OpenSubtitles',
          language: result.language,
          source: 'online',
        ),
        userChoice: userChoice,
      );
      if (userChoice) _closePanel();
    } catch (_) {
      if (mounted && userChoice) {
        _showNotice('Could not download that subtitle. Try another one.');
      }
    } finally {
      if (mounted) setState(() => _loadingSubtitle = false);
    }
  }

  Future<void> _loadSubtitleFile() async {
    try {
      final path = await pickExternalSubtitlePath();
      if (path == null || path.isEmpty || !mounted) return;
      final text = AndroidExoPlayerScreen.decodeSubtitleBytes(
        await File(path).readAsBytes(),
      );
      final name = path.split(Platform.pathSeparator).last;
      await _applyExternal(ExternalSubtitleTrack.parse(text, label: name));
      _closePanel();
    } catch (_) {
      if (mounted) _showNotice('Could not read that subtitle file.');
    }
  }

  /// Positive delays show subtitles later, negative earlier. The delay is
  /// kept across seeks and reopened streams; [Duration.zero] resets it.
  Future<void> _changeSubtitleOffset(Duration delta) async {
    final next = delta == Duration.zero ? Duration.zero : _subtitleOffset + delta;
    const limit = Duration(minutes: 10);
    final clamped = next > limit
        ? limit
        : next < -limit
            ? -limit
            : next;
    setState(() => _subtitleOffset = clamped);
    _aiV2?.setOffset(clamped);
    await _controller?.setSubtitleOffset(clamped);
  }

  /// Creates AI Sinhala V2 over this player when the kill switch and AI
  /// Sinhala are both on (see [ExoAiSubtitleV2.attachIfEnabled]).
  /// [asked]: the user chose AI Sinhala in the subtitle menu.
  /// [beforePlayback]: the film has not been opened yet.
  Future<void> _attachAiV2IfEnabled({
    bool asked = false,
    bool beforePlayback = false,
  }) async {
    if (!widget.allowAiSinhalaV2 && !asked) return;
    if (_closing || _aiV2 != null) return;
    final gen = ++_aiV2Gen;
    final v2 = await ExoAiSubtitleV2.attachIfEnabled(
      player: _controller,
      aiSinhalaEnabled:
          asked ? () async => true : AiSinhalaPreferencesService.isEnabled,
      title: widget.title,
      item: widget.item,
      episode: widget.episode,
      userOffset: _subtitleOffset,
      beforePlayback: beforePlayback,
      // Only called once the V2 kill switch is on (see attachIfEnabled).
      mediaContext: () => ExoAiSubtitleV2.mediaContextFor(
        url: widget.url,
        aiSourceUrl: widget.aiSourceUrl,
        title: widget.title,
        item: widget.item,
        episode: widget.episode,
        releaseHint: widget.releaseHint,
        initialPlayhead: _value.position,
      ),
      startsAt: () async => _value.position > Duration.zero
          ? _value.position
          : await _resumePosition(),
    );
    if (v2 == null) return;
    if (!mounted || _closing || gen != _aiV2Gen || _aiV2 != null) {
      unawaited(v2.dispose());
      return;
    }
    // The native player may have been created (or replaced) meanwhile.
    v2.bindPlayer(_controller);
    v2.setOffset(_subtitleOffset);
    _log.add('aiV2', {'state': 'attached'});
    v2.controller.addListener(_onAiV2Changed);
    setState(() {
      _aiV2 = v2;
      _aiV2Offered = true;
    });
    _standInChecked = false;
    _standInForAiV2(_value);
    _onAiV2Changed();
  }

  /// Selects an English subtitle of the film itself for the moments V2 has
  /// nothing to draw: while it starts, after a jump, on a connection that is
  /// too slow to read ahead. The player looks only for the language the user
  /// prefers, which may be missing, and not at all once subtitles were
  /// turned off in an earlier film.
  void _standInForAiV2(OrvixExoValue value) {
    if (_aiV2 == null || _standInChecked || value.tracks.isEmpty) return;
    _standInChecked = true;
    if (_external != null) return;
    final tracks = value.textTracks;
    if (!_subtitlesOff && tracks.any((track) => track.selected)) return;
    final standIn = ExoAiSubtitleV2.standInFrom(tracks) ??
        // AI Sinhala was asked for in the menu: other lines meanwhile.
        (_userChoseSubtitle
            ? tracks
                .where((t) => t.supported && !t.isBitmapSubtitle)
                .firstOrNull
            : null);
    if (standIn == null) return;
    setState(() => _subtitlesOff = false);
    unawaited(_controller?.selectTextTrack(standIn));
  }

  /// Hands the subtitles over once V2 has a transcript, and back if it
  /// loses it, so there is always exactly one set of subtitles.
  void _onAiV2Changed() {
    final v2 = _aiV2;
    if (v2 == null || !mounted || _closing) return;
    _logAiV2(v2.controller.report);
    final owns = v2.controller.ownsSubtitles;
    final status = aiSubtitleHudText(v2.controller.snapshot);
    if (owns == _aiV2Owns &&
        (status == _aiV2Status || _panel != _ExoPanel.subtitles)) {
      return;
    }
    void apply() {
      _aiV2Owns = owns;
      _aiV2Status = status;
    }

    // The controller may report from inside a build.
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      apply();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closing) setState(() {});
      });
    } else {
      setState(apply);
    }
  }

  /// Notes every new state of V2 for the playback report.
  void _logAiV2(AiSubtitleReport report) {
    final fields = report.logFields;
    if ('$fields' == _aiV2Logged) return;
    _aiV2Logged = '$fields';
    _log.add('aiV2', fields);
  }

  /// Removes AI Sinhala V2; the player's own subtitles show again.
  void _detachAiV2() {
    _aiV2Gen++;
    _subtitleAction++;
    final v2 = _aiV2;
    if (v2 == null) return;
    v2.controller.removeListener(_onAiV2Changed);
    _aiV2 = null;
    _aiV2Logged = null;
    _log.add('aiV2', {'state': 'detached'});
    _aiV2Owns = false;
    _aiV2Status = null;
    if (mounted && !_closing) setState(() {});
    unawaited(v2.dispose());
  }

  /// V2 stopped for a reason a new start can fix (a key was added, the
  /// connection is back, a transcript appeared).
  bool get _aiV2CanRetry {
    final snapshot = _aiV2?.controller.snapshot;
    return snapshot != null &&
        (snapshot.phase == AiSubtitleSessionPhase.degraded ||
            snapshot.acquisitionExhausted);
  }

  /// The subtitle menu's "AI Sinhala" choice. It also turns AI Sinhala on
  /// for the next films, as picking a subtitle language does.
  Future<void> _selectAiV2() async {
    final retry = _aiV2CanRetry;
    _closePanel();
    if (_aiV2 != null && !retry) return;
    _detachAiV2();
    await _startAiV2(remember: true);
    if (!mounted || _closing) return;
    _showNotice(_aiV2 != null
        ? 'AI Sinhala is starting. Subtitles change when it is ready.'
        : 'AI Sinhala could not start.');
  }

  /// [remember]: AI Sinhala also stays on for the next films.
  Future<void> _startAiV2({bool remember = false}) async {
    _userChoseSubtitle = true;
    setState(() {
      _external = null;
      _subtitlesOff = false;
    });
    _syncExternalSubtitleTimer();
    if (remember) {
      _rememberSubtitleChoice(enabled: true);
      try {
        await AiSinhalaPreferencesService.setEnabled(true);
      } catch (_) {}
    }
    await _attachAiV2IfEnabled(asked: true);
  }

  /// Translates an online English subtitle the user picked, for films whose
  /// own subtitles are missing, pictures, or out of step.
  Future<void> _translateOnline(OnlineSubtitleResult result) async {
    if (_loadingSubtitle) return;
    final action = _subtitleAction;
    setState(() => _loadingSubtitle = true);
    try {
      final text = await AndroidExoPlayerScreen.debugDownloadSubtitle(result);
      // Another subtitle, or none, was chosen while this one downloaded.
      if (!mounted || _closing || action != _subtitleAction) return;
      final alreadyRunning = _aiV2 != null;
      if (!alreadyRunning) await _startAiV2();
      final v2 = _aiV2;
      if (!mounted || _closing) return;
      if (v2 == null) {
        _showNotice('AI Sinhala could not start.');
        return;
      }
      final started = await v2.controller.useChosenTranscript(
        utf8.encode(text),
        locator: result.id,
        label: result.label,
      );
      if (!mounted || _closing || !identical(v2, _aiV2)) return;
      if (!started) {
        if (!alreadyRunning) _detachAiV2();
        _showNotice('That subtitle has no text to translate. Try another one.');
        return;
      }
      _userChoseSubtitle = true;
      _showNotice('Translating this subtitle to Sinhala');
      _closePanel();
    } catch (_) {
      if (mounted) {
        _showNotice('Could not download that subtitle. Try another one.');
      }
    } finally {
      if (mounted) setState(() => _loadingSubtitle = false);
    }
  }

  Future<void> _updateStyle(ExoSubtitleStyle next) async {
    setState(() => _style = next);
    try {
      await ExoPlayerPreferencesService.setSubtitleStyle(next);
    } catch (_) {}
  }

  Future<void> _resetStyle() async {
    try {
      final style = await ExoPlayerPreferencesService.resetSubtitleStyle();
      if (!mounted) return;
      setState(() => _style = style);
    } catch (_) {
      if (mounted) setState(() => _style = const ExoSubtitleStyle());
    }
    _showNotice('Subtitle style reset');
  }

  Duration get _estimatedPosition {
    final value = _value;
    if (!value.playing) return value.position;
    final ahead = Duration(
      microseconds:
          (_sinceState.elapsedMicroseconds * value.speed).round().clamp(0, 1000000),
    );
    return value.position + ahead;
  }

  void _syncExternalSubtitleTimer() {
    if (_external == null || _closing) {
      _externalSubtitleTimer?.cancel();
      _externalSubtitleTimer = null;
      return;
    }
    _externalSubtitleTimer ??= Timer.periodic(
      const Duration(milliseconds: 100),
      (_) {
        if (mounted && _value.playing) setState(() {});
      },
    );
  }

  List<String> get _subtitleLines {
    if (_subtitlesOff) return const <String>[];
    final external = _external;
    if (external != null) {
      return external.linesAt(_estimatedPosition, offset: _subtitleOffset);
    }
    return _value.cueText;
  }

  // ------------------------------------------------------------------ actions

  void _showNotice(
    String message, {
    Duration lasting = const Duration(seconds: 3),
  }) {
    _noticeTimer?.cancel();
    setState(() => _notice = message);
    _noticeTimer = Timer(lasting, () {
      if (mounted) setState(() => _notice = null);
    });
  }

  void _showControls({bool focusPlay = false}) {
    if (!mounted) return;
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    if (focusPlay) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _playFocus.requestFocus();
      });
    }
    _scheduleHide();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (_error != null || _panel != _ExoPanel.none || !_started) return;
    _hideTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted || _error != null || _panel != _ExoPanel.none) return;
      if (!(_value.playing)) return;
      setState(() => _controlsVisible = false);
      _focusIdle();
    });
  }

  void _hideControls() {
    _hideTimer?.cancel();
    setState(() => _controlsVisible = false);
    _focusIdle();
  }

  Future<void> _togglePlay() async {
    final controller = _controller;
    if (controller == null) return;
    if (_value.state == OrvixExoState.ended) {
      // Play after the end starts the film again.
      _cancelNextCountdown();
      await controller.seekTo(Duration.zero);
      await controller.play();
    } else if (_value.playing || _value.playWhenReady) {
      await controller.pause();
    } else {
      await controller.play();
    }
    _showControls();
  }

  Duration _clampToMedia(Duration target) {
    if (target < Duration.zero) return Duration.zero;
    final duration = _value.duration;
    if (duration > Duration.zero && target > duration) return duration;
    return target;
  }

  Future<void> _seekRelative(Duration offset) async {
    final controller = _controller;
    if (controller == null || !_started) return;
    _scrubTimer?.cancel();
    _scrubTarget = null;
    await controller.seekTo(_clampToMedia(_value.position + offset));
    _showControls();
  }

  /// A held DPAD key scrubs: the target moves on every repeat and the seek
  /// is sent once, when the key is released or the remote goes quiet.
  void _scrub(Duration offset) {
    if (_controller == null || !_started) return;
    final base = _scrubTarget ?? _value.position;
    setState(() => _scrubTarget = _clampToMedia(base + offset));
    _showControls();
    _scrubTimer?.cancel();
    _scrubTimer = Timer(const Duration(milliseconds: 450), _commitScrub);
  }

  void _commitScrub() {
    _scrubTimer?.cancel();
    final target = _scrubTarget;
    if (target == null) return;
    _scrubTarget = null;
    unawaited(_controller?.seekTo(target));
    if (mounted) setState(() {});
  }

  KeyEventResult _seekKey(KeyEvent event, {required bool forward}) {
    final offset = forward ? _seekStep : -_seekStep;
    if (event is KeyRepeatEvent) {
      _scrub(offset);
    } else if (event is KeyDownEvent) {
      unawaited(_seekRelative(offset));
    }
    return KeyEventResult.handled;
  }

  void _openPanel(_ExoPanel panel, {FocusNode? opener}) {
    _hideTimer?.cancel();
    if (_nextCountdown > 0) {
      _nextDismissed = true;
      _cancelNextCountdown();
    }
    if (_panel == _ExoPanel.none) {
      _panelOpener = opener ?? FocusManager.instance.primaryFocus;
    }
    setState(() {
      _panel = panel;
      _controlsVisible = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _panelFocus.requestFocus();
    });
  }

  /// Closes the panel and returns the remote to the control that opened it.
  void _closePanel() {
    if (_panel == _ExoPanel.none) return;
    final opener = _panelOpener;
    _panelOpener = null;
    setState(() => _panel = _ExoPanel.none);
    _showControls();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (opener != null && opener.context != null && opener.canRequestFocus) {
        opener.requestFocus();
      } else {
        _playFocus.requestFocus();
      }
    });
  }

  /// Puts the remote on the panel's first row when nothing inside the panel
  /// has focus (for example after results finished loading).
  void _ensurePanelFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _panel == _ExoPanel.none) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary == null || !primary.ancestors.contains(_panelScope)) {
        _panelFocus.requestFocus();
      }
    });
  }

  void _switchPanel(_ExoPanel panel) {
    setState(() => _panel = panel);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _panelFocus.requestFocus();
    });
  }

  Future<void> _setAspect(ExoAspectMode mode) async {
    setState(() => _aspect = mode);
    _showNotice('Picture: ${mode.label}'
        '${mode == ExoAspectMode.zoom ? ' ${(_zoom * 100).round()}%' : ''}');
    _log.add('aspect', {'mode': mode.name});
    try {
      await ExoPlayerPreferencesService.setAspectMode(mode);
    } catch (_) {}
  }

  void _cycleAspect() {
    unawaited(_setAspect(ExoAspectMode
        .values[(_aspect.index + 1) % ExoAspectMode.values.length]));
    _showControls();
  }

  Future<void> _changeZoom(double delta) async {
    final next = (_zoom + delta)
        .clamp(ExoPlayerPreferencesService.minZoom,
            ExoPlayerPreferencesService.maxZoom)
        .toDouble();
    setState(() {
      _zoom = double.parse(next.toStringAsFixed(2));
      _aspect = ExoAspectMode.zoom;
    });
    try {
      await ExoPlayerPreferencesService.setZoom(_zoom);
      await ExoPlayerPreferencesService.setAspectMode(ExoAspectMode.zoom);
    } catch (_) {}
  }

  Future<void> _cycleSeekStep(int direction) async {
    const steps = ExoPlayerPreferencesService.seekSteps;
    final index = steps.indexOf(_seekStepSeconds);
    final next = steps[(index + direction).clamp(0, steps.length - 1)];
    setState(() => _seekStepSeconds = next);
    try {
      await ExoPlayerPreferencesService.setSeekStepSeconds(next);
    } catch (_) {}
  }

  Future<void> _selectAudio(OrvixExoTrack? track) async {
    _chosenAudio = track;
    await _controller?.selectAudioTrack(track);
    _savedAudioLanguage = track?.language;
    try {
      await ExoPlayerPreferencesService.setAudioLanguage(track?.language);
    } catch (_) {}
    _log.add('audio', {'mime': track?.mimeType ?? 'auto'});
    if (mounted) {
      _showNotice(track == null ? 'Audio: Automatic' : 'Audio: ${track.displayName}');
    }
  }

  Future<void> _setSpeed(double speed) async {
    _speed = speed;
    await _controller?.setSpeed(speed);
  }

  /// Switches between the Flutter texture and a native surface. The film
  /// reopens at the same position; the menu stays open.
  Future<void> _toggleDirectOutput() async {
    if (_reopening || !_started) return;
    setState(() => _directOutput = !_directOutput);
    _log.add('output', {'direct': _directOutput});
    try {
      await ExoPlayerPreferencesService.setDirectOutput(_directOutput);
    } catch (_) {}
    if (!mounted || _closing) return;
    await _reopen(message: 'Switching video output…');
  }

  Future<void> _startOver() async {
    _closePanel();
    await _controller?.seekTo(Duration.zero);
    if (mounted) _showNotice('Playing from the beginning');
  }

  Future<void> _copyReport() async {
    final diagnosis = _errorDiagnosis;
    final report = _log.report(
      _value,
      classified: diagnosis == null
          ? null
          : '${diagnosis.category.name}: ${diagnosis.title}',
    );
    try {
      await Clipboard.setData(ClipboardData(text: report));
      if (mounted) _showNotice('Playback report copied');
    } catch (_) {
      if (mounted) _showNotice('Could not copy the report');
    }
  }

  void _onBack() {
    if (_panel == _ExoPanel.onlineSubtitles ||
        _panel == _ExoPanel.translateOnline ||
        _panel == _ExoPanel.subtitleStyle) {
      _switchPanel(_ExoPanel.subtitles);
      return;
    }
    if (_panel == _ExoPanel.info && _error == null) {
      _switchPanel(_ExoPanel.settings);
      return;
    }
    if (_panel != _ExoPanel.none) {
      if (_error != null) {
        setState(() => _panel = _ExoPanel.none);
        _errorFocus.requestFocus();
        return;
      }
      _closePanel();
      return;
    }
    if (_tv && _started && _error == null) {
      // Back answers what is on screen first: the countdown, the controls,
      // a prompt. Only then does it leave the film.
      if (_nextCountdown > 0) {
        _dismissNextEpisode();
        return;
      }
      if (_controlsVisible && _value.state != OrvixExoState.ended) {
        _hideControls();
        return;
      }
      switch (_controlsVisible ? _ExoPrompt.none : _prompt) {
        case _ExoPrompt.nextEpisode:
          _dismissNextEpisode();
          return;
        case _ExoPrompt.skipSegment:
          setState(() => _skipDismissed = true);
          _syncPrompt();
          _surfaceFocus.requestFocus();
          return;
        case _ExoPrompt.none:
          break;
      }
    }
    unawaited(_close(failed: _error != null, error: _error));
  }

  /// Media keys work wherever focus is; DPAD keys only act on the video when
  /// no control has focus.
  KeyEventResult _onSurfaceKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      final key = event.logicalKey;
      if (_scrubTarget != null &&
          (key == LogicalKeyboardKey.arrowLeft ||
              key == LogicalKeyboardKey.arrowRight ||
              key == LogicalKeyboardKey.mediaRewind ||
              key == LogicalKeyboardKey.mediaFastForward)) {
        _commitScrub();
      }
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    // There is no film to control yet.
    if (_fullTranslation?.isVisible ?? false) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (_error == null && _panel == _ExoPanel.none) {
      if (key == LogicalKeyboardKey.mediaPlayPause) {
        if (event is KeyDownEvent) unawaited(_togglePlay());
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.mediaPlay) {
        if (event is KeyDownEvent) {
          if (_value.state == OrvixExoState.ended) {
            unawaited(_togglePlay());
          } else {
            unawaited(_controller?.play());
            _showControls();
          }
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.mediaPause) {
        if (event is KeyDownEvent) {
          unawaited(_controller?.pause());
          _showControls();
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.mediaRewind) {
        return _seekKey(event, forward: false);
      }
      if (key == LogicalKeyboardKey.mediaFastForward) {
        return _seekKey(event, forward: true);
      }
      if (key == LogicalKeyboardKey.contextMenu && _started) {
        if (event is KeyDownEvent) {
          _openPanel(_ExoPanel.settings, opener: _settingsFocus);
        }
        return KeyEventResult.handled;
      }
      if (_tv && _started && _onTvShortcut(event)) {
        return KeyEventResult.handled;
      }
    }
    if (_promptFocus.hasPrimaryFocus && !_controlsVisible) {
      return _onPromptKey(event);
    }
    // A real control owns focus: let Flutter's focus traversal and
    // ActivateAction handle DPAD and OK.
    if (!_surfaceFocus.hasPrimaryFocus) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.space) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      if (_controlsVisible) {
        unawaited(_togglePlay());
      } else {
        _showControls(focusPlay: true);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      return _seekKey(event, forward: false);
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      return _seekKey(event, forward: true);
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      _showControls(focusPlay: true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// OK belongs to the prompt itself. Every other key acts on the film, as
  /// if the prompt were not there.
  KeyEventResult _onPromptKey(KeyEvent event) {
    final key = event.logicalKey;
    final sideways = key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight;
    final upDown =
        key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown;
    if (!sideways && !upDown) return KeyEventResult.ignored;
    if (_value.state == OrvixExoState.ended) {
      if (event is KeyDownEvent) _dismissNextEpisode();
    } else if (sideways) {
      _surfaceFocus.requestFocus();
      return _seekKey(event, forward: key == LogicalKeyboardKey.arrowRight);
    } else {
      _showControls(focusPlay: true);
    }
    return KeyEventResult.handled;
  }

  /// Dedicated keys some TV remotes have. Returns whether [event] was one.
  bool _onTvShortcut(KeyEvent event) {
    final key = event.logicalKey;
    final VoidCallback action;
    if (key == LogicalKeyboardKey.closedCaptionToggle) {
      action = () => _openPanel(_ExoPanel.subtitles, opener: _subtitlesFocus);
    } else if (key == LogicalKeyboardKey.mediaAudioTrack) {
      action = () => _openPanel(_ExoPanel.audio, opener: _audioFocus);
    } else if (key == LogicalKeyboardKey.info) {
      action = () => _openPanel(_ExoPanel.info, opener: _settingsFocus);
    } else if (key == LogicalKeyboardKey.mediaTrackNext &&
        widget.nextEpisodeLabel != null) {
      action = () => unawaited(_close(playNext: true));
    } else if (key == LogicalKeyboardKey.mediaStop) {
      action = () => unawaited(_close());
    } else {
      return false;
    }
    if (event is KeyDownEvent) action();
    return true;
  }

  KeyEventResult _onTimelineKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      if (_scrubTarget != null) _commitScrub();
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      return _seekKey(event, forward: false);
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      return _seekKey(event, forward: true);
    }
    if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) {
      if (event is KeyDownEvent) unawaited(_togglePlay());
      return KeyEventResult.handled;
    }
    // TV: Back sits alone in the top-left corner, outside the timeline's
    // column, so directional search would land on the video surface.
    if (_tv && key == LogicalKeyboardKey.arrowUp) {
      if (event is KeyDownEvent) _backFocus.requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _persistProgress() async {
    final mediaState = widget.mediaState;
    final item = widget.item;
    if (mediaState == null || item == null || !_started) return;
    final value = _value;
    if (value.duration <= Duration.zero) return;
    try {
      await mediaState.saveProgress(
        item,
        episode: widget.episode,
        position: value.position,
        duration: value.duration,
      );
    } catch (_) {}
  }

  Future<void> _close({
    bool failed = false,
    bool switchToMpv = false,
    bool playNext = false,
    String? error,
  }) async {
    if (_closing) return;
    _closing = true;
    _fullTranslation?.cancel();
    // Before the pause below, so it is not read as the host pausing.
    _watchParty?.detach();
    _watchParty = null;
    _detachAiV2();
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    _slowTimer?.cancel();
    _autoSubtitleTimer?.cancel();
    _externalSubtitleTimer?.cancel();
    _attemptTimer?.cancel();
    _scrubTimer?.cancel();
    _nextTimer?.cancel();
    _p2pStartup?.stop();
    _log.add('close', {
      'started': _started,
      'failed': failed,
      'switchToMpv': switchToMpv,
    });

    final started = _started;
    await _persistProgress();
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onValue);
      try {
        await controller.pause();
      } catch (_) {}
      await controller.close();
    }
    // Restore the app's orientation and system bars before the next screen
    // (MPV or the title page) builds.
    await _orientation.exit();

    if (!mounted) return;
    Navigator.of(context).pop(
      AndroidExoPlayerResult(
        failed: failed,
        switchToMpv: switchToMpv,
        started: started,
        playNext: playNext,
        error: error,
      ),
    );
  }

  String _format(Duration value) {
    final total = value.inSeconds.clamp(0, 24 * 60 * 60);
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = total % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return hours > 0
        ? '${two(hours)}:${two(minutes)}:${two(seconds)}'
        : '${two(minutes)}:${two(seconds)}';
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_orientation.exit());
    _closing = true;
    _fullTranslation?.cancel();
    _watchParty?.detach();
    _watchParty = null;
    _detachAiV2();
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    _slowTimer?.cancel();
    _autoSubtitleTimer?.cancel();
    _noticeTimer?.cancel();
    _externalSubtitleTimer?.cancel();
    _attemptTimer?.cancel();
    _scrubTimer?.cancel();
    _nextTimer?.cancel();
    _p2pStartup?.stop();
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onValue);
      controller.dispose();
    }
    for (final node in [
      _surfaceFocus,
      _backFocus,
      _timelineFocus,
      _rewindFocus,
      _playFocus,
      _forwardFocus,
      _subtitlesFocus,
      _audioFocus,
      _speedFocus,
      _aspectFocus,
      _settingsFocus,
      _switchFocus,
      _panelFocus,
      _errorFocus,
      _promptFocus,
      _panelScope,
    ]) {
      node.dispose();
    }
    super.dispose();
  }

  // ----------------------------------------------------------------------- UI

  String get _loadingMessage {
    final stage = _value.startupStage;
    if (_localP2p) {
      if (_slowStartNotice) return 'Still connecting to peers…';
      return switch (stage) {
        ExoStartupStage.opening ||
        ExoStartupStage.connecting =>
          'Connecting to peers…',
        ExoStartupStage.receiving => 'Loading video…',
        ExoStartupStage.decoding ||
        ExoStartupStage.playing =>
          'Starting playback…',
      };
    }
    if (_slowStartNotice) {
      return stage == ExoStartupStage.connecting ||
              stage == ExoStartupStage.opening
          ? 'Still waiting for the source…'
          : 'Still loading…';
    }
    return switch (stage) {
      ExoStartupStage.opening ||
      ExoStartupStage.connecting =>
        'Connecting to the source…',
      ExoStartupStage.receiving => 'Loading video…',
      ExoStartupStage.decoding ||
      ExoStartupStage.playing =>
        'Starting playback…',
    };
  }

  String? get _loadingDetail {
    if (_slowStartNotice) {
      return _localP2p
          ? 'This torrent is starting slowly. Keep waiting, '
              'or go Back to choose another source.'
          : 'This source is slow to respond. Keep waiting, '
              'or go Back to choose another source.';
    }
    final bytes = _value.bytesLoaded;
    if (bytes > 0) {
      final mb = bytes / (1024 * 1024);
      return 'Received ${mb < 10 ? mb.toStringAsFixed(1) : mb.round()} MB';
    }
    return widget.episode == null ? null : widget.title;
  }

  @override
  Widget build(BuildContext context) {
    final value = _value;
    final showLoading = !_started && _error == null;
    final recovering = _recovering;
    final buffering = _started &&
        (value.buffering || recovering != null) &&
        _error == null;
    final prompt = _prompt;
    final slowBuffer = buffering &&
        _bufferingFor.elapsed >= AndroidExoPlayerScreen.slowBufferNoticeAfter;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        backgroundColor: _Chrome.background,
        body: Focus(
          autofocus: true,
          focusNode: _surfaceFocus,
          onKeyEvent: _onSurfaceKey,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (_panel != _ExoPanel.none) {
                _closePanel();
              } else if (_controlsVisible && _started) {
                _hideControls();
              } else {
                _showControls();
              }
            },
            onDoubleTapDown: (details) {
              if (!_started || _error != null) return;
              final width = MediaQuery.sizeOf(context).width;
              unawaited(_seekRelative(
                details.localPosition.dx < width / 2 ? -_seekStep : _seekStep,
              ));
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Colors.black),
                if (value.textureId != null) _video(value),
                // Never two sets of subtitles: once AI Sinhala V2 has a
                // transcript its layer replaces the player's own. Until then
                // that layer only shows its small status chip. Dual
                // subtitles are drawn by the V2 layer itself.
                if (!_aiV2Owns) _subtitleLayer(value),
                if (_aiV2 != null && _error == null) _aiV2Layer(),
                if (showLoading)
                  PlayerLoadingOverlay(
                    item: widget.item,
                    title: widget.title,
                    message: _loadingMessage,
                    detail: _loadingDetail,
                  ),
                // A stall shorter than this shows nothing, so a brief
                // rebuffer never flashes a spinner over the picture.
                if (buffering &&
                    _tv &&
                    (recovering != null ||
                        _bufferingFor.elapsed >=
                            const Duration(milliseconds: 400)))
                  _TvBufferingIndicator(
                    status: recovering != null
                        ? ExoBufferingStatus(
                            ExoBufferPhase.slowSource,
                            title: recovering,
                            detail: 'The film continues where it stopped.',
                          )
                        : exoBufferingStatus(
                            localP2p: _localP2p,
                            bufferingFor: _bufferingFor.elapsed,
                            bytesSinceStart:
                                value.bytesLoaded - _bufferStartBytes,
                          ),
                    lifted: _controlsVisible,
                  )
                else if (buffering && !_tv)
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: CircularProgressIndicator(
                            color: _Chrome.lime,
                            strokeWidth: 3,
                          ),
                        ),
                        if (slowBuffer || recovering != null) ...[
                          const SizedBox(height: 12),
                          _NoticeChip(
                            text: recovering != null
                                ? recovering
                                : _localP2p
                                ? 'Waiting for peers…'
                                : 'Buffering…',
                          ),
                        ],
                      ],
                    ),
                  ),
                if (_controlsVisible && _error == null && _started)
                  ExcludeFocus(
                    excluding: _panel != _ExoPanel.none,
                    child: _tv ? _tvControls(value) : _controls(value),
                  ),
                if (showLoading) _loadingBackButton(),
                if (_tv && prompt != _ExoPrompt.none)
                  _tvPrompt(prompt)
                else if (prompt == _ExoPrompt.skipSegment)
                  Positioned(
                    left: 28,
                    bottom: _controlsVisible ? 150 : 40,
                    child: _ExoButton(
                      icon: Icons.skip_next_rounded,
                      label: _activeSkipSegment!.label,
                      onPressed: _skipActiveSegment,
                      onFocusChange: _onControlFocus,
                    ),
                  ),
                if (_notice != null)
                  Positioned(
                    top: 28,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(child: _NoticeChip(text: _notice!)),
                    ),
                  ),
                if (_started && _error == null && _panel == _ExoPanel.none)
                  WatchPartyPlayerOverlay(controlsVisible: _controlsVisible),
                if (_error != null)
                  ExcludeFocus(
                    excluding: _panel != _ExoPanel.none,
                    child: _errorView(),
                  ),
                if (_panel != _ExoPanel.none) _panelView(),
                if (_fullTranslation case final hold? when hold.isVisible)
                  FullTranslationScreen(hold: hold, title: widget.title),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _onControlFocus(bool focused) {
    if (focused) {
      _hideTimer?.cancel();
      if (!_controlsVisible && mounted) {
        setState(() => _controlsVisible = true);
      }
      // A remote always has something focused: resting on a button must not
      // keep the controls over the film. Every move starts the wait again.
      if (_tv) _scheduleHide();
    } else {
      _scheduleHide();
    }
  }

  /// Width of the side menu; subtitles move out from under it on TV, so
  /// size, style and timing changes are visible while they are made.
  double _panelWidth(Size screen) => screen.width < 640
      ? screen.width
      : math.min(_tv ? 500.0 : 440.0, screen.width * (_tv ? .4 : .42));

  double get _subtitleRightInset => _tv && _panel != _ExoPanel.none
      ? _panelWidth(MediaQuery.sizeOf(context))
      : 0;

  double get _subtitleLift =>
      _controlsVisible && _started && _panel == _ExoPanel.none
          ? (_tv ? 210.0 : 132.0)
          : 0.0;

  /// AI Sinhala V2 in the user's own subtitle style.
  Widget _aiV2Layer() => Positioned.fill(
        right: _subtitleRightInset,
        child: _aiV2!.buildLayer(
          bottomPadding: _style.bottomOffset + _subtitleLift,
          topPadding: _style.bottomOffset + (_tv ? 24 : 12),
          horizontalPadding: _tv ? 64 : 24,
          alignment: switch (_style.alignment) {
            SubtitleAlignment.left => Alignment.centerLeft,
            SubtitleAlignment.center => Alignment.center,
            SubtitleAlignment.right => Alignment.centerRight,
          },
          textBuilder: (context, text, scale) => ExoSubtitleText(
            text: text,
            style: _style,
            scale: (_tv ? 1.0 : .82) * scale,
          ),
          // On TV the status sits below the clock while controls show.
          hudPadding: _tv
              ? EdgeInsets.only(
                  top: _controlsVisible && _panel == _ExoPanel.none ? 96 : 28,
                  right: 48,
                )
              : const EdgeInsets.only(top: 16, right: 16),
          hudFontSize: _tv ? 15 : 12,
        ),
      );

  Widget _tvPrompt(_ExoPrompt prompt) {
    final next = prompt == _ExoPrompt.nextEpisode;
    return Positioned(
      right: 48,
      bottom: _controlsVisible ? 236 : 48,
      child: _TvPrompt(
        focusNode: _promptFocus,
        icon: Icons.skip_next_rounded,
        label: !next
            ? _activeSkipSegment!.label
            : _nextCountdown > 0
                ? 'Next episode in $_nextCountdown'
                : 'Next episode',
        detail: next ? widget.nextEpisodeLabel : null,
        progress: _nextCountdown > 0
            ? 1 - _nextCountdown / AndroidExoPlayerScreen.nextEpisodeCountdown
            : null,
        onPressed: next
            ? () => unawaited(_close(playNext: true))
            : () => unawaited(_skipActiveSegment()),
      ),
    );
  }

  Widget _video(OrvixExoValue value) {
    final playerId = value.playerId;
    if (value.directOutput && playerId != null) {
      // The native surface is sized to the picture itself: it cannot be
      // scaled or rotated by Flutter the way a texture is.
      return LayoutBuilder(
        builder: (context, constraints) => ClipRect(
          child: Stack(
            children: [
              Positioned.fromRect(
                rect: exoVideoRect(
                  constraints.biggest,
                  _videoAspect,
                  _aspect,
                  zoom: _zoom,
                ),
                child: ExoDirectSurface(
                  key: ValueKey<int>(playerId),
                  playerId: playerId,
                ),
              ),
            ],
          ),
        ),
      );
    }
    Widget texture = Texture(textureId: value.textureId!);
    final quarterTurns = (value.rotation ~/ 90) % 4;
    if (quarterTurns != 0) {
      texture = RotatedBox(quarterTurns: quarterTurns, child: texture);
    }
    // Decoded size with the pixel aspect ratio already applied natively, so
    // anamorphic video keeps its real shape. Before the first frame the
    // picture is black anyway.
    var width = value.hasVideoSize ? value.videoWidth.toDouble() : 1920.0;
    var height = value.hasVideoSize ? value.videoHeight.toDouble() : 1080.0;
    if (quarterTurns.isOdd) {
      final swap = width;
      width = height;
      height = swap;
    }
    Widget picture = FittedBox(
      fit: _aspect.fit,
      child: SizedBox(width: width, height: height, child: texture),
    );
    if (_aspect == ExoAspectMode.zoom) {
      picture = Transform.scale(scale: _zoom, child: picture);
    }
    return ClipRect(child: SizedBox.expand(child: picture));
  }

  double get _videoAspect {
    final value = _value;
    if (!value.hasVideoSize) return 16 / 9;
    final quarterTurns = (value.rotation ~/ 90) % 4;
    return quarterTurns.isOdd
        ? value.videoHeight / value.videoWidth
        : value.videoWidth / value.videoHeight;
  }

  Widget _subtitleLayer(OrvixExoValue value) {
    final lines = _subtitleLines;
    final bitmaps = _subtitlesOff || _external != null
        ? const <OrvixExoBitmapCue>[]
        : value.bitmapCues;
    if (lines.isEmpty && bitmaps.isEmpty) return const SizedBox.shrink();
    final lift = _subtitleLift;
    final atTop = _external == null && value.cuesAtTop;
    final alignment = switch (_style.alignment) {
      SubtitleAlignment.left => Alignment.centerLeft,
      SubtitleAlignment.center => Alignment.center,
      SubtitleAlignment.right => Alignment.centerRight,
    };
    final side = _tv ? 64.0 : 24.0;
    return Positioned.fill(
      child: IgnorePointer(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final videoRect = exoVideoRect(
              constraints.biggest,
              _videoAspect,
              _aspect,
              zoom: _zoom,
            );
            return Stack(
              children: [
                for (final cue in bitmaps)
                  if (cue.width != null && cue.width! > 0)
                    Positioned(
                      left: videoRect.left +
                          videoRect.width * (cue.left ?? (1 - cue.width!) / 2),
                      top: videoRect.top +
                          videoRect.height * (cue.top ?? .8),
                      width: videoRect.width * cue.width!,
                      child: Image.memory(
                        cue.png,
                        gaplessPlayback: true,
                        fit: BoxFit.contain,
                      ),
                    ),
                if (lines.isNotEmpty)
                  Positioned(
                    left: side,
                    right: side + _subtitleRightInset,
                    top: atTop ? _style.bottomOffset + (_tv ? 24 : 12) : null,
                    bottom: atTop ? null : _style.bottomOffset + lift,
                    child: Align(
                      alignment: alignment,
                      child: ExoSubtitleText(
                        text: lines.join('\n'),
                        style: _style,
                        scale: _tv ? 1.0 : .82,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _loadingBackButton() => Positioned(
        top: 0,
        left: 0,
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.all(_tv ? 32 : 18),
            child: _ExoButton(
              focusNode: _backFocus,
              icon: Icons.arrow_back_rounded,
              semanticLabel: 'Back',
              onPressed: () => unawaited(_close()),
              onFocusChange: _onControlFocus,
            ),
          ),
        ),
      );

  Widget _controls(OrvixExoValue value) {
    final duration = value.duration;
    final position = _scrubTarget ?? value.position;
    final played = duration.inMilliseconds <= 0
        ? 0.0
        : (position.inMilliseconds / duration.inMilliseconds)
            .clamp(0.0, 1.0)
            .toDouble();
    final buffered = duration.inMilliseconds <= 0
        ? 0.0
        : (value.buffered.inMilliseconds / duration.inMilliseconds)
            .clamp(0.0, 1.0)
            .toDouble();
    final compact = MediaQuery.sizeOf(context).width < 640;
    final remaining = duration > position ? duration - position : Duration.zero;
    final subtitleLabel = _subtitlesOff ? 'Subtitles off' : 'Subtitles';
    final step = _seekStepSeconds;
    final horizontal = _tv ? 56.0 : (compact ? 14.0 : 36.0);

    final buttons = <Widget>[
      _ExoButton(
        focusNode: _rewindFocus,
        icon: _seekIcon(step, forward: false),
        semanticLabel: 'Back $step seconds',
        onPressed: () => unawaited(_seekRelative(-_seekStep)),
        onFocusChange: _onControlFocus,
      ),
      _ExoButton(
        focusNode: _playFocus,
        autofocus: _tv,
        icon: value.playing || value.playWhenReady
            ? Icons.pause_rounded
            : Icons.play_arrow_rounded,
        semanticLabel: value.playing || value.playWhenReady ? 'Pause' : 'Play',
        prominent: true,
        onPressed: () => unawaited(_togglePlay()),
        onFocusChange: _onControlFocus,
      ),
      _ExoButton(
        focusNode: _forwardFocus,
        icon: _seekIcon(step, forward: true),
        semanticLabel: 'Forward $step seconds',
        onPressed: () => unawaited(_seekRelative(_seekStep)),
        onFocusChange: _onControlFocus,
      ),
      _ExoButton(
        focusNode: _subtitlesFocus,
        icon: _subtitlesOff
            ? Icons.closed_caption_disabled_rounded
            : Icons.closed_caption_rounded,
        label: compact ? null : subtitleLabel,
        semanticLabel: 'Subtitles',
        onPressed: () =>
            _openPanel(_ExoPanel.subtitles, opener: _subtitlesFocus),
        onFocusChange: _onControlFocus,
      ),
      _ExoButton(
        focusNode: _audioFocus,
        icon: Icons.audiotrack_rounded,
        label: compact ? null : 'Audio',
        semanticLabel: 'Audio',
        onPressed: () => _openPanel(_ExoPanel.audio, opener: _audioFocus),
        onFocusChange: _onControlFocus,
      ),
      _ExoButton(
        focusNode: _speedFocus,
        icon: Icons.speed_rounded,
        label: compact ? null : '${_speedLabel(value.speed)}x',
        semanticLabel: 'Playback speed',
        onPressed: () => _openPanel(_ExoPanel.speed, opener: _speedFocus),
        onFocusChange: _onControlFocus,
      ),
      _ExoButton(
        focusNode: _aspectFocus,
        icon: Icons.aspect_ratio_rounded,
        label: _aspect.label,
        semanticLabel: 'Aspect ratio ${_aspect.label}',
        onPressed: _cycleAspect,
        onFocusChange: _onControlFocus,
      ),
      if (widget.nextEpisodeLabel != null)
        _ExoButton(
          icon: Icons.skip_next_rounded,
          label: compact ? null : 'Next',
          semanticLabel: 'Next episode',
          onPressed: () => unawaited(_close(playNext: true)),
          onFocusChange: _onControlFocus,
        ),
      _ExoButton(
        focusNode: _settingsFocus,
        icon: Icons.tune_rounded,
        label: compact ? null : 'Settings',
        semanticLabel: 'Player settings',
        onPressed: () =>
            _openPanel(_ExoPanel.settings, opener: _settingsFocus),
        onFocusChange: _onControlFocus,
      ),
      _ExoButton(
        focusNode: _switchFocus,
        icon: Icons.swap_horiz_rounded,
        label: compact ? null : 'MPV',
        semanticLabel: 'Switch to MPV',
        onPressed: () => unawaited(_close(switchToMpv: true)),
        onFocusChange: _onControlFocus,
      ),
    ];

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xD9050806),
            Color(0x00050806),
            Color(0x00050806),
            Color(0xF2050806),
          ],
          stops: [0, .22, .55, 1],
        ),
      ),
      child: SafeArea(
        child: FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  horizontal,
                  _tv ? 28 : 14,
                  horizontal,
                  0,
                ),
                child: Row(
                  children: [
                    _ExoButton(
                      focusNode: _backFocus,
                      icon: Icons.arrow_back_rounded,
                      semanticLabel: 'Back',
                      onPressed: () => unawaited(_close()),
                      onFocusChange: _onControlFocus,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: ExoPlayerColors.text,
                              fontSize: _tv ? 20 : 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (widget.nextEpisodeLabel != null)
                            Text(
                              'Next: ${widget.nextEpisodeLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: ExoPlayerColors.muted,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  horizontal,
                  0,
                  horizontal,
                  _tv ? 36 : (compact ? 14 : 26),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Text(
                          _format(position),
                          style: TextStyle(
                            color: _scrubTarget != null
                                ? _Chrome.lime
                                : ExoPlayerColors.text,
                            fontSize: _tv ? 14 : 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _Timeline(
                            focusNode: _timelineFocus,
                            played: played,
                            buffered: buffered,
                            onKeyEvent: _onTimelineKey,
                            onFocusChange: _onControlFocus,
                            onSeekFraction: duration > Duration.zero
                                ? (fraction) {
                                    unawaited(_controller?.seekTo(Duration(
                                      milliseconds:
                                          (duration.inMilliseconds * fraction)
                                              .round(),
                                    )));
                                    _showControls();
                                  }
                                : null,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Semantics(
                          label: 'Remaining ${_format(remaining)} of '
                              '${_format(duration)}',
                          child: ExcludeSemantics(
                            child: Text(
                              '-${_format(remaining)}',
                              style: TextStyle(
                                color: ExoPlayerColors.muted,
                                fontSize: _tv ? 14 : 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < buttons.length; i++) ...[
                            if (i > 0) SizedBox(width: compact ? 6 : 10),
                            buttons[i],
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Android TV controls: a compact title, a slim timeline, one strong
  /// Play/Pause between the skip buttons, and the tools as quiet labelled
  /// buttons. Settings and MPV show their label when focused. Same focus
  /// nodes, actions and semantics as the phone layout in [_controls].
  Widget _tvControls(OrvixExoValue value) {
    final duration = value.duration;
    final position = _scrubTarget ?? value.position;
    final played = duration.inMilliseconds <= 0
        ? 0.0
        : (position.inMilliseconds / duration.inMilliseconds)
            .clamp(0.0, 1.0)
            .toDouble();
    final buffered = duration.inMilliseconds <= 0
        ? 0.0
        : (value.buffered.inMilliseconds / duration.inMilliseconds)
            .clamp(0.0, 1.0)
            .toDouble();
    final remaining = duration > position ? duration - position : Duration.zero;
    final step = _seekStepSeconds;
    final ended = value.state == OrvixExoState.ended;
    final playing = !ended && (value.playing || value.playWhenReady);
    final speed = value.speed <= 0 ? 1.0 : value.speed;
    const timeStyle = TextStyle(
      color: TvColors.text,
      fontSize: 14,
      fontWeight: FontWeight.w600,
      fontFeatures: [FontFeature.tabularFigures()],
    );

    final tools = <Widget>[
      _ExoTvButton(
        focusNode: _subtitlesFocus,
        kind: _ExoTvButtonKind.tool,
        icon: _subtitlesOff
            ? Icons.closed_caption_disabled_rounded
            : Icons.closed_caption_rounded,
        label: _subtitlesOff ? 'Subtitles off' : 'Subtitles',
        semanticLabel: 'Subtitles',
        onPressed: () =>
            _openPanel(_ExoPanel.subtitles, opener: _subtitlesFocus),
        onFocusChange: _onControlFocus,
      ),
      _ExoTvButton(
        focusNode: _audioFocus,
        kind: _ExoTvButtonKind.tool,
        icon: Icons.graphic_eq_rounded,
        label: 'Audio',
        semanticLabel: 'Audio',
        onPressed: () => _openPanel(_ExoPanel.audio, opener: _audioFocus),
        onFocusChange: _onControlFocus,
      ),
      _ExoTvButton(
        focusNode: _speedFocus,
        kind: _ExoTvButtonKind.tool,
        icon: Icons.speed_rounded,
        label: '${_speedLabel(value.speed)}x',
        semanticLabel: 'Playback speed',
        onPressed: () => _openPanel(_ExoPanel.speed, opener: _speedFocus),
        onFocusChange: _onControlFocus,
      ),
      _ExoTvButton(
        focusNode: _aspectFocus,
        kind: _ExoTvButtonKind.tool,
        icon: Icons.aspect_ratio_rounded,
        label: _aspect.label,
        semanticLabel: 'Aspect ratio ${_aspect.label}',
        onPressed: _cycleAspect,
        onFocusChange: _onControlFocus,
      ),
      if (widget.nextEpisodeLabel != null)
        _ExoTvButton(
          kind: _ExoTvButtonKind.tool,
          icon: Icons.skip_next_rounded,
          label: 'Next episode',
          semanticLabel: 'Next episode',
          onPressed: () => unawaited(_close(playNext: true)),
          onFocusChange: _onControlFocus,
        ),
    ];

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xB3000000),
            Color(0x00000000),
            Color(0x00000000),
            Color(0x99000000),
            Color(0xF2000000),
          ],
          stops: [0, .2, .45, .7, 1],
        ),
      ),
      child: SafeArea(
        child: FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: Padding(
            // Inside the 5% overscan-safe area of a TV picture.
            padding: const EdgeInsets.fromLTRB(48, 28, 48, 30),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ExoTvButton(
                      focusNode: _backFocus,
                      kind: _ExoTvButtonKind.back,
                      icon: Icons.arrow_back_rounded,
                      semanticLabel: 'Back',
                      onPressed: () => unawaited(_close()),
                      onFocusChange: _onControlFocus,
                    ),
                    const Spacer(),
                    _TvClock(
                      remaining: duration > Duration.zero && !ended
                          ? remaining * (1 / speed)
                          : null,
                    ),
                  ],
                ),
                const Spacer(),
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: TvColors.text,
                    fontSize: 24,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.4,
                  ),
                ),
                // The scrub time bubble needs this space.
                Opacity(
                  opacity: _scrubTarget == null ? 1 : .15,
                  child: _tvMetadata(value),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      _format(position),
                      style: timeStyle.copyWith(
                        color: _scrubTarget != null
                            ? TvColors.primary
                            : TvColors.text,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: _Timeline(
                        focusNode: _timelineFocus,
                        played: played,
                        buffered: buffered,
                        bubble:
                            _scrubTarget == null ? null : _format(position),
                        onKeyEvent: _onTimelineKey,
                        onFocusChange: _onControlFocus,
                        onSeekFraction: duration > Duration.zero
                            ? (fraction) {
                                unawaited(_controller?.seekTo(Duration(
                                  milliseconds:
                                      (duration.inMilliseconds * fraction)
                                          .round(),
                                )));
                                _showControls();
                              }
                            : null,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Semantics(
                      label: 'Remaining ${_format(remaining)} of '
                          '${_format(duration)}',
                      child: ExcludeSemantics(
                        child: Text(
                          '-${_format(remaining)}',
                          style: timeStyle.copyWith(
                            color: TvColors.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _ExoTvButton(
                      focusNode: _rewindFocus,
                      kind: _ExoTvButtonKind.transport,
                      icon: _seekIcon(step, forward: false),
                      semanticLabel: 'Back $step seconds',
                      onPressed: () => unawaited(_seekRelative(-_seekStep)),
                      onFocusChange: _onControlFocus,
                    ),
                    const SizedBox(width: 8),
                    _ExoTvButton(
                      focusNode: _playFocus,
                      autofocus: true,
                      kind: _ExoTvButtonKind.primary,
                      icon: ended
                          ? Icons.replay_rounded
                          : playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                      semanticLabel: ended
                          ? 'Play again'
                          : playing
                              ? 'Pause'
                              : 'Play',
                      onPressed: () => unawaited(_togglePlay()),
                      onFocusChange: _onControlFocus,
                    ),
                    const SizedBox(width: 8),
                    _ExoTvButton(
                      focusNode: _forwardFocus,
                      kind: _ExoTvButtonKind.transport,
                      icon: _seekIcon(step, forward: true),
                      semanticLabel: 'Forward $step seconds',
                      onPressed: () => unawaited(_seekRelative(_seekStep)),
                      onFocusChange: _onControlFocus,
                    ),
                    Container(
                      width: 1,
                      height: 20,
                      margin: const EdgeInsets.only(left: 14, right: 10),
                      color: Colors.white.withValues(alpha: .16),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        // Room for a focused tool to grow.
                        padding: const EdgeInsets.all(4),
                        child: Row(
                          children: [
                            for (var i = 0; i < tools.length; i++) ...[
                              if (i > 0) const SizedBox(width: 4),
                              tools[i],
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _ExoTvButton(
                      focusNode: _settingsFocus,
                      kind: _ExoTvButtonKind.icon,
                      icon: Icons.tune_rounded,
                      label: 'Settings',
                      semanticLabel: 'Player settings',
                      onPressed: () =>
                          _openPanel(_ExoPanel.settings, opener: _settingsFocus),
                      onFocusChange: _onControlFocus,
                    ),
                    const SizedBox(width: 8),
                    _ExoTvButton(
                      focusNode: _switchFocus,
                      kind: _ExoTvButtonKind.icon,
                      icon: Icons.swap_horiz_rounded,
                      label: 'Switch to MPV',
                      semanticLabel: 'Switch to MPV',
                      onPressed: () => unawaited(_close(switchToMpv: true)),
                      onFocusChange: _onControlFocus,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// What the stream is, as the player reports it, then the episode and what
  /// comes next.
  Widget _tvMetadata(OrvixExoValue value) {
    final badges = exoStreamBadges(value);
    final episode = widget.episode?.title.trim() ?? '';
    final line = <String>[
      if (episode.isNotEmpty && !widget.title.contains(episode)) episode,
      if (widget.nextEpisodeLabel != null) 'Next: ${widget.nextEpisodeLabel}',
    ].join('  •  ');
    if (badges.isEmpty && line.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Row(
        children: [
          for (final badge in badges) ...[
            _TvBadge(badge),
            const SizedBox(width: 6),
          ],
          if (badges.isNotEmpty && line.isNotEmpty) const SizedBox(width: 6),
          Expanded(
            child: Text(
              line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xFFCCCCCC),
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static IconData _seekIcon(int seconds, {required bool forward}) =>
      switch ((seconds, forward)) {
        (5, false) => Icons.replay_5_rounded,
        (5, true) => Icons.forward_5_rounded,
        (10, false) => Icons.replay_10_rounded,
        (10, true) => Icons.forward_10_rounded,
        (30, false) => Icons.replay_30_rounded,
        (30, true) => Icons.forward_30_rounded,
        (_, false) => Icons.fast_rewind_rounded,
        (_, true) => Icons.fast_forward_rounded,
      };

  static String _speedLabel(double speed) {
    final fixed = speed.toStringAsFixed(2);
    return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  Widget _panelView() {
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 640;
    final width = _panelWidth(size);
    final (title, items) = switch (_panel) {
      _ExoPanel.subtitles => ('Subtitles', _subtitleItems()),
      _ExoPanel.onlineSubtitles => ('OpenSubtitles', _onlineItems()),
      _ExoPanel.translateOnline => (
          'Translate to Sinhala',
          _onlineItems(translate: true),
        ),
      _ExoPanel.subtitleStyle => ('Subtitle style', _styleItems()),
      _ExoPanel.audio => ('Audio', _audioItems()),
      _ExoPanel.speed => ('Playback speed', _speedItems()),
      _ExoPanel.settings => ('Player settings', _settingsItems()),
      _ExoPanel.info => ('Playback info', _infoItems()),
      _ExoPanel.none => ('', const <Widget>[]),
    };
    final panel = Container(
      width: width,
      height: narrow ? size.height * .78 : size.height,
      decoration: BoxDecoration(
        color: _Chrome.surface.withValues(alpha: _tv ? 1 : .97),
        border: _tv
            ? null
            : Border(
                left: narrow
                    ? BorderSide.none
                    : BorderSide(color: Colors.white.withValues(alpha: .08)),
                top: narrow
                    ? BorderSide(color: Colors.white.withValues(alpha: .08))
                    : BorderSide.none,
              ),
        borderRadius: narrow
            ? const BorderRadius.vertical(top: Radius.circular(20))
            : null,
      ),
      child: SafeArea(
        left: false,
        child: FocusScope(
          node: _panelScope,
          child: FocusTraversalGroup(
            policy: ReadingOrderTraversalPolicy(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(22, _tv ? 28 : 18, 22, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            color: _Chrome.text,
                            fontSize: _tv ? 18 : 19,
                            fontWeight: _tv ? FontWeight.w700 : FontWeight.w900,
                          ),
                        ),
                      ),
                      if (_tv)
                        const Text(
                          'Back to close',
                          style: TextStyle(
                            color: TvColors.textDim,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                    ],
                  ),
                ),
                if (_panel == _ExoPanel.subtitleStyle) _stylePreview(),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(12, 0, _tv ? 28 : 12, 18),
                    children: items,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _onBack,
        child: ColoredBox(
          // Lighter on TV, so subtitle changes can be judged on the film.
          color: Colors.black.withValues(alpha: _tv ? .18 : .35),
          child: Align(
            alignment:
                narrow ? Alignment.bottomCenter : Alignment.centerRight,
            child: GestureDetector(onTap: () {}, child: panel),
          ),
        ),
      ),
    );
  }

  Widget _stylePreview() => Container(
        margin: const EdgeInsets.fromLTRB(22, 0, 22, 10),
        height: 92,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: const LinearGradient(
            colors: [Color(0xFF2A3A4A), Color(0xFF6B7F5A), Color(0xFFD9C9A3)],
          ),
        ),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: ExcludeSemantics(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: ExoSubtitleText(
              text: 'Subtitles look like this\nඋපසිරැසි මෙලෙස පෙනේ',
              style: _style,
              scale: .8,
            ),
          ),
        ),
      );

  bool _allSubtitleTracks = false;
  static const _tvTrackLimit = 6;

  /// Files can carry dozens of subtitle tracks. On TV the useful ones come
  /// first and the rest wait behind one row, so timing and style stay a few
  /// presses away.
  List<OrvixExoTrack> _sortedTextTracks() {
    final tracks = _value.textTracks;
    if (!_tv || tracks.length <= _tvTrackLimit) return tracks;
    final wanted = OnlineSubtitleService.normalizeLanguage(
      _savedSubtitleLanguage ?? _preferredLanguage,
    );
    int rank(OrvixExoTrack track) {
      final language =
          OnlineSubtitleService.normalizeLanguage(track.language ?? '');
      if (track.selected) return 0;
      if (!track.supported) return 5;
      if (language == wanted) return 1;
      if (language == 'sin') return 2;
      if (language == 'eng') return 3;
      return 4;
    }

    final sorted = [
      for (var i = 0; i < tracks.length; i++) (rank(tracks[i]), i, tracks[i]),
    ]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    return [for (final entry in sorted) entry.$3];
  }

  List<Widget> _subtitleItems() {
    final allTracks = _sortedTextTracks();
    final hidden = _tv && !_allSubtitleTracks
        ? math.max(0, allTracks.length - _tvTrackLimit)
        : 0;
    final tracks = allTracks.take(allTracks.length - hidden).toList();
    final embeddedSelected =
        !_subtitlesOff && _external == null && _aiV2 == null;
    final imageSelected = embeddedSelected &&
        tracks.any((track) => track.selected && track.isBitmapSubtitle);
    return [
      _PanelTile(
        focusNode: _panelFocus,
        title: 'Off',
        selected: _subtitlesOff && _aiV2 == null,
        onPressed: () => unawaited(_subtitlesOffNow()),
      ),
      if (_aiV2Offered || _aiV2Switch) ...[
        _PanelTile(
          icon: Icons.translate_rounded,
          title: 'AI Sinhala',
          subtitle: _aiV2 == null
              ? 'Translated live from English'
              : [
                  aiSubtitleHudText(_aiV2!.controller.snapshot) ?? 'On',
                  if (_aiV2CanRetry) 'OK to try again',
                ].join(' • '),
          selected: _aiV2 != null,
          onPressed: () => unawaited(_selectAiV2()),
        ),
        _PanelTile(
          icon: Icons.playlist_add_check_rounded,
          title: 'AI Sinhala from another subtitle',
          subtitle: widget.item == null
              ? 'Needs title metadata'
              : 'Choose the English subtitle to translate',
          enabled: widget.item != null,
          onPressed: () => _switchPanel(_ExoPanel.translateOnline),
        ),
      ],
      if (tracks.isNotEmpty) const _PanelHeader('In this video'),
      for (final track in tracks)
        _PanelTile(
          title: track.displayName,
          subtitle: [
            if (track.codecName != null) track.codecName!,
            if (track.isBitmapSubtitle) 'Image subtitles',
            if (track.isAssSubtitle) 'Shown as plain text',
          ].join(' • ').let((text) => text.isEmpty ? null : text),
          selected: embeddedSelected && track.selected,
          enabled: track.supported,
          onPressed: () => unawaited(_selectEmbedded(track)),
        ),
      if (hidden > 0)
        _PanelTile(
          icon: Icons.expand_more_rounded,
          title: 'Show $hidden more',
          onPressed: () => setState(() => _allSubtitleTracks = true),
        ),
      if (_external != null) ...[
        const _PanelHeader('Loaded'),
        _PanelTile(
          title: _external!.label,
          selected: !_subtitlesOff,
          onPressed: () => unawaited(_applyExternal(_external!)),
        ),
      ],
      const _PanelHeader('More subtitles'),
      _PanelTile(
        icon: Icons.travel_explore_rounded,
        title: 'Search OpenSubtitles',
        subtitle: widget.item == null ? 'Needs title metadata' : null,
        enabled: widget.item != null,
        onPressed: () => _switchPanel(_ExoPanel.onlineSubtitles),
      ),
      if (!_tv)
        _PanelTile(
          icon: Icons.folder_open_rounded,
          title: 'Load subtitle file',
          subtitle: 'SRT, WebVTT, ASS/SSA',
          onPressed: () => unawaited(_loadSubtitleFile()),
        ),
      const _PanelHeader('Style and timing'),
      if (imageSelected)
        const _PanelNote(
          'This track is image subtitles (PGS/VobSub): Media3 draws them as '
          'pictures, so font, color and outline do not change them. Timing '
          'still works.',
        ),
      _AdjustTile(
        label: 'Size',
        value: _style.fontSize.round().toString(),
        onDecrease: () => unawaited(
          _updateStyle(_style.copyWith(fontSize: _style.fontSize - 2)),
        ),
        onIncrease: () => unawaited(
          _updateStyle(_style.copyWith(fontSize: _style.fontSize + 2)),
        ),
      ),
      _AdjustTile(
        label: 'Timing',
        value: _offsetLabel(_subtitleOffset),
        hint: 'Later is +, earlier is −',
        onDecrease: () => unawaited(
          _changeSubtitleOffset(const Duration(milliseconds: -250)),
        ),
        onIncrease: () => unawaited(
          _changeSubtitleOffset(const Duration(milliseconds: 250)),
        ),
      ),
      if (_subtitleOffset != Duration.zero)
        _PanelTile(
          icon: Icons.restart_alt_rounded,
          title: 'Reset timing',
          onPressed: () => unawaited(_changeSubtitleOffset(Duration.zero)),
        ),
      _PanelTile(
        icon: Icons.format_color_text_rounded,
        title: 'Subtitle style',
        subtitle: 'Font, color, outline, background, position',
        onPressed: () => _switchPanel(_ExoPanel.subtitleStyle),
      ),
    ];
  }

  static String _offsetLabel(Duration offset) {
    final seconds = offset.inMilliseconds / 1000;
    final text = seconds.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
    return seconds > 0 ? '+${text}s' : '${text}s';
  }

  static String _percent(double value) => '${(value * 100).round()}%';

  static T _cycle<T>(List<T> values, T current, int direction) {
    final index = values.indexOf(current);
    return values[(index + direction) % values.length];
  }

  int _cycleColor(int current, int direction) {
    final colors = [for (final (_, value) in subtitleColorChoices) value];
    final index = colors.indexWhere((c) => c & 0xFFFFFF == current & 0xFFFFFF);
    return colors[((index < 0 ? 0 : index) + direction) % colors.length];
  }

  List<Widget> _styleItems() {
    final s = _style;
    void update(ExoSubtitleStyle next) => unawaited(_updateStyle(next));
    final shadowEdge = s.edge == SubtitleEdgeStyle.dropShadow ||
        s.edge == SubtitleEdgeStyle.raised ||
        s.edge == SubtitleEdgeStyle.depressed;
    return [
      const _PanelHeader('Text'),
      _AdjustTile(
        focusNode: _panelFocus,
        label: 'Size',
        value: s.fontSize.round().toString(),
        onDecrease: () => update(s.copyWith(fontSize: s.fontSize - 2)),
        onIncrease: () => update(s.copyWith(fontSize: s.fontSize + 2)),
      ),
      _AdjustTile(
        label: 'Font',
        value: s.typeface.label,
        onDecrease: () => update(s.copyWith(
            typeface: _cycle(SubtitleTypeface.values, s.typeface, -1))),
        onIncrease: () => update(s.copyWith(
            typeface: _cycle(SubtitleTypeface.values, s.typeface, 1))),
      ),
      _AdjustTile(
        label: 'Weight',
        value: s.weight.label,
        onDecrease: () => update(
            s.copyWith(weight: _cycle(SubtitleWeight.values, s.weight, -1))),
        onIncrease: () => update(
            s.copyWith(weight: _cycle(SubtitleWeight.values, s.weight, 1))),
      ),
      _AdjustTile(
        label: 'Text color',
        value: subtitleColorName(s.textColor),
        swatch: Color(s.textColor),
        onDecrease: () =>
            update(s.copyWith(textColor: _cycleColor(s.textColor, -1))),
        onIncrease: () =>
            update(s.copyWith(textColor: _cycleColor(s.textColor, 1))),
      ),
      _AdjustTile(
        label: 'Text opacity',
        value: _percent(s.textOpacity),
        onDecrease: () =>
            update(s.copyWith(textOpacity: s.textOpacity - .1)),
        onIncrease: () =>
            update(s.copyWith(textOpacity: s.textOpacity + .1)),
      ),
      const _PanelHeader('Edge'),
      _AdjustTile(
        label: 'Edge style',
        value: s.edge.label,
        onDecrease: () => update(
            s.copyWith(edge: _cycle(SubtitleEdgeStyle.values, s.edge, -1))),
        onIncrease: () => update(
            s.copyWith(edge: _cycle(SubtitleEdgeStyle.values, s.edge, 1))),
      ),
      if (s.edge != SubtitleEdgeStyle.none)
        _AdjustTile(
          label: 'Edge color',
          value: subtitleColorName(s.edgeColor),
          swatch: Color(s.edgeColor),
          onDecrease: () =>
              update(s.copyWith(edgeColor: _cycleColor(s.edgeColor, -1))),
          onIncrease: () =>
              update(s.copyWith(edgeColor: _cycleColor(s.edgeColor, 1))),
        ),
      if (s.edge == SubtitleEdgeStyle.outline)
        _AdjustTile(
          label: 'Outline thickness',
          value: s.outlineWidth.toStringAsFixed(1),
          onDecrease: () =>
              update(s.copyWith(outlineWidth: s.outlineWidth - .5)),
          onIncrease: () =>
              update(s.copyWith(outlineWidth: s.outlineWidth + .5)),
        ),
      if (shadowEdge)
        _AdjustTile(
          label: 'Shadow intensity',
          value: _percent(s.shadowStrength),
          onDecrease: () =>
              update(s.copyWith(shadowStrength: s.shadowStrength - .1)),
          onIncrease: () =>
              update(s.copyWith(shadowStrength: s.shadowStrength + .1)),
        ),
      const _PanelHeader('Background'),
      _AdjustTile(
        label: 'Line background',
        value: s.background ? 'On' : 'Off',
        onDecrease: () => update(s.copyWith(background: !s.background)),
        onIncrease: () => update(s.copyWith(background: !s.background)),
      ),
      if (s.background) ...[
        _AdjustTile(
          label: 'Background color',
          value: subtitleColorName(s.backgroundColor),
          swatch: Color(s.backgroundColor),
          onDecrease: () => update(s.copyWith(
              backgroundColor: _cycleColor(s.backgroundColor, -1))),
          onIncrease: () => update(s.copyWith(
              backgroundColor: _cycleColor(s.backgroundColor, 1))),
        ),
        _AdjustTile(
          label: 'Background opacity',
          value: _percent(s.backgroundOpacity),
          onDecrease: () => update(
              s.copyWith(backgroundOpacity: s.backgroundOpacity - .1)),
          onIncrease: () => update(
              s.copyWith(backgroundOpacity: s.backgroundOpacity + .1)),
        ),
      ],
      _AdjustTile(
        label: 'Window opacity',
        value: _percent(s.windowOpacity),
        onDecrease: () =>
            update(s.copyWith(windowOpacity: s.windowOpacity - .1)),
        onIncrease: () =>
            update(s.copyWith(windowOpacity: s.windowOpacity + .1)),
      ),
      if (s.windowOpacity > 0)
        _AdjustTile(
          label: 'Window color',
          value: subtitleColorName(s.windowColor),
          swatch: Color(s.windowColor),
          onDecrease: () =>
              update(s.copyWith(windowColor: _cycleColor(s.windowColor, -1))),
          onIncrease: () =>
              update(s.copyWith(windowColor: _cycleColor(s.windowColor, 1))),
        ),
      const _PanelHeader('Layout'),
      _AdjustTile(
        label: 'Position',
        value: '${s.bottomOffset.round()}',
        hint: 'Distance from the bottom',
        onDecrease: () =>
            update(s.copyWith(bottomOffset: s.bottomOffset - 8)),
        onIncrease: () =>
            update(s.copyWith(bottomOffset: s.bottomOffset + 8)),
      ),
      _AdjustTile(
        label: 'Alignment',
        value: s.alignment.label,
        onDecrease: () => update(s.copyWith(
            alignment: _cycle(SubtitleAlignment.values, s.alignment, -1))),
        onIncrease: () => update(s.copyWith(
            alignment: _cycle(SubtitleAlignment.values, s.alignment, 1))),
      ),
      _AdjustTile(
        label: 'Line spacing',
        value: s.lineHeight.toStringAsFixed(1),
        onDecrease: () => update(s.copyWith(lineHeight: s.lineHeight - .1)),
        onIncrease: () => update(s.copyWith(lineHeight: s.lineHeight + .1)),
      ),
      const SizedBox(height: 6),
      _PanelTile(
        icon: Icons.restart_alt_rounded,
        title: 'Reset subtitle style',
        subtitle: 'Size, background and position reset for MPV too',
        onPressed: () => unawaited(_resetStyle()),
      ),
    ];
  }

  /// OpenSubtitles results. With [translate], English ones for AI Sinhala.
  List<Widget> _onlineItems({bool translate = false}) {
    return [
      if (translate)
        const _PanelNote(
          'Pick the English subtitle that matches your release. Orvix '
          'translates it while you watch.',
        ),
      FutureBuilder<List<OnlineSubtitleResult>>(
        future: _searchOnline(),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return Padding(
              padding: const EdgeInsets.all(28),
              child: Center(
                child: CircularProgressIndicator(color: _Chrome.lime),
              ),
            );
          }
          final results = [
            for (final result in snapshot.data ?? const <OnlineSubtitleResult>[])
              if (!translate ||
                  OnlineSubtitleService.normalizeLanguage(result.language) ==
                      'eng')
                result,
          ];
          final preferred =
              OnlineSubtitleService.normalizeLanguage(_preferredLanguage);
          results.sort((a, b) {
            final pa = a.language == preferred ? 0 : 1;
            final pb = b.language == preferred ? 0 : 1;
            if (pa != pb) return pa.compareTo(pb);
            return b.score.compareTo(a.score);
          });
          _ensurePanelFocus();
          if (results.isEmpty) {
            return _PanelTile(
              focusNode: _panelFocus,
              title: translate
                  ? 'No English subtitles found'
                  : 'No online subtitles found',
              subtitle: 'Try another source or load a file.',
              onPressed: () => _switchPanel(_ExoPanel.subtitles),
            );
          }
          return Column(
            children: [
              for (var i = 0; i < results.length && i < 60; i++)
                _PanelTile(
                  focusNode: i == 0 ? _panelFocus : null,
                  title: results[i].languageLabel,
                  subtitle: results[i].label,
                  enabled: !_loadingSubtitle,
                  onPressed: () => unawaited(
                    translate
                        ? _translateOnline(results[i])
                        : _loadOnline(results[i]),
                  ),
                ),
            ],
          );
        },
      ),
    ];
  }

  List<Widget> _audioItems() {
    final tracks = _value.audioTracks;
    if (tracks.isEmpty) {
      return [
        _PanelTile(
          focusNode: _panelFocus,
          title: 'Default audio',
          selected: true,
          onPressed: _closePanel,
        ),
      ];
    }
    return [
      _PanelTile(
        focusNode: _panelFocus,
        icon: Icons.language_rounded,
        title: 'Automatic',
        subtitle: 'Your language when available',
        onPressed: () {
          unawaited(_selectAudio(null));
          _closePanel();
        },
      ),
      for (var i = 0; i < tracks.length; i++)
        _PanelTile(
          title: tracks[i].displayName,
          subtitle: [
            if (tracks[i].codecName != null) tracks[i].codecName!,
            if (tracks[i].sampleRate != null)
              '${(tracks[i].sampleRate! / 1000).toStringAsFixed(1)} kHz',
          ].join(' • ').let((text) => text.isEmpty ? tracks[i].codecs : text),
          selected: tracks[i].selected,
          enabled: tracks[i].supported,
          onPressed: () {
            unawaited(_selectAudio(tracks[i]));
            _closePanel();
          },
        ),
      if (tracks.any((track) => !track.supported)) ...[
        const _PanelNote(
          'Some tracks use a format this device cannot play. MPV decodes '
          'them itself.',
        ),
        _PanelTile(
          icon: Icons.swap_horiz_rounded,
          title: 'Play with MPV',
          onPressed: () => unawaited(_close(switchToMpv: true)),
        ),
      ],
    ];
  }

  List<Widget> _speedItems() {
    const speeds = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    final current =
        speeds.indexWhere((speed) => (_value.speed - speed).abs() < .01);
    return [
      for (var i = 0; i < speeds.length; i++)
        _PanelTile(
          focusNode: i == (current < 0 ? 2 : current) ? _panelFocus : null,
          title: speeds[i] == 1.0 ? 'Normal' : '${_speedLabel(speeds[i])}x',
          selected: i == current,
          onPressed: () {
            unawaited(_setSpeed(speeds[i]));
            _closePanel();
          },
        ),
    ];
  }

  List<Widget> _settingsItems() {
    return [
      _AdjustTile(
        focusNode: _panelFocus,
        label: 'Picture',
        value: _aspect.label,
        hint: 'Fit shows everything, Fill crops to the screen',
        onDecrease: () => unawaited(
          _setAspect(_cycle(ExoAspectMode.values, _aspect, -1)),
        ),
        onIncrease: () => unawaited(
          _setAspect(_cycle(ExoAspectMode.values, _aspect, 1)),
        ),
      ),
      _AdjustTile(
        label: 'Zoom level',
        value: _percent(_zoom),
        hint: 'Used by Zoom',
        onDecrease: () => unawaited(_changeZoom(-.05)),
        onIncrease: () => unawaited(_changeZoom(.05)),
      ),
      _AdjustTile(
        label: 'Skip step',
        value: '${_seekStepSeconds}s',
        hint: 'Rewind, Forward and the remote\'s left/right',
        onDecrease: () => unawaited(_cycleSeekStep(-1)),
        onIncrease: () => unawaited(_cycleSeekStep(1)),
      ),
      _AdjustTile(
        label: 'Subtitle timing',
        value: _offsetLabel(_subtitleOffset),
        hint: 'Later is +, earlier is −',
        onDecrease: () => unawaited(
          _changeSubtitleOffset(const Duration(milliseconds: -250)),
        ),
        onIncrease: () => unawaited(
          _changeSubtitleOffset(const Duration(milliseconds: 250)),
        ),
      ),
      if (_tv) ...[
        const _PanelHeader('Video output'),
        _PanelTile(
          icon: Icons.hdr_on_rounded,
          title: _directOutput ? 'Direct' : 'Standard',
          subtitle: _directOutput
              ? 'HDR and Dolby Vision reach the TV. OK for Standard.'
              : 'Works everywhere, without HDR. OK for Direct.',
          onPressed: () => unawaited(_toggleDirectOutput()),
        ),
      ],
      const _PanelHeader('More'),
      if (_value.position > const Duration(seconds: 30))
        _PanelTile(
          icon: Icons.first_page_rounded,
          title: 'Start from the beginning',
          onPressed: () => unawaited(_startOver()),
        ),
      _PanelTile(
        icon: Icons.format_color_text_rounded,
        title: 'Subtitle style',
        onPressed: () => _switchPanel(_ExoPanel.subtitleStyle),
      ),
      _PanelTile(
        icon: _tv ? Icons.info_rounded : Icons.info_outline_rounded,
        title: 'Playback info',
        subtitle: 'Codecs, decoder, network and a copyable report',
        onPressed: () => _switchPanel(_ExoPanel.info),
      ),
      _PanelTile(
        icon: Icons.swap_horiz_rounded,
        title: 'Play with MPV',
        subtitle: 'Opens this source in the MPV player',
        onPressed: () => unawaited(_close(switchToMpv: true)),
      ),
    ];
  }

  List<Widget> _infoItems() {
    final value = _value;
    final video = value.videoTracks.where((t) => t.selected).firstOrNull;
    final audio = value.audioTracks.where((t) => t.selected).firstOrNull;
    final text = value.textTracks.where((t) => t.selected).firstOrNull;
    String mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    final rows = <(String, String)>[
      ('Engine', 'ExoPlayer (Media3)'),
      ('Source', exoMediaKind(widget.url)),
      ('Status', value.started ? value.state.name : value.startupStage.name),
      if (value.hasVideoSize)
        ('Picture', '${value.videoWidth}×${value.videoHeight} • ${_aspect.label}'),
      if (video != null)
        (
          'Video',
          [
            video.codecName ?? video.mimeType ?? '-',
            if (video.frameRate != null)
              '${video.frameRate!.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '')} fps',
            if (video.hdr != null && video.hdr != video.codecName) video.hdr!,
            if (video.support != null && video.support != 'handled')
              video.support!,
          ].join(' • ')
        ),
      if (_tv) ('Video output', value.directOutput ? 'Direct' : 'Standard'),
      if (value.videoDecoder != null) ('Video decoder', value.videoDecoder!),
      if (audio != null)
        ('Audio', audio.displayName + (audio.codecName == null ? '' : ' • ${audio.codecName}')),
      if (value.audioDecoder != null) ('Audio decoder', value.audioDecoder!),
      ('Subtitles', _aiV2Owns
          ? 'AI Sinhala'
          : _subtitlesOff
          ? 'Off'
          : _external?.label ?? text?.displayName ?? 'None'),
      if (_aiV2 != null)
        ..._aiV2!.controller.report.rows
      else if (_aiV2Switch)
        ('AI Sinhala', 'Off'),
      ('Subtitle tracks', exoSubtitleTrackSummary(value)),
      if (text != null && _external == null && !_subtitlesOff)
        ('Subtitle cues', exoSubtitleCueSummary(value, text)),
      ('Received', mb(value.bytesLoaded)),
      if (value.httpStatus != null) ('HTTP', '${value.httpStatus}'),
      if (value.firstFrame != null)
        ('First frame', '${(value.firstFrame!.inMilliseconds / 1000).toStringAsFixed(1)} s'),
      if (value.droppedFrames > 0) ('Dropped frames', '${value.droppedFrames}'),
      if (value.loadErrors > 0) ('Retried loads', '${value.loadErrors}'),
      if (value.error != null) ('Error', value.error!.code),
    ];
    return [
      _PanelTile(
        focusNode: _panelFocus,
        icon: Icons.copy_rounded,
        title: 'Copy playback report',
        subtitle: 'No links, hashes or account details',
        onPressed: () => unawaited(_copyReport()),
      ),
      const SizedBox(height: 8),
      for (final (label, text) in rows) _InfoRow(label: label, value: text),
    ];
  }

  Widget _errorView() {
    final diagnosis = _errorDiagnosis;
    final suggestMpv = diagnosis?.suggestMpv ?? true;
    final buttons = <Widget>[
      _ExoButton(
        focusNode: suggestMpv ? _errorFocus : null,
        icon: Icons.swap_horiz_rounded,
        label: 'Try MPV',
        semanticLabel: 'Try MPV',
        onPressed: () => unawaited(
          _close(failed: true, switchToMpv: true, error: _error),
        ),
        onFocusChange: _onControlFocus,
      ),
      _ExoButton(
        focusNode: suggestMpv ? null : _errorFocus,
        icon: Icons.refresh_rounded,
        label: 'Retry',
        semanticLabel: 'Retry in ExoPlayer',
        onPressed: () => unawaited(_retry()),
        onFocusChange: _onControlFocus,
      ),
      _ExoButton(
        icon: _tv ? Icons.info_rounded : Icons.info_outline_rounded,
        label: 'Details',
        semanticLabel: 'Playback details',
        onPressed: () => _openPanel(_ExoPanel.info),
        onFocusChange: _onControlFocus,
      ),
      _ExoButton(
        icon: Icons.arrow_back_rounded,
        label: 'Back',
        semanticLabel: 'Back',
        onPressed: () => unawaited(_close(failed: true, error: _error)),
        onFocusChange: _onControlFocus,
      ),
    ];
    return ColoredBox(
      color: _Chrome.background,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: FocusTraversalGroup(
              policy: ReadingOrderTraversalPolicy(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _tv ? Icons.error_rounded : Icons.error_outline_rounded,
                    color: _Chrome.lime,
                    size: 42,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Could not play this stream',
                    style: TextStyle(
                      color: _Chrome.text,
                      fontSize: 20,
                      fontWeight: _tv ? FontWeight.w700 : FontWeight.w800,
                    ),
                  ),
                  if (diagnosis != null &&
                      diagnosis.title != 'Could not play this stream') ...[
                    const SizedBox(height: 6),
                    Text(
                      diagnosis.title,
                      style: TextStyle(
                        color: _Chrome.lime,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _Chrome.muted,
                      fontSize: 14,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: buttons,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

extension _Let<T> on T {
  R let<R>(R Function(T value) transform) => transform(this);
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 128,
              child: Text(
                label,
                style: TextStyle(
                  color: _Chrome.muted,
                  fontSize: _Chrome.tv ? 13.5 : 12.5,
                  fontWeight: _Chrome.tv ? FontWeight.w500 : FontWeight.w700,
                ),
              ),
            ),
            Expanded(
              child: Text(
                value,
                style: TextStyle(
                  color: _Chrome.text,
                  fontSize: _Chrome.tv ? 13.5 : 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
}

class _NoticeChip extends StatelessWidget {
  const _NoticeChip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: _Chrome.card.withValues(alpha: .94),
          borderRadius:
              BorderRadius.circular(_Chrome.tv ? TvMetrics.controlRadius : 999),
          border: _Chrome.tv
              ? null
              : Border.all(
                  color: _Chrome.lime.withValues(alpha: .45),
                ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(
            text,
            style: TextStyle(
              color: _Chrome.text,
              fontSize: _Chrome.tv ? 14 : 13,
              fontWeight: _Chrome.tv ? FontWeight.w600 : FontWeight.w700,
            ),
          ),
        ),
      );
}

class _Timeline extends StatefulWidget {
  const _Timeline({
    required this.focusNode,
    required this.played,
    required this.buffered,
    required this.onKeyEvent,
    required this.onFocusChange,
    required this.onSeekFraction,
    this.bubble,
  });

  final FocusNode focusNode;

  /// The target time shown above the knob while scrubbing.
  final String? bubble;
  final double played;
  final double buffered;
  final FocusOnKeyEventCallback onKeyEvent;
  final ValueChanged<bool> onFocusChange;
  final ValueChanged<double>? onSeekFraction;

  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> {
  bool _focused = false;

  void _seekAt(Offset local, double width) {
    if (width <= 0) return;
    widget.onSeekFraction?.call((local.dx / width).clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final track = _Chrome.tv ? (_focused ? 6.0 : 4.0) : (_focused ? 7.0 : 5.0);
    final knob =
        _Chrome.tv ? (_focused ? 20.0 : 10.0) : (_focused ? 18.0 : 12.0);
    return Semantics(
      slider: true,
      label: 'Timeline',
      child: Focus(
        focusNode: widget.focusNode,
        onKeyEvent: widget.onKeyEvent,
        onFocusChange: (value) {
          setState(() => _focused = value);
          widget.onFocusChange(value);
        },
        child: LayoutBuilder(
          builder: (context, constraints) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) =>
                _seekAt(details.localPosition, constraints.maxWidth),
            onHorizontalDragUpdate: (details) =>
                _seekAt(details.localPosition, constraints.maxWidth),
            child: SizedBox(
              height: 28,
              child: Center(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      height: track,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .16),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                    FractionallySizedBox(
                      widthFactor: widget.buffered,
                      child: Container(
                        height: track,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .30),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    FractionallySizedBox(
                      widthFactor: widget.played,
                      child: Container(
                        height: track,
                        decoration: BoxDecoration(
                          color: _Chrome.lime,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    if (widget.bubble != null)
                      Positioned(
                        key: const ValueKey('exo-scrub-bubble'),
                        left: 0,
                        right: 0,
                        bottom: _Chrome.tv ? 23 : 18,
                        child: IgnorePointer(
                          child: Align(
                            alignment: Alignment(widget.played * 2 - 1, 0),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: _Chrome.tv
                                    ? TvColors.primary
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(
                                    _Chrome.tv ? TvMetrics.controlRadius : 9),
                              ),
                              child: ExcludeSemantics(
                                child: Text(
                                  widget.bubble!,
                                  style: TextStyle(
                                    color: _Chrome.onLime,
                                    fontSize: _Chrome.tv ? 15 : 17,
                                    fontWeight: _Chrome.tv
                                        ? FontWeight.w600
                                        : FontWeight.w800,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      left: 0,
                      right: 0,
                      // Room above and below the thin track for the TV knob.
                      top: _Chrome.tv ? -10 : 0,
                      bottom: _Chrome.tv ? -10 : 0,
                      child: Align(
                        alignment: Alignment(widget.played * 2 - 1, 0),
                        child: Container(
                          width: knob,
                          height: knob,
                          decoration: BoxDecoration(
                            color: _focused && !_Chrome.tv
                                ? ExoPlayerColors.lightLime
                                : _Chrome.lime,
                            shape: BoxShape.circle,
                            // On TV a black edge lifts the knob off the lime
                            // track; the fill stays the one accent.
                            border: _focused
                                ? _Chrome.tv
                                    ? Border.all(color: Colors.black, width: 3)
                                    : Border.all(color: Colors.white, width: 2)
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ExoButton extends StatefulWidget {
  const _ExoButton({
    required this.icon,
    required this.onPressed,
    required this.onFocusChange,
    this.focusNode,
    this.label,
    this.semanticLabel,
    this.prominent = false,
    this.autofocus = false,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final ValueChanged<bool> onFocusChange;
  final FocusNode? focusNode;
  final String? label;
  final String? semanticLabel;
  final bool prominent;
  final bool autofocus;

  @override
  State<_ExoButton> createState() => _ExoButtonState();
}

class _ExoButtonState extends State<_ExoButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final tv = PlatformProfile.isAndroidTv;
    final size = widget.prominent
        ? (tv ? 48.0 : 60.0)
        : (tv ? TvMetrics.buttonHeight : 46.0);
    final radius = BorderRadius.circular(tv
        ? TvMetrics.controlRadius
        : widget.prominent
            ? size / 2
            : 14);
    final foreground = _focused ? _Chrome.onLime : _Chrome.text;
    return Semantics(
      button: true,
      label: widget.semanticLabel ?? widget.label,
      child: AnimatedScale(
        scale: _focused && tv ? TvMetrics.focusScale : 1.0,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: _focused
                ? _Chrome.lime
                : widget.prominent
                    ? _Chrome.card.withValues(alpha: .92)
                    : _Chrome.card.withValues(alpha: tv ? .92 : .80),
            borderRadius: radius,
            border: tv
                ? null
                : Border.all(
                    color: _focused
                        ? ExoPlayerColors.lightLime
                        : Colors.white.withValues(alpha: .10),
                    width: _focused ? 2 : 1,
                  ),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              focusNode: widget.focusNode,
              autofocus: widget.autofocus,
              focusColor: Colors.transparent,
              hoverColor: _Chrome.lime.withValues(alpha: .06),
              splashColor: _Chrome.lime.withValues(alpha: .12),
              borderRadius: radius,
              onFocusChange: (value) {
                setState(() => _focused = value);
                widget.onFocusChange(value);
              },
              onTap: widget.onPressed,
              child: SizedBox(
                height: size,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.label == null ? 0 : (tv ? 16 : 14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: widget.label == null
                            ? size - 2
                            : (tv ? TvMetrics.buttonIcon : 24),
                        child: Icon(
                          widget.icon,
                          color: foreground,
                          size: widget.prominent
                              ? (tv ? 28 : 32)
                              : (tv ? TvMetrics.buttonIcon : 24),
                        ),
                      ),
                      if (widget.label != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          widget.label!,
                          style: TextStyle(
                            color: foreground,
                            fontSize: tv ? 15 : 13,
                            fontWeight: tv ? FontWeight.w600 : FontWeight.w800,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A short, non-focusable explanation inside a player menu.
class _PanelNote extends StatelessWidget {
  const _PanelNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
        child: Text(
          text,
          style: TextStyle(
            color: _Chrome.muted,
            fontSize: _Chrome.tv ? 13 : 12.5,
            height: 1.35,
          ),
        ),
      );
}

class _PanelHeader extends StatelessWidget {
  const _PanelHeader(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
        child: Text(
          text.toUpperCase(),
          style: TextStyle(
            color: _Chrome.tv ? TvColors.textDim : ExoPlayerColors.muted,
            fontSize: _Chrome.tv ? 13 : 11,
            letterSpacing: _Chrome.tv ? .8 : 1.1,
            fontWeight: _Chrome.tv ? FontWeight.w600 : FontWeight.w800,
          ),
        ),
      );
}

/// The corners of a focused or selected menu row.
BorderRadius get _panelRowRadius =>
    BorderRadius.circular(_Chrome.tv ? TvMetrics.controlRadius : 12);

class _PanelTile extends StatefulWidget {
  const _PanelTile({
    required this.title,
    required this.onPressed,
    this.subtitle,
    this.icon,
    this.selected = false,
    this.enabled = true,
    this.focusNode,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  State<_PanelTile> createState() => _PanelTileState();
}

class _PanelTileState extends State<_PanelTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    // TV: focus is a solid lime row with black text, selection lime text with
    // a check, as everywhere else in the TV app.
    final tvFocus = _focused && PlatformProfile.isAndroidTv;
    final color = tvFocus
        ? TvColors.onPrimary
        : widget.enabled
            ? (widget.selected || _focused
                ? _Chrome.lime
                : _Chrome.text)
            : _Chrome.muted;
    final radius = _panelRowRadius;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: _Chrome.tv ? 1 : 3),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        decoration: BoxDecoration(
          color: tvFocus
              ? TvColors.primary
              : _focused
                  ? _Chrome.lime.withValues(alpha: .14)
                  : widget.selected
                      ? _Chrome.card
                      : Colors.transparent,
          borderRadius: radius,
          border: Border.all(
            color: _focused && !tvFocus
                ? _Chrome.lime
                : Colors.transparent,
            width: 1.6,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            focusNode: widget.focusNode,
            canRequestFocus: widget.enabled,
            focusColor: Colors.transparent,
            borderRadius: radius,
            onFocusChange: (value) => setState(() => _focused = value),
            onTap: widget.enabled ? widget.onPressed : null,
            child: Container(
              constraints: BoxConstraints(
                minHeight: _Chrome.tv ? TvMetrics.controlHeight : 0,
              ),
              padding: _Chrome.tv
                  ? const EdgeInsets.symmetric(horizontal: 11, vertical: 6)
                  : const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(
                children: [
                  if (widget.icon != null) ...[
                    Icon(widget.icon,
                        color: color,
                        size: _Chrome.tv ? TvMetrics.controlIcon : 20),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: color,
                            fontSize: _Chrome.tv ? 14.5 : 14,
                            fontWeight:
                                _Chrome.tv ? FontWeight.w600 : FontWeight.w700,
                          ),
                        ),
                        if (widget.subtitle != null)
                          Text(
                            widget.subtitle!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: tvFocus
                                  ? const Color(0xB8000000)
                                  : _Chrome.muted,
                              fontSize: _Chrome.tv ? 13 : 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (widget.selected)
                    Icon(
                      Icons.check_rounded,
                      color: tvFocus
                          ? TvColors.onPrimary
                          : _Chrome.lime,
                      size: _Chrome.tv ? TvMetrics.controlIcon : 20,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One adjustable setting: a single focusable row. On a remote, Left and
/// Right change the value and OK steps it forward; on touch, the − and +
/// buttons do the same. Up/Down move between rows, so the row never traps
/// focus.
class _AdjustTile extends StatefulWidget {
  const _AdjustTile({
    required this.label,
    required this.value,
    required this.onDecrease,
    required this.onIncrease,
    this.hint,
    this.swatch,
    this.focusNode,
  });

  final String label;
  final String value;
  final String? hint;
  final Color? swatch;
  final VoidCallback onDecrease;
  final VoidCallback onIncrease;
  final FocusNode? focusNode;

  @override
  State<_AdjustTile> createState() => _AdjustTileState();
}

class _AdjustTileState extends State<_AdjustTile> {
  bool _focused = false;

  /// TV focus: a lime row with black content, as in [_PanelTileState].
  bool get _tvFocus => _focused && PlatformProfile.isAndroidTv;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      widget.onDecrease();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      widget.onIncrease();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.space)) {
      widget.onIncrease();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _step(IconData icon, String semantic, VoidCallback onPressed) =>
      Semantics(
        button: true,
        label: semantic,
        child: ExcludeFocus(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onPressed,
            child: SizedBox(
              width: _Chrome.tv ? 36 : 40,
              height: _Chrome.tv ? 32 : 40,
              child: Icon(
                icon,
                size: _Chrome.tv ? TvMetrics.controlIcon : 20,
                color: _tvFocus
                    ? TvColors.onPrimary
                    : _focused
                        ? _Chrome.lime
                        : _Chrome.text,
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: _Chrome.tv ? 1 : 3),
      child: Focus(
        focusNode: widget.focusNode,
        onKeyEvent: _onKey,
        onFocusChange: (value) => setState(() => _focused = value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          padding: _Chrome.tv
              ? const EdgeInsets.fromLTRB(11, 2, 2, 2)
              : const EdgeInsets.fromLTRB(12, 4, 4, 4),
          decoration: BoxDecoration(
            color: _tvFocus
                ? TvColors.primary
                : _focused
                    ? _Chrome.lime.withValues(alpha: .14)
                    : Colors.transparent,
            borderRadius: _panelRowRadius,
            border: Border.all(
              color: _focused && !_tvFocus
                  ? _Chrome.lime
                  : Colors.transparent,
              width: 1.6,
            ),
          ),
          child: Material(
            color: Colors.transparent,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.label,
                        style: TextStyle(
                          color: _tvFocus
                              ? TvColors.onPrimary
                              : _focused
                                  ? _Chrome.lime
                                  : _Chrome.text,
                          fontSize: _Chrome.tv ? 14.5 : 14,
                          fontWeight:
                              _Chrome.tv ? FontWeight.w600 : FontWeight.w700,
                        ),
                      ),
                      if (widget.hint != null)
                        Text(
                          widget.hint!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _tvFocus
                                ? const Color(0xB8000000)
                                : _Chrome.muted,
                            fontSize: _Chrome.tv ? 13 : 11.5,
                          ),
                        ),
                    ],
                  ),
                ),
                _step(Icons.remove_rounded, '${widget.label} down',
                    widget.onDecrease),
                if (widget.swatch != null)
                  Container(
                    width: 14,
                    height: 14,
                    margin: const EdgeInsets.only(left: 4),
                    decoration: BoxDecoration(
                      color: widget.swatch,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: .5),
                      ),
                    ),
                  ),
                SizedBox(
                  width: 92,
                  child: Text(
                    widget.value,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _tvFocus
                          ? TvColors.onPrimary
                          : _Chrome.lime,
                      fontSize: _Chrome.tv ? 14.5 : 14,
                      fontWeight:
                          _Chrome.tv ? FontWeight.w600 : FontWeight.w800,
                    ),
                  ),
                ),
                _step(Icons.add_rounded, '${widget.label} up',
                    widget.onIncrease),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _ExoTvButtonKind {
  /// Play/Pause: the one strong control, on a dark surface.
  primary,

  /// Back, alone in the upper corner: on a dark surface, because the picture
  /// is bright there.
  back,

  /// Skip back/forward.
  transport,

  /// A labelled tool (Subtitles, Audio, speed, picture, next episode).
  tool,

  /// An icon that shows its label while focused (Settings, MPV).
  icon,
}

/// Android TV player button: solid lime with black content under focus. At
/// rest only the icon and label, straight on the dark lower edge of the
/// picture, so the film stays free of boxes.
class _ExoTvButton extends StatefulWidget {
  const _ExoTvButton({
    required this.icon,
    required this.onPressed,
    required this.onFocusChange,
    required this.kind,
    this.focusNode,
    this.label,
    this.semanticLabel,
    this.autofocus = false,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final ValueChanged<bool> onFocusChange;
  final _ExoTvButtonKind kind;
  final FocusNode? focusNode;
  final String? label;
  final String? semanticLabel;
  final bool autofocus;

  @override
  State<_ExoTvButton> createState() => _ExoTvButtonState();
}

class _ExoTvButtonState extends State<_ExoTvButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final focused = _focused;
    final kind = widget.kind;
    final tool = kind == _ExoTvButtonKind.tool;
    final size = switch (kind) {
      _ExoTvButtonKind.primary => 48.0,
      _ExoTvButtonKind.transport => TvMetrics.buttonHeight,
      _ => TvMetrics.controlHeight,
    };
    final surface = kind == _ExoTvButtonKind.primary ||
        kind == _ExoTvButtonKind.back;
    final fill = focused
        ? TvColors.primary
        : surface
            ? TvColors.cardRaised.withValues(alpha: .86)
            : Colors.transparent;
    final foreground = focused ? TvColors.onPrimary : TvColors.text;
    final showLabel = widget.label != null && tool;
    // Icon buttons name themselves in a small label above while focused,
    // without changing width, so nothing next to them moves.
    final floatingLabel =
        widget.label != null && kind == _ExoTvButtonKind.icon && focused;
    final radius = BorderRadius.circular(kind == _ExoTvButtonKind.primary
        ? TvMetrics.radius
        : TvMetrics.controlRadius);
    final iconSize = switch (kind) {
      _ExoTvButtonKind.primary => 28.0,
      _ExoTvButtonKind.transport => 24.0,
      _ => TvMetrics.buttonIcon,
    };
    final button = Semantics(
      button: true,
      label: widget.semanticLabel ?? widget.label,
      child: AnimatedScale(
        scale: focused ? TvMetrics.focusScale : 1.0,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: radius,
            boxShadow: focused ? tvLift : null,
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              focusNode: widget.focusNode,
              autofocus: widget.autofocus,
              focusColor: Colors.transparent,
              hoverColor: Colors.white.withValues(alpha: .06),
              splashColor: Colors.white.withValues(alpha: .1),
              borderRadius: radius,
              onFocusChange: (value) {
                setState(() => _focused = value);
                widget.onFocusChange(value);
              },
              onTap: widget.onPressed,
              child: SizedBox(
                height: size,
                width: tool ? null : size,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: showLabel ? 12 : 0,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TvIcon(widget.icon, color: foreground, size: iconSize),
                      if (showLabel) ...[
                        const SizedBox(width: 7),
                        Text(
                          widget.label!,
                          maxLines: 1,
                          style: TvText.control.copyWith(color: foreground),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (kind != _ExoTvButtonKind.icon || widget.label == null) return button;
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        button,
        Positioned(
          bottom: size + 8,
          right: 0,
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: floatingLabel ? 1 : 0,
              duration: const Duration(milliseconds: 120),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: TvColors.cardRaised,
                  borderRadius:
                      BorderRadius.circular(TvMetrics.controlRadius),
                ),
                child: Text(
                  widget.label!,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    color: TvColors.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Short facts about the stream for the TV controls, from the tracks that
/// are really selected: "4K", "HDR10", "HEVC", "Atmos", "5.1".
List<String> exoStreamBadges(OrvixExoValue value) {
  final video = value.videoTracks.where((t) => t.selected).firstOrNull;
  final audio = value.audioTracks.where((t) => t.selected).firstOrNull;
  final width = video?.width ?? value.videoWidth;
  final height = video?.height ?? value.videoHeight;
  final codec = video?.codecName;
  return <String>[
    // Widescreen films are cropped in height, so either side decides.
    if (width >= 3000 || height >= 1700)
      '4K'
    else if (width >= 2200 || height >= 1300)
      '1440p'
    else if (width >= 1700 || height >= 900)
      '1080p'
    else if (width >= 1100 || height >= 650)
      '720p'
    else if (width > 0 && height > 0)
      'SD',
    if (video?.hdr != null) video!.hdr!,
    if (codec != null && codec != video?.hdr) codec,
    if (audio?.mimeType == 'audio/eac3-joc')
      'Atmos'
    else if ((audio?.channels ?? 0) >= 8)
      '7.1'
    else if ((audio?.channels ?? 0) >= 6)
      '5.1'
    else if (audio?.channels == 2)
      'Stereo',
  ];
}

class _TvBadge extends StatelessWidget {
  const _TvBadge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: const Color(0xB32A2A2A),
          borderRadius: BorderRadius.circular(TvMetrics.badgeRadius),
        ),
        child: Text(
          text,
          maxLines: 1,
          style: const TextStyle(
            color: Color(0xFFE2E2E2),
            fontSize: 13,
            height: 1.3,
            fontWeight: FontWeight.w600,
            letterSpacing: .2,
          ),
        ),
      );
}

/// Wall clock and when the film ends at the current speed. The controls
/// rebuild with every player report, so it needs no timer of its own.
class _TvClock extends StatelessWidget {
  const _TvClock({required this.remaining});

  final Duration? remaining;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    String time(DateTime at) =>
        MaterialLocalizations.of(context).formatTimeOfDay(
          TimeOfDay.fromDateTime(at),
          alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          time(now),
          style: const TextStyle(
            color: TvColors.text,
            fontSize: 18,
            height: 1.2,
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        if (remaining != null)
          Text(
            'Ends at ${time(now.add(remaining!))}',
            style: const TextStyle(
              color: Color(0xFFCCCCCC),
              fontSize: 13,
              height: 1.4,
              fontWeight: FontWeight.w500,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );
  }
}

/// Skip Intro and Next episode over the film on TV. One OK press acts on
/// it; a bar along its lower edge shows the countdown.
class _TvPrompt extends StatefulWidget {
  const _TvPrompt({
    required this.focusNode,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.detail,
    this.progress,
  });

  final FocusNode focusNode;
  final IconData icon;
  final String label;
  final String? detail;
  final double? progress;
  final VoidCallback onPressed;

  @override
  State<_TvPrompt> createState() => _TvPromptState();
}

class _TvPromptState extends State<_TvPrompt> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final foreground = _focused ? TvColors.onPrimary : TvColors.text;
    final radius = BorderRadius.circular(TvMetrics.controlRadius);
    return Semantics(
      button: true,
      label: widget.label,
      child: AnimatedScale(
        scale: _focused ? TvMetrics.focusScale : 1,
        duration: const Duration(milliseconds: 120),
        child: ClipRRect(
          borderRadius: radius,
          child: ColoredBox(
            color: _focused
                ? TvColors.primary
                : TvColors.cardRaised.withValues(alpha: .94),
            child: Stack(
              children: [
                if (widget.progress != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 3,
                    child: ColoredBox(
                      color: foreground.withValues(alpha: .2),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: AnimatedFractionallySizedBox(
                          duration: const Duration(seconds: 1),
                          widthFactor: widget.progress!.clamp(0.0, 1.0),
                          heightFactor: 1,
                          child: ColoredBox(
                            color: _focused
                                ? TvColors.onPrimary
                                : TvColors.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    focusNode: widget.focusNode,
                    focusColor: Colors.transparent,
                    borderRadius: radius,
                    onFocusChange: (value) => setState(() => _focused = value),
                    onTap: widget.onPressed,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 9, 18, 9),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(widget.icon,
                              color: foreground, size: TvMetrics.buttonIcon),
                          const SizedBox(width: 10),
                          ExcludeSemantics(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.label,
                                  style: TvText.button
                                      .copyWith(color: foreground),
                                ),
                                if (widget.detail != null)
                                  ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 340),
                                    child: Text(
                                      widget.detail!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: _focused
                                            ? const Color(0xB8000000)
                                            : TvColors.textMuted,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the TV buffering indicator says during mid-playback buffering.
enum ExoBufferPhase {
  /// A short stall: a small ring only.
  brief,

  /// Long buffering while data keeps arriving.
  receiving,

  /// Long buffering of a local torrent with no new data.
  waitingForPeers,

  /// Long buffering of a remote source with no new data.
  slowSource,
}

@immutable
class ExoBufferingStatus {
  const ExoBufferingStatus(this.phase, {this.title, this.detail});

  final ExoBufferPhase phase;
  final String? title;
  final String? detail;
}

/// Describes mid-playback buffering from what the player really reports:
/// how long it has lasted and how many bytes arrived since it began. There
/// is no deadline: a slow Free P2P torrent keeps waiting.
ExoBufferingStatus exoBufferingStatus({
  required bool localP2p,
  required Duration bufferingFor,
  required int bytesSinceStart,
}) {
  if (bufferingFor < AndroidExoPlayerScreen.slowBufferNoticeAfter) {
    return const ExoBufferingStatus(ExoBufferPhase.brief);
  }
  if (bytesSinceStart > 0) {
    final mb = bytesSinceStart / (1024 * 1024);
    final amount = mb < 1
        ? '${(bytesSinceStart / 1024).round()} KB'
        : mb < 10
            ? '${mb.toStringAsFixed(1)} MB'
            : '${mb.round()} MB';
    return ExoBufferingStatus(
      ExoBufferPhase.receiving,
      title: 'Buffering',
      detail: localP2p
          ? '$amount from peers so far'
          : '$amount received so far',
    );
  }
  return localP2p
      ? const ExoBufferingStatus(
          ExoBufferPhase.waitingForPeers,
          title: 'Waiting for peers…',
          detail: 'No new data yet. Orvix keeps waiting; Back picks another '
              'source.',
        )
      : const ExoBufferingStatus(
          ExoBufferPhase.slowSource,
          title: 'Buffering…',
          detail: 'The source is slow to send data.',
        );
}

/// Mid-playback buffering on TV: a small ring for a short stall, then a
/// compact dark panel that says what is happening. It never takes
/// focus and leaves the picture visible.
class _TvBufferingIndicator extends StatelessWidget {
  const _TvBufferingIndicator({required this.status, required this.lifted});

  final ExoBufferingStatus status;

  /// The controls are showing: sit above the bottom cluster.
  final bool lifted;

  @override
  Widget build(BuildContext context) {
    const ring = CircularProgressIndicator(
      strokeWidth: 2.5,
      color: TvColors.primary,
    );
    final Widget content;
    if (status.phase == ExoBufferPhase.brief) {
      content = Container(
        key: const ValueKey('exo-tv-buffering-ring'),
        width: 44,
        height: 44,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .45),
          shape: BoxShape.circle,
        ),
        child: ring,
      );
    } else {
      content = Container(
        key: const ValueKey('exo-tv-buffering-pill'),
        constraints: const BoxConstraints(maxWidth: 460),
        padding: const EdgeInsets.fromLTRB(14, 9, 18, 9),
        decoration: BoxDecoration(
          color: TvColors.surface.withValues(alpha: .88),
          borderRadius: BorderRadius.circular(TvMetrics.radius),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 20, height: 20, child: ring),
            const SizedBox(width: 14),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    status.title ?? '',
                    style: const TextStyle(
                      color: TvColors.text,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (status.detail != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      status.detail!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: TvColors.textMuted,
                        fontSize: 13,
                        height: 1.3,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }
    return IgnorePointer(
      child: ExcludeFocus(
        child: Semantics(
          liveRegion: true,
          label: status.title ?? 'Buffering',
          child: Align(
            alignment: lifted ? const Alignment(0, -.1) : Alignment.center,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}
