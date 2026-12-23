import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../services/orvix_account_service.dart';
import '../../secrets/ai_credential_sync.dart';
import '../../secrets/key_vault.dart';
import '../../secrets/lan_key_pairing_server.dart';
import '../../store/cache_index.dart';
import '../../translate/app_managed_auth.dart';
import '../../translate/contract/prompt_builder.dart';
import '../../translate/provider.dart';
import '../../translate/provider_config.dart';
import '../../translate/provider_registry.dart';
import '../../translate/validation/error_taxonomy.dart';
import '../../v2_engine_preferences.dart';

/// One provider the settings screens offer.
class AiProviderChoice {
  const AiProviderChoice({
    required this.id,
    required this.label,
    required this.detail,
    this.requiresKey = false,
    this.needsEndpoint = false,
    this.needsModel = false,
    this.localExperimental = false,
  });

  /// `orvix`, `gemini`, `custom` or a [ProviderRegistry] preset id.
  final String id;
  final String label;
  final String detail;
  final bool requiresKey;
  final bool needsEndpoint;

  /// The model must be typed in (local presets ship without one).
  final bool needsModel;

  /// A model running on this computer; Sinhala quality is experimental.
  final bool localExperimental;
}

/// The state of the last Test connection.
enum AiConnectionTestState { idle, running, ok, failed }

/// The sign and lyric options, stored for the engine but not applied by it
/// yet: the V2 scheduler translates sign and lyric cues like dialogue.
class AiSubtitleV2ExtraPreferences {
  const AiSubtitleV2ExtraPreferences._();

  static const String translateSignsKey = 'orvix_ai_sub_v2_translate_signs_v1';
  static const String translateLyricsKey =
      'orvix_ai_sub_v2_translate_lyrics_v1';
}

typedef ManagedAuthProvider = ManagedAuth? Function();
typedef KeySyncHook = Future<ProviderCredentialSyncResult> Function(
    String slot);

/// State and actions behind the three V2 settings screens (phone, desktop,
/// TV). It holds no layout: each screen draws this state its own way.
///
/// - The engine switch is [V2EnginePreferences.engineEnabledKey]; it stays
///   off unless the user turns it on here, and off again is instant.
/// - Keys go only to the [KeyVault]; no key value is ever kept in this
///   object's public state, put in [message] or logged.
/// - Test connection calls the provider's `probe()` and reports the latency
///   or a fixed message per [ErrorClass], never the server's text.
class AiSubtitleV2SettingsController extends ChangeNotifier {
  AiSubtitleV2SettingsController({
    V2EnginePreferences? preferences,
    KeyVault Function()? keyVault,
    ProviderRegistry? registry,
    ManagedAuthProvider? managedAuth,
    Future<Directory?> Function()? cacheRoot,
    Future<SharedPreferences> Function()? sharedPreferences,
    KeySyncHook? onKeySaved,
    KeySyncHook? onKeyRemoved,
    Future<void> Function()? onProviderChanged,
    Future<void> Function()? syncFromAccount,
    bool Function()? isSignedIn,
    ValueListenable<int>? accountKeyRevision,
    LanKeyPairingServer Function(void Function(LanPairingResult) onPaired)?
        pairingServer,
  })  : _preferences = preferences ?? V2EnginePreferences(),
        _vault = keyVault ?? KeyVault.new,
        _registry = registry ?? ProviderRegistry(),
        _managedAuth = managedAuth ?? defaultManagedAuth,
        _cacheRoot = cacheRoot ?? defaultCacheRoot,
        _sharedPreferences = sharedPreferences ?? SharedPreferences.getInstance,
        _onKeySaved = onKeySaved ?? OrvixAccountService.aiSubtitleKeySaved,
        _onKeyRemoved =
            onKeyRemoved ?? OrvixAccountService.aiSubtitleKeyRemoved,
        _onProviderChanged =
            onProviderChanged ?? OrvixAccountService.aiSubtitleProviderChanged,
        _syncFromAccount =
            syncFromAccount ?? OrvixAccountService.syncCredentialsIfSignedIn,
        _isSignedIn = isSignedIn ?? (() => OrvixAccountService.isSignedIn),
        _accountKeyRevision = accountKeyRevision ??
            OrvixAccountService.aiSubtitleCredentialRevision,
        _pairingFactory = pairingServer ??
            ((onPaired) => LanKeyPairingServer(onPaired: onPaired)) {
    _accountKeyRevision.addListener(_onAccountKeys);
  }

