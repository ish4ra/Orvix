import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'core/playback_clock.dart';
import 'core/source_identity.dart';
import 'core/subtitle_timeline.dart';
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

/// The V2 AI Sinhala engine's facade for a player screen.
///
/// The player attaches its [PlaybackClock], starts a session per title or
/// episode and, once an English transcript is known, hands it over with
/// [setTranscript] (Phase 4's source resolver calls the same entry point).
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
    ProviderResolver? providerResolver,
    Future<Directory?> Function()? storeRoot,
    AiSubtitleMetrics? metrics,
    this.schedulerConfig = const SchedulerConfig(),
    SchedulerTimerFactory? timerFactory,
    Duration Function()? monotonicNow,
  })  : _preferences = preferences ?? V2EnginePreferences(),
        _keyVault = keyVault ?? KeyVault.new,
        _registry = registry,
        _managedAuth = managedAuth,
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
  final Future<Directory?> Function() _storeRoot;
  final AiSubtitleMetrics metrics;
  final SchedulerConfig schedulerConfig;
  final SchedulerTimerFactory? _timerFactory;
  final Duration Function()? _monotonicNow;
  late final ProviderResolver _resolver;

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

  PlaybackClock? get clock => _clock;

  /// The running scheduler, for diagnostics; null without a transcript.
  TranslationScheduler? get scheduler => _scheduler;

  int get sessionGen => _sessionGen;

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
    if (scheduler != null && !scheduler.isDisposed) return scheduler.snapshot;
    return AiSubtitleSessionSnapshot(
      phase: _degradedReason != null && _phase != AiSubtitleSessionPhase.stopped
          ? AiSubtitleSessionPhase.degraded
          : _phase,
      degradedReason: _degradedReason,
      sessionGen: _sessionGen,
      activeProviderKind: _providerKind,
      activeStorageBackend: _storageBackend,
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
  Future<void> startSession({
    required String mediaIdentity,
    TitleMetadata metadata = const TitleMetadata(),
  }) async {
    if (_disposed) return;
    final gen = ++_sessionGen;
    await _stopScheduler();
    _mediaIdentity = mediaIdentity;
    _metadata = metadata;
    _pendingTimeline = null;
    _pendingSource = null;
    _degradedReason = null;
    _providerKind = null;
    _storageBackend = null;
    _phase = AiSubtitleSessionPhase.acquiring;
    metrics.mark(AiSubtitleMetricEvent.playStart, sessionGen: gen);
    _changed();
    final settings = await _preferences.load();
    if (_disposed || gen != _sessionGen) return;
    _settings = settings;
    _changed();
  }

  /// Hands over the English transcript and starts translating it.
  Future<void> setTranscript(
    SubtitleTimeline timeline, {
    required SourceIdentity source,
  }) async {
    if (_disposed) return;
    if (_phase == AiSubtitleSessionPhase.idle ||
        _phase == AiSubtitleSessionPhase.stopped) {
      return;
    }
    final gen = _sessionGen;
    _pendingTimeline = timeline;
    _pendingSource = source;
    await _stopScheduler();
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

    final journal = await _openStore(resolved.config, timeline, source);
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
    );
    _scheduler = scheduler;
    scheduler.addListener(_changed);
    scheduler.start();
    _changed();
  }

  /// Shifts every cue by [offset] (user sync).
  void setUserOffset(Duration offset) {
    if (_disposed || offset == _userOffset) return;
    _userOffset = offset;
    _changed();
  }

  /// What to show at [position], already shifted by [userOffset].
  List<AiDisplayCue> displayAt(Duration position) {
    final scheduler = _scheduler;
    if (_disposed || scheduler == null || scheduler.isDisposed) {
      return const <AiDisplayCue>[];
    }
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
    _phase = AiSubtitleSessionPhase.stopped;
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
    final scheduler = _scheduler;
    _scheduler = null;
    if (scheduler != null) {
      scheduler.removeListener(_changed);
      unawaited(scheduler.dispose());
    }
    unawaited(metrics.flush());
    super.dispose();
  }

  Future<void> _stopScheduler() async {
    final scheduler = _scheduler;
    _scheduler = null;
    if (scheduler == null) return;
    scheduler.removeListener(_changed);
    await scheduler.dispose();
  }

  void _fail(ErrorClass reason, int gen) {
    _degradedReason = reason;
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
    SourceIdentity source,
  ) async {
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
      await SourceCache(root).save(
        titleKey,
        SourceCacheEntry(
          transcriptId: source.transcriptId(timeline.cues),
          cues: timeline.cues,
          timingTrust: source.timingTrust,
          sourceKind: source.kind,
          language: source.language,
        ),
      );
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
        final managed = _managedAuth;
        if (managed == null) {
          throw const ProviderConfigException(
              'Orvix sign-in is not configured');
        }
        return ResolvedProvider(
          provider: registry.create(
            ProviderRegistry.orvixManaged,
            managed: managed,
          ),
          config: ProviderRegistry.orvixManaged,
        );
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
