import '../../services/ai_translation_credentials_service.dart';
import '../secrets/key_vault.dart';
import '../v2_engine_preferences.dart';
import 'provider.dart';
import 'provider_config.dart';
import 'provider_registry.dart';
import 'providers/key_fallback_provider.dart';
import 'validation/error_taxonomy.dart';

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

/// Turns the saved V2 settings into the provider and key a video uses.
///
/// Playback and the settings pages both go through here, so the key status
/// and Test Connection never say something else than a video does.
class SettingsProviderResolver {
  SettingsProviderResolver({
    KeyVault Function()? keyVault,
    Future<String?> Function()? savedGeminiKey,
    ProviderRegistry? registry,
    this.managedAuth,
    this.onSecret,
  })  : _keyVault = keyVault ?? KeyVault.new,
        _savedGeminiKey =
            savedGeminiKey ?? AiTranslationCredentialsService.geminiApiKey,
        _registry = registry ?? ProviderRegistry();

  final KeyVault Function() _keyVault;
  final Future<String?> Function() _savedGeminiKey;
  final ProviderRegistry _registry;

  /// The sign-in for Orvix Managed, or null when there is none.
  final ManagedAuth? managedAuth;

  /// Told every key that is used, to keep it out of logs.
  final void Function(String? secret)? onSecret;

  /// The configuration of any provider but Orvix Managed. Throws a
  /// [ProviderConfigException] when [settings] are incomplete.
  static ProviderConfig configFor(V2EngineSettings settings) {
    switch (settings.providerId) {
      case 'gemini':
        final model = settings.model;
        return model == null
            ? ProviderRegistry.gemini
            : ProviderRegistry.gemini.copyWith(model: model);
      case 'custom':
        final endpoint = settings.endpoint;
        if (endpoint == null) {
          throw const ProviderConfigException('no endpoint configured');
        }
        return ProviderConfig(
          kind: ProviderKind.openAiCompatible,
          id: 'custom',
          model: settings.model ?? '',
          endpoint: endpoint,
          displayName: 'Custom endpoint',
          keySlot: 'provider.custom',
        );
    }
    final preset = ProviderRegistry.preset(settings.providerId);
    if (preset == null) {
      throw const ProviderConfigException('unknown provider');
    }
    return preset.toConfig(model: settings.model);
  }

  /// The Gemini key of the main Settings page. Direct Gemini uses it when no
  /// key was entered for V2.
  Future<String?> mainGeminiKey() async {
    try {
      final key = (await _savedGeminiKey())?.trim();
      return key == null || key.isEmpty ? null : key;
    } catch (_) {
      return null;
    }
  }

  /// The user's own Gemini key, which takes over when Orvix Managed cannot
  /// translate (see [KeyFallbackProvider]).
  Future<String?> managedBackupKey() async {
    String? key;
    try {
      key = await _keyVault().read(ProviderRegistry.gemini.keySlot!);
    } catch (_) {
      key = null;
    }
    return key ?? await mainGeminiKey();
  }

  /// The provider for [settings], with its key. Throws a
  /// [TranslationFailure] (`auth`) when the key is missing, or a
  /// [ProviderConfigException].
  ///
  /// [managedUnavailable] says whether Orvix Managed already gave up in this
  /// session, and [onManagedUnavailable] is called when it does.
  Future<ResolvedProvider> resolve(
    V2EngineSettings settings, {
    bool Function()? managedUnavailable,
    void Function()? onManagedUnavailable,
  }) async {
    if (settings.providerId == V2EnginePreferences.defaultProviderId) {
      return _resolveManaged(managedUnavailable, onManagedUnavailable);
    }
    final config = configFor(settings);
    String? key;
    KeyStorageBackend? backend;
    final slot = config.keySlot;
    if (slot != null) {
      final vault = _keyVault();
      key = await vault.read(slot);
      backend = vault.backend;
      if (key == null && settings.providerId == 'gemini') {
        key = await mainGeminiKey();
      }
      if (key == null && config.id != 'custom') {
        throw const TranslationFailure(
          ClassifiedError(ErrorClass.auth, message: 'no key saved'),
        );
      }
      onSecret?.call(key);
    }
    final effective =
        key == null && config.id == 'custom' ? _withoutKeySlot(config) : config;
    return ResolvedProvider(
      provider: _registry.create(effective, apiKey: key),
      config: effective,
      storageBackend: backend,
    );
  }

  Future<ResolvedProvider> _resolveManaged(
    bool Function()? unavailable,
    void Function()? onUnavailable,
  ) async {
    final managed = managedAuth;
    final key = await managedBackupKey();
    onSecret?.call(key);
    final own = key == null
        ? null
        : _registry.create(ProviderRegistry.gemini, apiKey: key);
    if (managed == null) {
      if (own == null) {
        throw const ProviderConfigException('Orvix sign-in is not configured');
      }
      return ResolvedProvider(provider: own, config: ProviderRegistry.gemini);
    }
    final orvix = _registry.create(
      ProviderRegistry.orvixManaged,
      managed: managed,
    );
    return ResolvedProvider(
      provider: own == null
          ? orvix
          : KeyFallbackProvider(
              primary: orvix,
              fallback: own,
              useFallback: unavailable?.call() ?? false,
              onFallback: onUnavailable,
            ),
      config: ProviderRegistry.orvixManaged,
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
}