  final V2EnginePreferences _preferences;
  final KeyVault Function() _vault;
  final ProviderRegistry _registry;
  final ManagedAuthProvider _managedAuth;
  final Future<Directory?> Function() _cacheRoot;
  final Future<SharedPreferences> Function() _sharedPreferences;
  final KeySyncHook _onKeySaved;
  final KeySyncHook _onKeyRemoved;
  final Future<void> Function() _onProviderChanged;
  final Future<void> Function() _syncFromAccount;
  final bool Function() _isSignedIn;
  final ValueListenable<int> _accountKeyRevision;
  final LanKeyPairingServer Function(void Function(LanPairingResult))
      _pairingFactory;

  /// Orvix Managed, direct Gemini and the cloud OpenAI-compatible presets,
  /// plus a custom endpoint (which can be a local LLM on the network).
  static List<AiProviderChoice> get cloudChoices => <AiProviderChoice>[
        const AiProviderChoice(
          id: 'orvix',
          label: 'Orvix Managed',
          detail: 'Signed-in accounts, with a daily limit. No key needed.',
        ),
        const AiProviderChoice(
          id: 'gemini',
          label: 'Direct Gemini (your key)',
          detail: 'Google Gemini with your own API key and quota.',
          requiresKey: true,
        ),
        for (final preset in ProviderRegistry.presets)
          if (!preset.isLocalExperimental)
            AiProviderChoice(
              id: preset.id,
              label: preset.displayName,
              detail: 'OpenAI-compatible · ${preset.defaultModel}',
              requiresKey: preset.requiresKey,
            ),
        const AiProviderChoice(
          id: 'custom',
          label: 'OpenAI-compatible / Local LLM',
          detail: 'Any OpenAI-compatible endpoint: https, or http on your '
              'local network.',
          needsEndpoint: true,
          needsModel: true,
        ),
      ];

  /// The local LLM presets (Ollama, LM Studio, llama.cpp on this computer).
  static List<AiProviderChoice> get localChoices => <AiProviderChoice>[
        for (final preset in ProviderRegistry.presets)
          if (preset.isLocalExperimental)
            AiProviderChoice(
              id: preset.id,
              label: preset.displayName,
              detail: preset.endpoint,
              needsModel: true,
              localExperimental: true,
            ),
      ];

  static AiProviderChoice? choiceFor(String id) {
    for (final choice in <AiProviderChoice>[...cloudChoices, ...localChoices]) {
      if (choice.id == id) return choice;
    }
    return null;
  }

  bool _loaded = false;
  bool _disposed = false;
  bool _engineEnabled = V2EnginePreferences.engineEnabledDefault;
  V2EngineSettings _settings = const V2EngineSettings();
  bool _hasKey = false;
  KeyStorageBackend? _keyBackend;
  bool _translateSigns = true;
  bool _translateLyrics = true;
  int? _cacheBytes;
  bool _busy = false;
  String? _message;
  AiConnectionTestState _testState = AiConnectionTestState.idle;
  String? _testMessage;
  int? _testLatencyMs;
  LanKeyPairingServer? _pairing;
  LanPairingStatus _pairingStatus = LanPairingStatus.idle;
  LanPairingSession? _pairingSession;

  bool get loaded => _loaded;

  /// The V2 engine switch. Off by default.
  bool get engineEnabled => _engineEnabled;
  V2EngineSettings get settings => _settings;
  String get providerId => _settings.providerId;
  AiProviderChoice get provider =>
      choiceFor(_settings.providerId) ?? cloudChoices.first;

  /// The vault slot of the selected provider, or null when it takes none.
  String? get keySlot => AiSubtitleKeySlots.forProvider(providerId);

  /// Whether a key is saved for the selected provider. Never the key.
  bool get hasKey => _hasKey;

  /// Where that key is kept, or null when there is none.
  KeyStorageBackend? get keyBackend => _keyBackend;
  bool get translateSigns => _translateSigns;
  bool get translateLyrics => _translateLyrics;

  /// Bytes in the V2 translation cache, or null before it is measured.
  int? get cacheBytes => _cacheBytes;
  bool get busy => _busy;

