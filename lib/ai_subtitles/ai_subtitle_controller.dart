import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'acquire/media_context.dart';
import 'acquire/source_resolver.dart';
import 'acquire/sources/cache_source.dart';
import 'acquire/sources/transcript_source.dart';
import 'core/playback_clock.dart';
import 'core/source_identity.dart';
import 'core/subtitle_timeline.dart';
import 'parse/cue_normalizer.dart';
import 'schedule/full_translation.dart';
import 'schedule/session_notice.dart';
import 'schedule/session_report.dart';
import 'schedule/session_state.dart';
import 'schedule/translation_scheduler.dart';
import 'secrets/key_vault.dart';
import 'store/cache_index.dart';
import 'store/source_cache.dart';
import 'store/store_files.dart';
import 'store/translation_journal.dart';
import 'translate/contract/prompt_builder.dart';
import 'translate/glossary.dart';
import 'translate/provider.dart';
import 'translate/provider_config.dart';
import 'translate/provider_registry.dart';
import 'translate/providers/key_fallback_provider.dart';
import 'translate/rate/rate_governor.dart';
import 'translate/settings_provider_resolver.dart';
import 'translate/validation/error_taxonomy.dart';
import 'v2_engine_preferences.dart';

export 'translate/settings_provider_resolver.dart' show ResolvedProvider;

/// Turns the user's settings into a provider. Throws a
/// [TranslationFailure] (for example `auth` when a key is missing) or a
/// [ProviderConfigException] when it cannot.
typedef ProviderResolver = Future<ResolvedProvider> Function(
  V2EngineSettings settings,
);

/// What a [TranscriptSourcesFactory] gets to build one session's sources.
class AcquisitionRequest {
  const AcquisitionRequest({
    required this.media,
    required this.titleKey,
    required this.storeRoot,
    required this.playhead,
    this.wantsWholeTrack,
  });

  final MediaContext media;

  /// The cache folder name of the title (see `titleKeyFor`).
  final String titleKey;

  /// The V2 store root, or null when there is none (no cache source).
  final Directory? storeRoot;

  /// The player's position, for progressive extraction.
  final Duration Function() playhead;

  /// See [EmbeddedProgressiveSource.wantsWholeTrack].
  final bool Function()? wantsWholeTrack;
}

/// Builds the transcript sources for one session (Phase 4).
typedef TranscriptSourcesFactory = List<TranscriptSource> Function(
  AcquisitionRequest request,
);

/// The V2 AI Sinhala engine's facade for a player screen.
///
/// The player attaches its [PlaybackClock] and starts a session per title or
/// episode. Given a [MediaContext] and a [TranscriptSourcesFactory], the
/// session races the transcript sources with a [SourceResolver] (while the
/// player is still opening) and feeds each resolved timeline to
/// [setTranscript]; a caller can also hand a transcript over directly.
/// The [TranslationScheduler] then fills in Sinhala ahead of the playhead
/// and the `SinhalaSubtitleLayer` shows [displayAt]. A transcript that grows
/// or gets better timing goes to the same scheduler, which loses nothing.
///
/// Everything is cancelled on [stop] and [dispose]; calls after either are
/// safe no-ops.
class AiSubtitleController extends ChangeNotifier {
  AiSubtitleController({
    V2EnginePreferences? preferences,
    KeyVault Function()? keyVault,
    ProviderRegistry? registry,
    ManagedAuth? managedAuth,
    Future<String?> Function()? savedGeminiKey,
    ProviderResolver? providerResolver,
    Future<Directory?> Function()? storeRoot,
    AiSubtitleMetrics? metrics,
    this.schedulerConfig = const SchedulerConfig(),
    SchedulerTimerFactory? timerFactory,
    Duration Function()? monotonicNow,
    TranscriptSourcesFactory? transcriptSources,
    this.resolverConfig = const SourceResolverConfig(),
    ResolverTimerFactory? resolverTimerFactory,
  })  : _preferences = preferences ?? V2EnginePreferences(),
        _transcriptSources = transcriptSources,
        _resolverTimerFactory = resolverTimerFactory,
        _keyVault = keyVault ?? KeyVault.new,
        _registry = registry,
        _managedAuth = managedAuth,
        _savedGeminiKey = savedGeminiKey,
        _storeRoot = storeRoot ?? _defaultStoreRoot,
        metrics = metrics ?? AiSubtitleMetrics.disabled(),
        _timerFactory = timerFactory,
        _monotonicNow = monotonicNow ?? debugMonotonicNow {
    _resolver = providerResolver ?? _resolveFromSettings;
  }

