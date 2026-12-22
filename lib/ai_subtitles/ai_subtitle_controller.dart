import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../services/ai_translation_credentials_service.dart';
import 'acquire/media_context.dart';
import 'acquire/source_resolver.dart';
import 'acquire/sources/cache_source.dart';
import 'acquire/sources/transcript_source.dart';
import 'core/playback_clock.dart';
import 'core/source_identity.dart';
import 'core/subtitle_timeline.dart';
import 'parse/cue_normalizer.dart';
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
import 'translate/validation/error_taxonomy.dart';
import 'v2_engine_preferences.dart';

/// A provider ready to use, with what the session needs to know about it.
class ResolvedProvider {
  const ResolvedProvider({
    required this.provider,
    required this.config,
    this.storageBackend,
  });

  final SubtitleTranslationProvider provider;
  final ProviderConfig config;

  /// Where its key came from, when it needs one.
  final KeyStorageBackend? storageBackend;
}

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
  });

  final MediaContext media;

  /// The cache folder name of the title (see `titleKeyFor`).
  final String titleKey;

  /// The V2 store root, or null when there is none (no cache source).
  final Directory? storeRoot;

  /// The player's position, for progressive extraction.
  final Duration Function() playhead;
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
/// and the `SinhalaSubtitleLayer` shows [displayAt].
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
        _savedGeminiKey =
            savedGeminiKey ?? AiTranslationCredentialsService.geminiApiKey,
        _storeRoot = storeRoot ?? _defaultStoreRoot,
        metrics = metrics ?? AiSubtitleMetrics.disabled(),
        _timerFactory = timerFactory,
        _monotonicNow = monotonicNow {
    _resolver = providerResolver ?? _resolveFromSettings;
  }

  static Future<Directory?> _defaultStoreRoot() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/ai_subtitles/store');
  }

  final V2EnginePreferences _preferences;
  final KeyVault Function() _keyVault;
  final ProviderRegistry? _registry;
  final ManagedAuth? _managedAuth;

  /// The Gemini key saved for AI Sinhala before V2 had its own key slots.
  final Future<String?> Function() _savedGeminiKey;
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
  ProviderKind? _providerKind;
  KeyStorageBackend? _storageBackend;
  Duration _userOffset = Duration.zero;
  bool _disposed = false;
  bool _notifyScheduled = false;
  int _revision = 0;

  MediaContext? _media;
  SourceResolver? _sourceResolver;
  StreamSubscription<ResolverEvent>? _resolverSub;

  /// The stopped scheduler whose cues stay on screen while its replacement
  /// is set up, so an updated transcript never blanks the subtitles.
  TranslationScheduler? _retired;

  /// Counts acquisition stops, so one that is still starting notices.
  int _acquisitionGen = 0;

  /// Orvix Managed was unavailable in this session: its later transcripts
  /// start with the user's own key.
  bool _managedUnavailable = false;
  Future<void> _starting = Future<void>.value();
  Future<void> _settingsLoaded = Future<void>.value();
  Future<void> _applying = Future<void>.value();
  bool _bitmapTrackDetected = false;
  bool _acquisitionExhausted = false;
  final Map<String, String> _carried = <String, String>{};

  PlaybackClock? get clock => _clock;

  /// The running scheduler, for diagnostics; null without a transcript.
  TranslationScheduler? get scheduler => _scheduler;

  /// The running transcript race, for diagnostics; null without one.
  SourceResolver? get sourceResolver => _sourceResolver;

  /// The media of the current session, when the player gave one.
  MediaContext? get media => _media;

  int get sessionGen => _sessionGen;

  /// Whether this engine is drawing the subtitles: it has an English
  /// transcript and shows Sinhala, or English where Sinhala is missing.
  ///
  /// False while it still looks for a transcript, found none, or could not
  /// start its provider. The player keeps its own subtitles on screen then,
  /// so there is never a moment without any, and never two at once.
  bool get ownsSubtitles {
    if (_disposed) return false;
    return _displayed != null;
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

  AiSubtitleSessionSnapshot get snapshot {
    final scheduler = _scheduler;
    if (scheduler != null && !scheduler.isDisposed) {
      return scheduler.snapshot.copyWith(
        bitmapTrackDetected: _bitmapTrackDetected,
      );
    }
    return AiSubtitleSessionSnapshot(
      phase: _degradedReason != null && _phase != AiSubtitleSessionPhase.stopped
          ? AiSubtitleSessionPhase.degraded
          : _phase,
      degradedReason: _degradedReason,
      sessionGen: _sessionGen,
      activeProviderKind: _providerKind,
      activeStorageBackend: _storageBackend,
      bitmapTrackDetected: _bitmapTrackDetected,
      acquisitionExhausted: _acquisitionExhausted,
    );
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
  Future<void> startSession({
    required String mediaIdentity,
    TitleMetadata metadata = const TitleMetadata(),
    MediaContext? media,
  }) =>
      _starting = _startSession(
        mediaIdentity: mediaIdentity,
        metadata: metadata,
        media: media,
      );

  Future<void> _startSession({
    required String mediaIdentity,
    required TitleMetadata metadata,
    required MediaContext? media,
  }) async {
    if (_disposed) return;
    final gen = ++_sessionGen;
    await _stopAcquisition();
    await _stopScheduler();
    _mediaIdentity = mediaIdentity;
    _metadata = metadata;
    _media = media;
    _pendingTimeline = null;
    _pendingSource = null;
    _degradedReason = null;
    _providerKind = null;
    _storageBackend = null;
    _bitmapTrackDetected = false;
    _acquisitionExhausted = false;
    _managedUnavailable = false;
    _carried.clear();
    _phase = AiSubtitleSessionPhase.acquiring;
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
    final List<TranscriptSource> sources;
    try {
      sources = _transcriptSources!(AcquisitionRequest(
        media: media,
        titleKey: titleKeyFor(mediaIdentity),
        storeRoot: root,
        playhead: () => _clock?.position ?? media.initialPlayhead,
      ));
    } catch (_) {
      return;
    }
    final resolver = SourceResolver(
      sources: sources,
      config: resolverConfig,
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
        // One timeline at a time, in order; each waits for the settings.
        _applying = _applying.then((_) async {
          await _settingsLoaded;
          if (_disposed || gen != _sessionGen) return;
          await setTranscript(
            event.timeline,
            source: event.source,
            alignment: event.alignment,
            cacheTranscript: !event.isProgressive,
          );
        }).catchError((Object _) {});
      case BitmapOnlyDetected():
        _bitmapTrackDetected = true;
        _changed();
      case AcquisitionExhausted():
        _acquisitionExhausted = true;
        _changed();
    }
  }

  Future<void> _stopAcquisition() async {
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
  /// A later call (a timing upgrade from the source resolver) replaces the
  /// timeline; Sinhala already translated in this session is carried over
  /// by English text, so no line is translated twice. [cacheTranscript]
  /// false (a still-growing embedded track) skips the transcript cache.
  Future<void> setTranscript(
    SubtitleTimeline timeline, {
    required SourceIdentity source,
    AlignmentParams alignment = AlignmentParams.identity,
    bool cacheTranscript = true,
  }) async {
    if (_disposed) return;
    if (_phase == AiSubtitleSessionPhase.idle ||
        _phase == AiSubtitleSessionPhase.stopped) {
      return;
    }
    final gen = _sessionGen;
    _pendingTimeline = timeline;
    _pendingSource = source;
    final previous = _scheduler;
    if (previous != null && !previous.isDisposed) {
      _carried.addAll(previous.exportTranslations());
    }
    await _stopScheduler(keepShowing: true);
    if (_disposed || gen != _sessionGen) return;
    final clock = _clock;
    if (clock == null) return;
    metrics.mark(
      AiSubtitleMetricEvent.sourceResolved,
      sessionGen: gen,
      fields: <String, Object?>{
        'kind': source.kind,
        'trust': source.timingTrust,
        'cues': timeline.length,
      },
    );

    final ResolvedProvider resolved;
    try {
      resolved = await _resolver(_settings);
    } catch (error) {
      if (_disposed || gen != _sessionGen) return;
      _fail(_classifySetupError(error), gen);
      return;
    }
    if (_disposed || gen != _sessionGen) return;
    _providerKind = resolved.provider.descriptor.kind;
    _storageBackend = resolved.storageBackend;

    final journal = await _openStore(
      resolved.config,
      timeline,
      source,
      alignment: alignment,
      cacheTranscript: cacheTranscript,
    );
    if (_disposed || gen != _sessionGen) return;

    final scheduler = TranslationScheduler(
      clock: clock,
      timeline: timeline,
      provider: resolved.provider,
      governor: RateGovernor(
        limits: ProviderRegistry.limitsFor(resolved.config),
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
      ),
      metrics: metrics,
      sessionGen: gen,
      timingTrust: source.timingTrust,
      storageBackend: resolved.storageBackend,
      timerFactory: _timerFactory,
      monotonicNow: _monotonicNow,
      carriedTranslations: _carried,
    );
    _scheduler = scheduler;
    _retired = null;
    scheduler.addListener(_changed);
    scheduler.start();
    _changed();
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
    final scheduler = _displayed;
    if (_disposed || scheduler == null) return const <AiDisplayCue>[];
    return scheduler.cuesAt(position, offset: _userOffset);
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

  void _fail(ErrorClass reason, int gen) {
    _degradedReason = reason;
    _retired = null;
    metrics.mark(
      AiSubtitleMetricEvent.degraded,
      sessionGen: gen,
      fields: <String, Object?>{'reason': reason, 'stage': 'setup'},
    );
    _changed();
  }

  static ErrorClass _classifySetupError(Object error) {
    if (error is TranslationFailure) return error.error.errorClass;
    if (error is ProviderConfigException) return ErrorClass.config;
    return ErrorClass.config;
  }

  Future<TranslationJournal?> _openStore(
    ProviderConfig config,
    SubtitleTimeline timeline,
    SourceIdentity source, {
    AlignmentParams alignment = AlignmentParams.identity,
    bool cacheTranscript = true,
  }) async {
    final media = _mediaIdentity;
    if (media == null) return null;
    try {
      final root = await _storeRoot();
      if (root == null) return null;
      final titleKey = titleKeyFor(media);
      final index =
          await CacheIndex.open(root, budgetBytes: _settings.cacheBudgetBytes);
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
      if (cacheTranscript) {
        final media = _media;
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
      }
      await index.touch(titleKey);
      await index.enforceBudget(activeTitleKey: titleKey);
      return journal;
    } catch (_) {
      // The cache is an optimisation: translate from memory without it.
      return null;
    }
  }

  Future<ResolvedProvider> _resolveFromSettings(
    V2EngineSettings settings,
  ) async {
    final registry = _registry ?? ProviderRegistry();
    final ProviderConfig config;
    switch (settings.providerId) {
      case 'orvix':
        return _resolveManaged(registry);
      case 'gemini':
        final model = settings.model;
        config = model == null
            ? ProviderRegistry.gemini
            : ProviderRegistry.gemini.copyWith(model: model);
      case 'custom':
        final endpoint = settings.endpoint;
        if (endpoint == null) {
          throw const ProviderConfigException('no endpoint configured');
        }
        config = ProviderConfig(
          kind: ProviderKind.openAiCompatible,
          id: 'custom',
          model: settings.model ?? '',
          endpoint: endpoint,
          displayName: 'Custom endpoint',
          keySlot: 'provider.custom',
        );
      default:
        final preset = ProviderRegistry.preset(settings.providerId);
        if (preset == null) {
          throw const ProviderConfigException('unknown provider');
        }
        config = preset.toConfig(model: settings.model);
    }
    String? key;
    KeyStorageBackend? backend;
    final slot = config.keySlot;
    if (slot != null) {
      final vault = _keyVault();
      key = await vault.read(slot);
      backend = vault.backend;
      if (key == null && settings.providerId == 'gemini') {
        key = await _geminiKeyFromBefore();
      }
      if (key == null && config.id != 'custom') {
        throw const TranslationFailure(
          ClassifiedError(ErrorClass.auth, message: 'no key saved'),
        );
      }
      metrics.redactor.registerSecret(key);
    }
    final effective =
        key == null && config.id == 'custom' ? _withoutKeySlot(config) : config;
    return ResolvedProvider(
      provider: registry.create(effective, apiKey: key),
      config: effective,
      storageBackend: backend,
    );
  }

  /// Orvix Managed, backed by the user's own Gemini key when one is saved
  /// (see [KeyFallbackProvider]).
  Future<ResolvedProvider> _resolveManaged(ProviderRegistry registry) async {
    final managed = _managedAuth;
    final gen = _sessionGen;
    String? key;
    try {
      key = await _keyVault().read(ProviderRegistry.gemini.keySlot!);
    } catch (_) {
      key = null;
    }
    key ??= await _geminiKeyFromBefore();
    metrics.redactor.registerSecret(key);
    final own = key == null
        ? null
        : registry.create(ProviderRegistry.gemini, apiKey: key);
    if (managed == null) {
      if (own == null) {
        throw const ProviderConfigException('Orvix sign-in is not configured');
      }
      return ResolvedProvider(provider: own, config: ProviderRegistry.gemini);
    }
    final orvix = registry.create(
      ProviderRegistry.orvixManaged,
      managed: managed,
    );
    return ResolvedProvider(
      provider: own == null
          ? orvix
          : KeyFallbackProvider(
              primary: orvix,
              fallback: own,
              useFallback: _managedUnavailable,
              onFallback: () {
                if (gen == _sessionGen) _managedUnavailable = true;
              },
            ),
      config: ProviderRegistry.orvixManaged,
    );
  }

  Future<String?> _geminiKeyFromBefore() async {
    try {
      final key = (await _savedGeminiKey())?.trim();
      return key == null || key.isEmpty ? null : key;
    } catch (_) {
      return null;
    }
  }

  static ProviderConfig _withoutKeySlot(ProviderConfig config) =>
      ProviderConfig(
        kind: config.kind,
        id: config.id,
        model: config.model,
        endpoint: config.endpoint,
        displayName: config.displayName,
        extraHeaders: config.extraHeaders,
        requestsPerMinute: config.requestsPerMinute,
        tokensPerMinute: config.tokensPerMinute,
        maxConcurrency: config.maxConcurrency,
        temperature: config.temperature,
        supportsStreaming: config.supportsStreaming,
        supportsJsonSchema: config.supportsJsonSchema,
        isLocalExperimental: config.isLocalExperimental,
      );

  /// Coalesces change notifications into one per microtask turn; the layer
  /// picks the change up on its next frame.
  void _changed() {
    if (_disposed) return;
    _revision++;
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    scheduleMicrotask(() {
      _notifyScheduled = false;
      if (!_disposed) notifyListeners();
    });
  }
}