  /// The outcome of the last action, safe to show.
  String? get message => _message;
  AiConnectionTestState get testState => _testState;

  /// Latency of the last successful test, in milliseconds.
  int? get testLatencyMs => _testLatencyMs;

  /// Fixed copy for the last failed test.
  String? get testMessage => _testMessage;
  bool get signedIn => _isSignedIn();
  LanPairingStatus get pairingStatus => _pairingStatus;
  LanPairingSession? get pairingSession => _pairingSession;

  static ManagedAuth? defaultManagedAuth() => AppManagedAuth.current();

  static Future<Directory?> defaultCacheRoot() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/ai_subtitles/store');
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Reads everything the screens show.
  Future<void> load() async {
    _engineEnabled = await _preferences.isV2EngineEnabled();
    _settings = await _preferences.load();
    try {
      final prefs = await _sharedPreferences();
      final signs = prefs.get(AiSubtitleV2ExtraPreferences.translateSignsKey);
      final lyrics = prefs.get(AiSubtitleV2ExtraPreferences.translateLyricsKey);
      _translateSigns = signs is bool ? signs : true;
      _translateLyrics = lyrics is bool ? lyrics : true;
    } catch (_) {
      // Defaults.
    }
    await _refreshKey();
    _loaded = true;
    _changed();
    unawaited(refreshCacheSize());
  }

  Future<void> _refreshKey() async {
    final slot = keySlot;
    if (slot == null) {
      _hasKey = false;
      _keyBackend = null;
      return;
    }
    try {
      _keyBackend = await _vault().locate(slot);
    } catch (_) {
      _keyBackend = null;
    }
    _hasKey = _keyBackend != null;
  }

  /// Reads what a sync may have copied from the account: the provider, its
  /// model and endpoint, and its key.
  Future<void> _refreshFromAccount() async {
    _settings = await _preferences.load();
    await _refreshKey();
  }

  void _onAccountKeys() {
    unawaited(() async {
      await _refreshFromAccount();
      _changed();
    }());
  }

  /// The 1-tap switch. Turning it off takes effect on the next playback.
  Future<void> setEngineEnabled(bool enabled) async {
    _engineEnabled = enabled;
    _changed();
    await _preferences.setV2EngineEnabled(enabled);
  }

  Future<void> _save(V2EngineSettings next) async {
    _settings = next;
    _changed();
    await _preferences.save(next);
  }

  V2EngineSettings _copy({
    String? providerId,
    String? model,
    bool clearModel = false,
    String? endpoint,
    bool clearEndpoint = false,
    TranslationTone? tone,
    bool? hardGate,
    bool? dualSubtitles,
  }) =>
      V2EngineSettings(
        providerId: providerId ?? _settings.providerId,
        model: clearModel ? null : (model ?? _settings.model),
        endpoint: clearEndpoint ? null : (endpoint ?? _settings.endpoint),
        tone: tone ?? _settings.tone,
        hardGate: hardGate ?? _settings.hardGate,
        dualSubtitles: dualSubtitles ?? _settings.dualSubtitles,
        cacheBudgetMb: _settings.cacheBudgetMb,
      );

  Future<void> selectProvider(String id) async {
    if (id == providerId) return;
    final choice = choiceFor(id);
    if (choice == null) return;
    _testState = AiConnectionTestState.idle;
    _testMessage = null;
    _testLatencyMs = null;
    await _save(_copy(
      providerId: id,
      clearModel: true,
      clearEndpoint: id != 'custom',
    ));
    await _refreshKey();
    _changed();
    await _onProviderChanged();
  }

  /// Saves the model and, for a custom provider, the endpoint. Returns
  /// false (with [message] set) when the endpoint is not allowed.
  Future<bool> setEndpointAndModel({String? endpoint, String? model}) async {
    final trimmedEndpoint = endpoint?.trim() ?? '';
    if (provider.needsEndpoint &&
        trimmedEndpoint.isNotEmpty &&
        !EndpointPolicy.isAllowed(trimmedEndpoint)) {
      _message = 'Use an https address, or http only for your own network.';
      _changed();
      return false;
    }
    final trimmedModel = model?.trim() ?? '';
    await _save(_copy(
      model: trimmedModel.isEmpty ? null : trimmedModel,
      clearModel: trimmedModel.isEmpty,
      endpoint: trimmedEndpoint.isEmpty
          ? null
          : EndpointPolicy.validate(trimmedEndpoint).toString(),
      clearEndpoint: trimmedEndpoint.isEmpty,
    ));
    _message = 'Saved.';
    _changed();
    await _onProviderChanged();
    return true;
  }