  /// The clock of every session, for widget tests: their timers run on a
  /// clock of their own, and a session has to go by the same one.
  @visibleForTesting
  static Duration Function()? debugMonotonicNow;

  static Future<Directory?> _defaultStoreRoot() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/ai_subtitles/store');
  }

  final V2EnginePreferences _preferences;
  final KeyVault Function() _keyVault;
  final ProviderRegistry? _registry;
  final ManagedAuth? _managedAuth;

  /// The Gemini key saved for AI Sinhala before V2 had its own key slots.
  final Future<String?> Function()? _savedGeminiKey;
  final Future<Directory?> Function() _storeRoot;
  final AiSubtitleMetrics metrics;
  final SchedulerConfig schedulerConfig;
  final SchedulerTimerFactory? _timerFactory;
  final Duration Function()? _monotonicNow;
  late final ProviderResolver _resolver;
  final TranscriptSourcesFactory? _transcriptSources;
  final SourceResolverConfig resolverConfig;
  final ResolverTimerFactory? _resolverTimerFactory;

  PlaybackClock? _clock;
  TranslationScheduler? _scheduler;
  V2EngineSettings _settings = const V2EngineSettings();
  String? _mediaIdentity;
  TitleMetadata _metadata = const TitleMetadata();
  SubtitleTimeline? _pendingTimeline;
  SourceIdentity? _pendingSource;
  int _sessionGen = 0;
  AiSubtitleSessionPhase _phase = AiSubtitleSessionPhase.idle;
  ErrorClass? _degradedReason;

  /// The session could not go on: for [_degradedReason] or, when that is
  /// null, because of an unexpected error.
  bool _failed = false;

  /// Why the session could not be set up, for [report].
  String? _setupProblem;
  ProviderKind? _providerKind;
  KeyStorageBackend? _storageBackend;
  Duration _userOffset = Duration.zero;
  bool _disposed = false;
  bool _notifyScheduled = false;
  int _revision = 0;

  /// How often a running session looks at the player by itself.
  static const Duration _beat = Duration(milliseconds: 500);

  /// A transcript that is still being read ends somewhere ahead. The player
  /// gets its own subtitles back this long before the film gets there, and
  /// keeps them until there is enough again to stay for a while: less when
  /// Sinhala is waiting to be shown.
  static const Duration _handBackAt = Duration(seconds: 1);
  static const Duration _takeOverAt = Duration(seconds: 10);
  static const Duration _takeOverWithSinhalaAt = Duration(seconds: 3);

  SchedulerTimer? _heartbeat;
  bool _reachesFarEnough = false;
  SessionNotice _notice = SessionNotice();

  MediaContext? _media;
  SourceResolver? _sourceResolver;
  StreamSubscription<ResolverEvent>? _resolverSub;

  /// The stopped scheduler whose cues stay on screen while its replacement
  /// is set up, so an updated transcript never blanks the subtitles.
  TranslationScheduler? _retired;

  /// Counts acquisition stops, so one that is still starting notices.
  int _acquisitionGen = 0;

  /// How Orvix Managed is doing in this session: once it was given up, later
  /// transcripts start with the user's own key.
  late ManagedSession _managed = ManagedSession(clock: _monotonicNow);
  Future<void> _starting = Future<void>.value();
  Future<void> _settingsLoaded = Future<void>.value();
  Future<void> _applying = Future<void>.value();
  bool _bitmapTrackDetected = false;
  bool _acquisitionExhausted = false;
  final Map<String, String> _carried = <String, String>{};

  /// How long the session waits for a better transcript than one whose
  /// timing is unknown, or whose rest may never come, before it translates
  /// that one in full.
  static const Duration _betterTranscriptWithin = Duration(seconds: 15);

  /// This session translates the whole title (see [startSession]).
  bool _wholeTitle = false;

  /// The video waits for that translation.
  bool _preparing = false;

  /// No transcript is to be had but the video's own track, and all of it is
  /// needed before the video starts.
  bool _readWholeTrack = false;

  /// No source is left that could bring the rest of the transcript.
  bool _restIsMissing = false;
  TranscriptResolved? _held;
  Duration? _heldSince;
  late final Duration Function() _now = _monotonicNow ?? _stopwatch();

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  PlaybackClock? get clock => _clock;

  /// The running scheduler, for diagnostics; null without a transcript.
  TranslationScheduler? get scheduler => _scheduler;

  /// The running transcript race, for diagnostics; null without one.
  SourceResolver? get sourceResolver => _sourceResolver;

  /// The media of the current session, when the player gave one.
  MediaContext? get media => _media;

  int get sessionGen => _sessionGen;

  /// Whether this engine is drawing the subtitles: it knows what is spoken
  /// at the playhead and shows it in Sinhala, or in English where Sinhala is
  /// missing.
  ///
  /// False while it still looks for a transcript, found none, could not
  /// start its provider, or has not read this part of the video yet. The
  /// player keeps its own subtitles on screen then, so there is never a
  /// moment without any, and never two at once.
  bool get ownsSubtitles {
    if (_disposed) return false;
    final displayed = _displayed;
    return displayed != null &&
        (displayed.timeline.isComplete || _reachesFarEnough);
  }

  /// What [displayAt] reads: the running scheduler or, while a replacement
  /// transcript is being set up, the one it replaces.
  TranslationScheduler? get _displayed {
    final scheduler = _scheduler;
    if (scheduler != null && !scheduler.isDisposed) return scheduler;
    return _retired;
  }

  bool get isDisposed => _disposed;

  /// Increases on every change the subtitle layer may need to show.
  int get revision => _revision;

  /// User sync: a positive offset shows Sinhala later, negative earlier.
  Duration get userOffset => _userOffset;

  /// Whether a small English line is shown under the Sinhala.
  bool get dualSubtitles => _settings.dualSubtitles;

  V2EngineSettings get settings => _settings;

  /// What the player says about AI Sinhala over the picture, or null for
  /// nothing, which it is for nearly all of a film (see [SessionNotice]).
  String? get notice => _disposed ? null : _notice.text;

  AiSubtitleSessionSnapshot get snapshot {
    final scheduler = _scheduler;
    if (scheduler != null && !scheduler.isDisposed) {
      return scheduler.snapshot.copyWith(
        bitmapTrackDetected: _bitmapTrackDetected,
      );
    }
    return AiSubtitleSessionSnapshot(
      phase: _failed && _phase != AiSubtitleSessionPhase.stopped
          ? AiSubtitleSessionPhase.degraded
          : _phase,
      degradedReason: _degradedReason,
      lacksSinhala: true,
      sessionGen: _sessionGen,
      activeProviderKind: _providerKind,
      activeStorageBackend: _storageBackend,
      bitmapTrackDetected: _bitmapTrackDetected,
      acquisitionExhausted: _acquisitionExhausted,
    );
  }

  /// What the session is doing, for the player's "Playback info".
  AiSubtitleReport get report => AiSubtitleReport(
        snapshot: snapshot,
        transcript: _pendingSource,
        transcriptIsWhole: _pendingTimeline?.isComplete ?? true,
        sources: _sourceResolver?.outcomes ?? const <String, String>{},
        translator: _scheduler?.provider.descriptor.displayName,
        translatorLeft: _managed.leftFor,
        problem: _scheduler?.lastError?.summary ?? _setupProblem,
      );

  /// Whether the video still waits for the whole title (see [startSession]).
  bool get isPreparing => _preparing && !_disposed;

  /// How far the translation of the whole title is, for a session that was
  /// started with `wholeTitleFirst`.
  FullTranslationProgress get fullTranslation {
    final scheduler = _scheduler;
    final state = snapshot;
    final reason = state.phase == AiSubtitleSessionPhase.degraded
        ? state.degradedReason
        : null;
    final nothingFound = _acquisitionExhausted && _pendingTimeline == null;
    if (scheduler == null || scheduler.isDisposed) {
      return FullTranslationProgress(
        providerKind: _providerKind ??
            (_settings.providerId == V2EnginePreferences.defaultProviderId
                ? ProviderKind.orvixManaged
                : null),
        problem: reason,
        isStopped: _failed || nothingFound,
        foundNoSubtitle: nothingFound && !_failed,
      );
    }
    final timeline = scheduler.timeline;
    final endsEarly = _restIsMissing && !timeline.isComplete;
    return FullTranslationProgress(
      isReading: !timeline.isComplete && !endsEarly,
      isDone: scheduler.isWholeTitleDone,
      translated: scheduler.translatedCueCount,
      total: scheduler.spokenCueCount,
      readShare: _readShare(timeline),
      provider: scheduler.provider.descriptor.displayName,
      providerKind: scheduler.provider.descriptor.kind,
      problem: reason,
      isStopped: switch (reason) {
        ErrorClass.auth || ErrorClass.dailyQuota || ErrorClass.config => true,
        _ => endsEarly && scheduler.isKnownPartDone,
      },
      endsEarly: endsEarly,
    );
  }

  double? _readShare(SubtitleTimeline timeline) {
    if (timeline.isComplete) return 1;
    final length = _sourceResolver?.embeddedDuration ?? _media?.mediaDuration;
    if (length == null || length <= Duration.zero) return null;
    return (timeline.readLength.inMicroseconds / length.inMicroseconds)
        .clamp(0.0, 1.0);
  }

  /// The video starts now, whether everything is translated or not. What is
  /// missing is translated while it plays.
  void endPreparation() {
    if (_disposed || !_preparing) return;
    _preparing = false;
    _readWholeTrack = false;
    _scheduler?.endPreparation();
    _releaseHeld();
    _changed();
  }

  /// Completes when every translated line is on disk.
  Future<void> flushTranslations() async {
    try {
      await _scheduler?.journal?.flush();
    } catch (_) {}
  }

  /// Uses [clock] for timing. A running transcript moves to the new clock.
  void attachClock(PlaybackClock clock) {
    if (_disposed || identical(_clock, clock)) return;
    _clock = clock;
    final timeline = _pendingTimeline;
    final source = _pendingSource;
    if (timeline != null &&
        source != null &&
        _phase != AiSubtitleSessionPhase.stopped &&
        _phase != AiSubtitleSessionPhase.idle) {
      unawaited(setTranscript(timeline, source: source));
    }
    _changed();
  }

  /// Starts a session for one title or episode. Anything from an earlier
  /// session is cancelled and its late results are dropped.
  ///
  /// With [media] (and a [TranscriptSourcesFactory]) the transcript race
  /// starts at once, alongside loading the settings and the player opening
  /// the video.
  ///
  /// With [wholeTitleFirst] the video waits for the translation of the whole
  /// title (see [fullTranslation]) until [endPreparation]. The video's own
  /// subtitle track is preferred then, and nothing is translated before it is
  /// clear which transcript it will be.
  Future<void> startSession({
    required String mediaIdentity,
    TitleMetadata metadata = const TitleMetadata(),
    MediaContext? media,
    bool wholeTitleFirst = false,
  }) =>
      _starting = _startSession(
        mediaIdentity: mediaIdentity,
        metadata: metadata,
        media: media,
        wholeTitleFirst: wholeTitleFirst,
      );

  Future<void> _startSession({
    required String mediaIdentity,
    required TitleMetadata metadata,
    required MediaContext? media,
    required bool wholeTitleFirst,
  }) async {
    if (_disposed) return;
    final gen = ++_sessionGen;
    // At once: the player looks at [isPreparing] right after this call.
    _wholeTitle = wholeTitleFirst;
    _preparing = wholeTitleFirst;
    _restIsMissing = false;
    await _stopAcquisition();
    await _stopScheduler();
    if (_disposed || gen != _sessionGen) return;
    _mediaIdentity = mediaIdentity;
    _metadata = metadata;
    _media = media;
    _pendingTimeline = null;
    _pendingSource = null;
    _degradedReason = null;
    _failed = false;
    _setupProblem = null;
    _providerKind = null;
    _storageBackend = null;
    _bitmapTrackDetected = false;
    _acquisitionExhausted = false;
    _readWholeTrack = false;
    _held = null;
    _managed = ManagedSession(clock: _monotonicNow);
    _carried.clear();
    _notice = SessionNotice();
    _phase = AiSubtitleSessionPhase.acquiring;
    _scheduleHeartbeat();
    metrics.mark(AiSubtitleMetricEvent.playStart, sessionGen: gen);
    _changed();
    final settingsLoaded = Completer<void>();
    _settingsLoaded = settingsLoaded.future;
    if (media != null && _transcriptSources != null) {
      unawaited(_startAcquisition(media, mediaIdentity, gen));
    }
    try {
      final settings = await _preferences.load();
      if (_disposed || gen != _sessionGen) return;
      _settings = settings;
      _changed();
    } finally {
      settingsLoaded.complete();
    }
  }

  Future<void> _startAcquisition(
    MediaContext media,
    String mediaIdentity,
    int gen,
  ) async {
    final acquisition = _acquisitionGen;
    Directory? root;
    try {
      root = await _storeRoot();
    } catch (_) {
      root = null;
    }
    if (_disposed || gen != _sessionGen || acquisition != _acquisitionGen) {
      return;
    }
    Duration playhead() => _clock?.position ?? media.initialPlayhead;
    final List<TranscriptSource> sources;
    try {
      sources = _transcriptSources!(AcquisitionRequest(
        media: media,
        titleKey: titleKeyFor(mediaIdentity),
        storeRoot: root,
        playhead: playhead,
        wantsWholeTrack: _wholeTitle ? () => _readWholeTrack : null,
      ));
    } catch (error) {
      _failUnexpectedly(error, gen);
      return;
    }
    final resolver = SourceResolver(
      sources: sources,
      config:
          _wholeTitle ? resolverConfig.withLead('embedded') : resolverConfig,
      playhead: playhead,
      timerFactory: _resolverTimerFactory,
      monotonicNow: _monotonicNow,
    );
    _sourceResolver = resolver;
    _resolverSub = resolver.events.listen((event) => _onResolverEvent(
          event,
          gen,
        ));
    resolver.start(media);
  }

  void _onResolverEvent(ResolverEvent event, int gen) {
    if (_disposed || gen != _sessionGen) return;
    switch (event) {
      case TranscriptResolved():
        _apply(event, gen);
      case BitmapOnlyDetected():
        _bitmapTrackDetected = true;
        _changed();
      case AcquisitionExhausted():
        _acquisitionExhausted = true;
        _changed();
    }
  }

  /// One timeline at a time, in order; each waits for the settings.
  void _apply(TranscriptResolved event, int gen, {bool isDecided = false}) {
    _applying = _applying.then((_) async {
      await _settingsLoaded;
      if (_disposed || gen != _sessionGen) return;
      _acquisitionExhausted = false;
      if (_wholeTitle && !isDecided && !_takesForWholeTitle(event)) return;
      await setTranscript(
        event.timeline,
        source: event.source,
        alignment: event.alignment,
      );
    }).catchError((Object error) {
      _failUnexpectedly(error, gen);
    });
  }

  /// Whether a session for the whole title goes on with [event]. Translating
  /// a transcript that is replaced a moment later would cost a film's worth
  /// of requests, so a doubtful one is held back for a while.
  bool _takesForWholeTitle(TranscriptResolved event) {
    final scheduler = _scheduler;
    if (scheduler != null && scheduler.isWholeTitleDone) {
      // It is finished. Better timing is welcome, other words are not.
      return scheduler.hasLinesOf(event.timeline);
    }
    final ownTrackIsComing = _sourceResolver?.isEmbeddedTrackComing ?? false;
    final take = !_preparing ||
        event.wasUsedForThisFile ||
        event.trust == TimingTrust.exact &&
            (!event.isProgressive || ownTrackIsComing || _readWholeTrack) ||
        event.trust == TimingTrust.aligned && !ownTrackIsComing;
    if (take) {
      _held = null;
      return true;
    }
    if (_held == null) _heldSince = _now();
    _held = event;
    return false;
  }

  /// Goes on with the transcript that was held back once nothing better can
  /// be expected.
  void _decideHeld() {
    final held = _held;
    if (held == null || !_preparing) return;
    final resolver = _sourceResolver;
    final waited = _now() - _heldSince!;
    if (waited < _betterTranscriptWithin &&
        (resolver?.isSearchingElsewhere ?? false)) {
      return;
    }
    if (held.isProgressive) _readWholeTrack = true;
    _releaseHeld();
  }

  /// Looks whether the rest of the transcript is still on its way. Returns
  /// whether that has changed.
  bool _lookForRest() {
    final scheduler = _scheduler;
    if (!_preparing || scheduler == null) return false;
    final isMissing = _held == null &&
        !scheduler.timeline.isComplete &&
        !(_sourceResolver?.isRestComing ?? true);
    scheduler.setRestIsComing(!isMissing);
    if (_restIsMissing == isMissing) return false;
    _restIsMissing = isMissing;
    return true;
  }

  void _releaseHeld() {
    final held = _held;
    _held = null;
    if (held != null) _apply(held, _sessionGen, isDecided: true);
  }

  Future<void> _stopAcquisition() async {
    _held = null;
    _acquisitionGen++;
    final sub = _resolverSub;
    final resolver = _sourceResolver;
    _resolverSub = null;
    _sourceResolver = null;
    await sub?.cancel();
    await resolver?.dispose();
  }

  /// Hands over the English transcript and starts translating it.
  ///
  /// A later call (more of an embedded track, or better timing from the
  /// source resolver) goes on with the new timeline. Nothing is translated
  /// twice and no running request is lost.
  Future<void> setTranscript(
    SubtitleTimeline timeline, {
    required SourceIdentity source,
    AlignmentParams alignment = AlignmentParams.identity,
  }) async {
    if (_disposed) return;
    if (_phase == AiSubtitleSessionPhase.idle ||
        _phase == AiSubtitleSessionPhase.stopped) {
      return;
    }
    final gen = _sessionGen;
    if (_pendingSource != source) {
      metrics.mark(
        AiSubtitleMetricEvent.sourceResolved,
        sessionGen: gen,
        fields: <String, Object?>{
          'kind': source.kind,
          'trust': source.timingTrust,
          'cues': timeline.length,
        },
      );
    }
    _pendingTimeline = timeline;
    _pendingSource = source;
    final clock = _clock;
    final running = _scheduler;
    if (running != null &&
        !running.isDisposed &&
        identical(running.clock, clock) &&
        running.promptBuilder.sourceLanguage == source.language) {
      running.updateTimeline(timeline, timingTrust: source.timingTrust);
      _look(Duration.zero);
      await _saveTranscript(timeline, source, alignment);
      return;
    }
    if (running != null && !running.isDisposed) {
      _carried.addAll(running.exportTranslations());
    }
    await _stopScheduler(keepShowing: true);
    if (_disposed || gen != _sessionGen) return;
    if (clock == null) return;

    final ResolvedProvider resolved;
    try {
      resolved = await _resolver(_settings);
    } catch (error) {
      if (_disposed || gen != _sessionGen) return;
      _fail(_classifySetupError(error), error, gen);
      return;
    }
    if (_disposed || gen != _sessionGen) return;
    _providerKind = resolved.provider.descriptor.kind;
    _storageBackend = resolved.storageBackend;

    final journal = await _openJournal(resolved.config);
    if (_disposed || gen != _sessionGen) return;

    final scheduler = TranslationScheduler(
      clock: clock,
      timeline: timeline,
      provider: resolved.provider,
      governor: RateGovernor(
        limits: ProviderRegistry.limitsFor(resolved.config),
        clock: _monotonicNow,
      ),
      journal: journal,
      glossary: Glossary(),
      promptBuilder: PromptBuilder(
        tone: _settings.tone,
        sourceLanguage: source.language,
      ),
      metadata: _metadata,
      config: schedulerConfig.copyWith(
        gatePolicy:
            _settings.hardGate ? StartGatePolicy.hard : StartGatePolicy.soft,
        // Orvix Managed counts lines per day, and titles that are given up
        // after a few minutes should not use them up. With an own key there
        // is less reason to wait.
        wholeTitleAfter: resolved.config.kind == ProviderKind.orvixManaged
            ? null
            : const Duration(minutes: 2),
        wholeTitle: _wholeTitle,
      ),
      metrics: metrics,
      sessionGen: gen,
      timingTrust: source.timingTrust,
      storageBackend: resolved.storageBackend,
      timerFactory: _timerFactory,
      monotonicNow: _monotonicNow,
      carriedTranslations: _carried,
      preparing: _preparing,
    );
    _scheduler = scheduler;
    _retired = null;
    scheduler.addListener(_changed);
    scheduler.start();
    _look(Duration.zero);
    _changed();
    await _saveTranscript(timeline, source, alignment);
  }

  /// Translates an English subtitle file the user picked. The transcript
  /// race stops, so a later result never replaces the user's choice.
  /// Returns false when [bytes] holds no readable lines.
  Future<bool> useChosenTranscript(
    List<int> bytes, {
    required String locator,
    String? label,
  }) async {
    final SubtitleTimeline timeline;
    try {
      timeline = SubtitleTimeline(CueNormalizer.fromBytes(bytes));
    } catch (_) {
      return false;
    }
    if (timeline.isEmpty) return false;
    try {
      await _starting;
    } catch (_) {}
    if (_disposed ||
        _phase == AiSubtitleSessionPhase.idle ||
        _phase == AiSubtitleSessionPhase.stopped) {
      return false;
    }
    final gen = _sessionGen;
    await _stopAcquisition();
    // A transcript that was already being applied finishes first.
    final applying = _applying.then((_) async {
      if (_disposed || gen != _sessionGen) return;
      _degradedReason = null;
      _failed = false;
      _setupProblem = null;
      _bitmapTrackDetected = false;
      _acquisitionExhausted = false;
      await setTranscript(
        timeline,
        source: SourceIdentity(kind: 'chosen', locator: locator, label: label),
      );
    });
    _applying = applying.catchError((Object _) {});
    await applying;
    return !_disposed && gen == _sessionGen;
  }

  /// Shifts every cue by [offset] (user sync).
  void setUserOffset(Duration offset) {
    if (_disposed || offset == _userOffset) return;
    _userOffset = offset;
    _changed();
  }

  /// What to show at [position], already shifted by [userOffset].
  List<AiDisplayCue> displayAt(Duration position) {
    if (!ownsSubtitles) return const <AiDisplayCue>[];
    return _displayed!.cuesAt(position, offset: _userOffset);
  }

  /// The D3 startup gate of the running transcript.
  Future<StartGateOutcome> startGate() {
    final scheduler = _scheduler;
    if (_disposed)
      return Future<StartGateOutcome>.value(StartGateOutcome.stopped);
    if (scheduler == null) {
      return Future<StartGateOutcome>.value(StartGateOutcome.timedOut);
    }
    return scheduler.startGate();
  }

  /// Stops the session: cancels requests and timers. Cached cues are kept
  /// on disk; nothing is shown until the next session.
  Future<void> stop() async {
    if (_disposed) return;
    _sessionGen++;
    _pendingTimeline = null;
    _pendingSource = null;
    _carried.clear();
    _phase = AiSubtitleSessionPhase.stopped;
    _heartbeat?.cancel();
    _heartbeat = null;
    await _stopAcquisition();
    await _stopScheduler();
    _changed();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _sessionGen++;
    _pendingTimeline = null;
    _pendingSource = null;
    _phase = AiSubtitleSessionPhase.stopped;
    _carried.clear();
    _heartbeat?.cancel();
    _heartbeat = null;
    unawaited(_stopAcquisition());
    final scheduler = _scheduler;
    _scheduler = null;
    _retired = null;
    if (scheduler != null) {
      scheduler.removeListener(_changed);
      unawaited(scheduler.dispose());
    }
    unawaited(metrics.flush());
    super.dispose();
  }

  Future<void> _stopScheduler({bool keepShowing = false}) async {
    final scheduler = _scheduler;
    _scheduler = null;
    if (!keepShowing) {
      _retired = null;
    } else if (scheduler != null) {
      _retired = scheduler;
    }
    if (scheduler == null) return;
    scheduler.removeListener(_changed);
    await scheduler.dispose();
  }

  void _fail(ErrorClass? reason, Object error, int gen) {
    _setupProblem = switch (error) {
      TranslationFailure(error: final classified) => classified.summary,
      ProviderConfigException(:final message) => message,
      _ => 'unexpected ${error.runtimeType}',
    };
    _degradedReason = reason;
    _failed = true;
    _retired = null;
    metrics.mark(
      AiSubtitleMetricEvent.degraded,
      sessionGen: gen,
      fields: <String, Object?>{
        'reason': reason ?? 'unexpected',
        'stage': 'setup',
      },
    );
    _changed();
  }

  /// Says so when something nobody expected ended the session. Without it
  /// the session would look like one that is still preparing.
  void _failUnexpectedly(Object error, int gen) {
    if (_disposed || gen != _sessionGen) return;
    unawaited(_stopScheduler().catchError((Object _) {}));
    _fail(null, error, gen);
  }

  static ErrorClass _classifySetupError(Object error) {
    if (error is TranslationFailure) return error.error.errorClass;
    if (error is ProviderConfigException) return ErrorClass.config;
    return ErrorClass.config;
  }

  /// The title's translation memory, or null when it cannot be opened: it
  /// is an optimisation, and lines are kept in this session without it.
  Future<TranslationJournal?> _openJournal(ProviderConfig config) async {
    final media = _mediaIdentity;
    if (media == null) return null;
    try {
      final root = await _storeRoot();
      if (root == null) return null;
      final titleKey = titleKeyFor(media);
      final journal = await TranslationJournal.open(
        root: root,
        titleKey: titleKey,
        target: 'si',
        providerModelHash: TranslationJournal.providerModelHash(
          config.id,
          config.model,
        ),
        promptVersion: kPromptVersion,
        includeOlderVersions: true,
      );
      await _noteUse(root, titleKey);
      return journal;
    } catch (_) {
      return null;
    }
  }

  /// Keeps the English lines for the next time this title is played, once
  /// they are complete.
  Future<void> _saveTranscript(
    SubtitleTimeline timeline,
    SourceIdentity source,
    AlignmentParams alignment,
  ) async {
    final identity = _mediaIdentity;
    if (identity == null || !timeline.isComplete) return;
    final media = _media;
    try {
      final root = await _storeRoot();
      if (root == null) return;
      final titleKey = titleKeyFor(identity);
      await SourceCache(root).save(
        titleKey,
        SourceCacheEntry(
          transcriptId: source.transcriptId(timeline.cues),
          cues: timeline.cues,
          timingTrust: source.timingTrust,
          alignment: alignment,
          sourceKind: source.kind,
          // Ties exact/aligned timing to this file (see CacheSource).
          sourceLocator: media == null ? null : CacheSource.fileTag(media),
          language: source.language,
        ),
      );
      await _noteUse(root, titleKey);
    } catch (_) {}
  }

  Future<void> _noteUse(Directory root, String titleKey) async {
    final index =
        await CacheIndex.open(root, budgetBytes: _settings.cacheBudgetBytes);
    await index.touch(titleKey);
    await index.enforceBudget(activeTitleKey: titleKey);
  }

  Future<ResolvedProvider> _resolveFromSettings(V2EngineSettings settings) =>
      SettingsProviderResolver(
        keyVault: _keyVault,
        savedGeminiKey: _savedGeminiKey,
        registry: _registry,
        managedAuth: _managedAuth,
        onSecret: metrics.redactor.registerSecret,
      ).resolve(settings, managedSession: _managed);

  void _scheduleHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = (_timerFactory ?? dartSchedulerTimer)(_beat, () {
      _heartbeat = null;
      if (_disposed) return;
      _decideHeld();
      final restChanged = _lookForRest();
      if (_look(_clock?.playing ?? false ? _beat : Duration.zero) ||
          restChanged) {
        _changed();
      }
      _scheduleHeartbeat();
    });
  }

  /// Compares what is known with where the player is, after [watched] more
  /// playing time. Returns whether anything on screen changes with it.
  bool _look(Duration watched) {
    final owned = ownsSubtitles;
    final state = snapshot;
    final clock = _clock;
    final timeline = _displayed?.timeline;
    if (clock == null || timeline == null) {
      _reachesFarEnough = false;
    } else {
      final at = clock.position - _userOffset;
      final until = timeline.knownUntil(at.isNegative ? Duration.zero : at);
      final enough = _reachesFarEnough
          ? _handBackAt
          : (state.lacksSinhala ? _takeOverAt : _takeOverWithSinhalaAt);
      _reachesFarEnough = until == null || until - at > enough;
    }
    final said = _notice.update(state, watched);
    return said || owned != ownsSubtitles;
  }

  /// Coalesces change notifications into one per microtask turn; the layer
  /// picks the change up on its next frame.
  void _changed() {
    if (_disposed) return;
    _revision++;
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    scheduleMicrotask(() {
      _notifyScheduled = false;
      if (_disposed) return;
      _look(Duration.zero);
      notifyListeners();
    });
  }
}
