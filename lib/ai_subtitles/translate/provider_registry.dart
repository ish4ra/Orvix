import 'provider.dart';
import 'provider_config.dart';
import 'providers/gemini_direct_provider.dart';
import 'providers/http_support.dart';
import 'providers/openai_compatible_provider.dart';
import 'providers/orvix_managed_provider.dart';
import 'rate/rate_governor.dart';

/// A ready-made OpenAI-compatible endpoint.
class ProviderPreset {
  const ProviderPreset({
    required this.id,
    required this.displayName,
    required this.endpoint,
    required this.defaultModel,
    this.requiresKey = true,
    this.isLocalExperimental = false,
    this.supportsJsonSchema = false,
    this.requestsPerMinute,
  });

  final String id;
  final String displayName;
  final String endpoint;

  /// Suggested model; empty when the user must pick one they installed.
  final String defaultModel;
  final bool requiresKey;
  final bool isLocalExperimental;
  final bool supportsJsonSchema;
  final int? requestsPerMinute;

  ProviderConfig toConfig({String? model, String? keySlot}) => ProviderConfig(
        kind: ProviderKind.openAiCompatible,
        id: id,
        model: model ?? defaultModel,
        endpoint: endpoint,
        displayName: displayName,
        keySlot: requiresKey ? (keySlot ?? 'provider.$id') : null,
        requestsPerMinute: requestsPerMinute,
        supportsJsonSchema: supportsJsonSchema,
        isLocalExperimental: isLocalExperimental,
        maxConcurrency: isLocalExperimental ? 1 : 2,
      );
}

/// What the Orvix Managed provider needs to sign requests.
class ManagedAuth {
  const ManagedAuth({
    required this.endpoint,
    required this.publicApiKey,
    required this.accessToken,
    this.renewedAccessToken,
  });

  final String endpoint;

  /// The project's public (anon) key; not a secret, but never logged.
  final String publicApiKey;
  final AccessTokenProvider accessToken;

  /// A new token in place of one that the server did not accept.
  final AccessTokenProvider? renewedAccessToken;
}

/// Known providers and presets, and a factory for provider instances.
class ProviderRegistry {
  ProviderRegistry({
    HttpClientFactory? clientFactory,
    TraceSink? trace,
  })  : _clientFactory = clientFactory,
        _trace = trace;

  final HttpClientFactory? _clientFactory;
  final TraceSink? _trace;

  static const List<ProviderPreset> presets = <ProviderPreset>[
    ProviderPreset(
      id: 'openrouter',
      displayName: 'OpenRouter',
      endpoint: 'https://openrouter.ai/api/v1',
      defaultModel: 'google/gemini-2.5-flash',
      supportsJsonSchema: true,
    ),
    ProviderPreset(
      id: 'groq',
      displayName: 'Groq',
      endpoint: 'https://api.groq.com/openai/v1',
      defaultModel: 'llama-3.3-70b-versatile',
      requestsPerMinute: 30,
    ),
    ProviderPreset(
      id: 'deepseek',
      displayName: 'DeepSeek',
      endpoint: 'https://api.deepseek.com/v1',
      defaultModel: 'deepseek-chat',
    ),
    ProviderPreset(
      id: 'together',
      displayName: 'Together AI',
      endpoint: 'https://api.together.xyz/v1',
      defaultModel: 'meta-llama/Llama-3.3-70B-Instruct-Turbo',
    ),
    ProviderPreset(
      id: 'ollama',
      displayName: 'Ollama (this computer)',
      endpoint: 'http://127.0.0.1:11434/v1',
      defaultModel: '',
      requiresKey: false,
      isLocalExperimental: true,
    ),
    ProviderPreset(
      id: 'lmstudio',
      displayName: 'LM Studio (this computer)',
      endpoint: 'http://127.0.0.1:1234/v1',
      defaultModel: '',
      requiresKey: false,
      isLocalExperimental: true,
    ),
    ProviderPreset(
      id: 'llamacpp',
      displayName: 'llama.cpp server (this computer)',
      endpoint: 'http://127.0.0.1:8080/v1',
      defaultModel: '',
      requiresKey: false,
      isLocalExperimental: true,
    ),
  ];

  static ProviderPreset? preset(String id) {
    for (final preset in presets) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  /// Default settings for direct Gemini.
  static const ProviderConfig gemini = ProviderConfig(
    kind: ProviderKind.geminiDirect,
    id: 'gemini',
    model: GeminiDirectProvider.defaultModel,
    displayName: 'Google Gemini (your key)',
    keySlot: 'provider.gemini',
    supportsJsonSchema: true,
  );

  /// Default settings for Orvix Managed v2.
  static const ProviderConfig orvixManaged = ProviderConfig(
    kind: ProviderKind.orvixManaged,
    id: 'orvix',
    model: '',
    displayName: 'Orvix Managed',
  );

  /// Pacing limits for [config].
  static RateLimits limitsFor(ProviderConfig config) => RateLimits(
        requestsPerMinute: config.requestsPerMinute,
        tokensPerMinute: config.tokensPerMinute,
        initialConcurrency:
            config.maxConcurrency < 2 ? config.maxConcurrency : 2,
        maxConcurrency: config.maxConcurrency,
      );

  ProviderHttp _http() =>
      ProviderHttp(clientFactory: _clientFactory, trace: _trace);

  /// Creates the provider for [config]. [apiKey] is required for Gemini
  /// and for OpenAI-compatible endpoints that need a key; [managed] for
  /// Orvix Managed. Throws [ProviderConfigException] on bad settings.
  SubtitleTranslationProvider create(
    ProviderConfig config, {
    String? apiKey,
    ManagedAuth? managed,
  }) {
    config.validate();
    switch (config.kind) {
      case ProviderKind.geminiDirect:
        if (apiKey == null || apiKey.trim().isEmpty) {
          throw const ProviderConfigException('a Gemini API key is required');
        }
        return GeminiDirectProvider(
          apiKey: apiKey.trim(),
          model: config.model,
          endpoint: config.endpoint ?? GeminiDirectProvider.defaultEndpoint,
          temperature: config.temperature,
          http: _http(),
        );
      case ProviderKind.openAiCompatible:
        if (config.keySlot != null &&
            (apiKey == null || apiKey.trim().isEmpty)) {
          throw const ProviderConfigException('an API key is required');
        }
        return OpenAiCompatibleProvider(
          endpoint: config.endpoint!,
          model: config.model,
          apiKey: apiKey,
          id: config.id,
          displayName: config.displayName ?? config.id,
          temperature: config.temperature,
          supportsStreaming: config.supportsStreaming,
          supportsJsonSchema: config.supportsJsonSchema,
          isLocalExperimental: config.isLocalExperimental,
          extraHeaders: config.extraHeaders,
          http: _http(),
        );
      case ProviderKind.orvixManaged:
        if (managed == null) {
          throw const ProviderConfigException(
              'Orvix sign-in is not configured');
        }
        return OrvixManagedProvider(
          endpoint: config.endpoint ?? managed.endpoint,
          publicApiKey: managed.publicApiKey,
          accessToken: managed.accessToken,
          renewedAccessToken: managed.renewedAccessToken,
          http: _http(),
        );
    }
  }
}