  Future<void> setTone(TranslationTone tone) => _save(_copy(tone: tone));
  Future<void> setHardGate(bool alwaysWait) =>
      _save(_copy(hardGate: alwaysWait));
  Future<void> setDualSubtitles(bool enabled) =>
      _save(_copy(dualSubtitles: enabled));

  Future<void> setTranslateSigns(bool value) async {
    _translateSigns = value;
    _changed();
    final prefs = await _sharedPreferences();
    await prefs.setBool(AiSubtitleV2ExtraPreferences.translateSignsKey, value);
  }

  Future<void> setTranslateLyrics(bool value) async {
    _translateLyrics = value;
    _changed();
    final prefs = await _sharedPreferences();
    await prefs.setBool(AiSubtitleV2ExtraPreferences.translateLyricsKey, value);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    _busy = true;
    _changed();
    try {
      await action();
    } finally {
      _busy = false;
      _changed();
    }
  }

  /// Saves [key] for the selected provider and sends it to the account.
  Future<void> saveKey(String key) => _run(() async {
        final slot = keySlot;
        final value = key.trim();
        if (slot == null || value.isEmpty) return;
        try {
          _keyBackend = await _vault().write(slot, value);
          _hasKey = true;
        } catch (_) {
          _message = 'The key could not be saved on this device.';
          return;
        }
        final sync = await _onKeySaved(slot);
        _message = switch (sync) {
          ProviderCredentialSyncResult.synced =>
            'Key saved and synced to your Orvix account.',
          ProviderCredentialSyncResult.localOnly => 'Key saved on this device.',
          ProviderCredentialSyncResult.failed =>
            'Key saved on this device. Account sync will retry.',
        };
        _testState = AiConnectionTestState.idle;
      });

  /// Deletes the selected provider's key here and from the account.
  Future<void> removeKey() => _run(() async {
        final slot = keySlot;
        if (slot == null) return;
        try {
          await _vault().delete(slot);
        } catch (_) {
          _message = 'The key could not be removed.';
          return;
        }
        _hasKey = false;
        _keyBackend = null;
        await _onKeyRemoved(slot);
        _message = 'Key removed.';
        _testState = AiConnectionTestState.idle;
      });

  /// Pulls keys saved from another device.
  Future<void> syncFromAccountNow() => _run(() async {
        if (!_isSignedIn()) {
          _message = 'Sign in to your Orvix account to sync keys.';
          return;
        }
        try {
          await _syncFromAccount();
          await _refreshFromAccount();
          _message = _hasKey
              ? 'Key synced from your Orvix account.'
              : 'No key for this provider in your Orvix account.';
        } catch (_) {
          _message = 'Could not reach your Orvix account. Try again.';
        }
      });

  /// The provider settings for [settings], as the engine resolves them.
  ProviderConfig? configFor(V2EngineSettings settings) {
    switch (settings.providerId) {
      case 'orvix':
        return ProviderRegistry.orvixManaged;
      case 'gemini':
        final model = settings.model;
        return model == null
            ? ProviderRegistry.gemini
            : ProviderRegistry.gemini.copyWith(model: model);
      case 'custom':
        final endpoint = settings.endpoint;
        if (endpoint == null) return null;
        return ProviderConfig(
          kind: ProviderKind.openAiCompatible,
          id: 'custom',
          model: settings.model ?? '',
          endpoint: endpoint,
          displayName: 'Custom endpoint',
        );
    }
    final preset = ProviderRegistry.preset(settings.providerId);
    return preset?.toConfig(model: settings.model);
  }

  /// Calls the selected provider's `probe()`.
  Future<void> testConnection() async {
    if (_testState == AiConnectionTestState.running) return;
    _testState = AiConnectionTestState.running;
    _testMessage = null;
    _testLatencyMs = null;
    _changed();
    ProbeResult result;
    try {
      final config = configFor(_settings);
      if (config == null) {
        throw const ProviderConfigException('no endpoint');
      }
      String? key;
      final slot = keySlot;
      if (slot != null) key = await _vault().read(slot);
      if (provider.requiresKey && key == null) {
        result = const ProbeResult(
            ok: false, error: ClassifiedError(ErrorClass.auth));
      } else {
        final client = _registry.create(
          config,
          apiKey: key,
          managed: _managedAuth(),
        );
        result = await client.probe();
      }
    } on ProviderConfigException {
      result = const ProbeResult(
          ok: false, error: ClassifiedError(ErrorClass.config));
    } catch (_) {
      result = const ProbeResult(
          ok: false, error: ClassifiedError(ErrorClass.transient));
    }
    if (_disposed) return;
    if (result.ok) {
      _testState = AiConnectionTestState.ok;
      _testLatencyMs = result.latency.inMilliseconds;
    } else {
      _testState = AiConnectionTestState.failed;
      _testMessage = describeError(
          result.error?.errorClass ?? ErrorClass.transient,
          managed: providerId == 'orvix');
    }
    _changed();
  }

  /// Fixed, key-free copy for a failed test.
  static String describeError(ErrorClass errorClass, {bool managed = false}) {
    switch (errorClass) {
      case ErrorClass.auth:
        return managed
            ? 'Sign in to your Orvix account to use Orvix Managed.'
            : 'The key is missing or was not accepted.';
      case ErrorClass.dailyQuota:
        return 'The daily quota is used up. Try again tomorrow.';
      case ErrorClass.rateLimited:
        return 'The provider is busy (rate limited). Try again shortly.';
      case ErrorClass.config:
        return 'Check the endpoint and model.';
      case ErrorClass.offline:
        return 'Could not reach the provider. Check the network.';
      case ErrorClass.refusal:
      case ErrorClass.malformed:
        return 'The provider answered, but not as expected.';
      case ErrorClass.cancelled:
        return 'Cancelled.';
      case ErrorClass.transient:
        return 'The provider is unavailable right now.';
    }
  }

  Future<CacheIndex?> _openCache() async {
    final root = await _cacheRoot();
    if (root == null) return null;
    return CacheIndex.open(root, budgetBytes: _settings.cacheBudgetBytes);
  }

  Future<void> refreshCacheSize() async {
    try {
      final index = await _openCache();
      _cacheBytes = index?.totalBytes ?? 0;
    } catch (_) {
      _cacheBytes = null;
    }
    _changed();
  }

  /// Deletes every cached V2 translation and transcript.
  Future<void> clearCache() => _run(() async {
        try {
          final index = await _openCache();
          await index?.clearAll();
          _cacheBytes = 0;
          _message = 'AI Sinhala cache cleared.';
        } catch (_) {
          _message = 'The cache could not be cleared.';
        }
      });

  /// Starts LAN QR pairing (TV).
  Future<void> startPairing() async {
    await stopPairing();
    final server = _pairingFactory(_onPaired);
    _pairing = server;
    server.status.addListener(_onPairingStatus);
    _pairingStatus = LanPairingStatus.idle;
    _changed();
    _pairingSession = await server.start();
    if (!identical(_pairing, server)) return;
    _pairingStatus = server.status.value;
    _changed();
  }

  void _onPairingStatus() {
    final server = _pairing;
    if (server == null) return;
    _pairingStatus = server.status.value;
    if (_pairingStatus != LanPairingStatus.waiting) _pairingSession = null;
    _changed();
  }

  void _onPaired(LanPairingResult result) {
    unawaited(() async {
      await _refreshFromAccount();
      _message = 'Key received from your phone.';
      _changed();
      await _onProviderChanged();
      if (result.hasKey) await _onKeySaved(result.keySlot);
    }());
  }

  Future<void> stopPairing() async {
    final server = _pairing;
    _pairing = null;
    _pairingSession = null;
    if (server == null) return;
    server.status.removeListener(_onPairingStatus);
    final status = server.status.value;
    await server.dispose();
    _pairingStatus =
        status == LanPairingStatus.waiting ? LanPairingStatus.stopped : status;
    _changed();
  }

  void clearMessage() {
    _message = null;
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    _accountKeyRevision.removeListener(_onAccountKeys);
    final server = _pairing;
    _pairing = null;
    if (server != null) {
      server.status.removeListener(_onPairingStatus);
      unawaited(server.dispose());
    }
    super.dispose();
  }
}
