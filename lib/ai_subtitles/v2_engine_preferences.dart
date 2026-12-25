import 'package:shared_preferences/shared_preferences.dart';

import 'store/cache_index.dart';
import 'translate/contract/prompt_builder.dart';

/// The V2 user settings, read in one go.
class V2EngineSettings {
  const V2EngineSettings({
    this.providerId = V2EnginePreferences.defaultProviderId,
    this.model,
    this.endpoint,
    this.tone = TranslationTone.spoken,
    this.hardGate = false,
    this.dualSubtitles = false,
    this.pretranslateFull = false,
    this.cacheBudgetMb = V2EnginePreferences.defaultCacheBudgetMb,
  });

  /// `orvix`, `gemini`, a preset id such as `openrouter`, or `custom`.
  final String providerId;

  /// Model override; null uses the provider's default.
  final String? model;

  /// Endpoint for a `custom` OpenAI-compatible provider.
  final String? endpoint;
  final TranslationTone tone;

  /// D3: "Always wait for Sinhala" instead of the 3 s soft gate.
  final bool hardGate;

  /// Show a small English line under the Sinhala.
  final bool dualSubtitles;

  /// Translate the whole subtitle before the video starts, instead of ahead
  /// of the playhead while it plays.
  final bool pretranslateFull;
  final int cacheBudgetMb;

  int get cacheBudgetBytes => cacheBudgetMb * 1024 * 1024;
}

/// Preferences of the V2 AI Sinhala engine, kept apart from the legacy
/// engine's keys (`orvix_ai_sinhala_*`).
///
/// [engineEnabledKey] is the V2 kill switch. It defaults to **false**: with
/// it off, the player runs the legacy engine exactly as before and creates
/// nothing from `lib/ai_subtitles/`. It stays off for every user until V2
/// has been verified on physical devices.
class V2EnginePreferences {
  V2EnginePreferences({Future<SharedPreferences> Function()? prefs})
      : _prefs = prefs ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _prefs;

  /// The kill switch. Default false.
  static const String engineEnabledKey = 'orvix_ai_sub_engine_v2_v1';

  /// The kill switch's value when it was never set.
  static const bool engineEnabledDefault = false;

  static const String providerKey = 'orvix_ai_sub_v2_provider_v1';
  static const String modelKey = 'orvix_ai_sub_v2_model_v1';
  static const String endpointKey = 'orvix_ai_sub_v2_endpoint_v1';
  static const String toneKey = 'orvix_ai_sub_v2_tone_v1';
  static const String hardGateKey = 'orvix_ai_sub_v2_hard_gate_v1';
  static const String dualSubtitlesKey = 'orvix_ai_sub_v2_dual_sub_v1';
  static const String pretranslateFullKey =
      'orvix_ai_sub_v2_pretranslate_full_v1';
  static const String cacheBudgetMbKey = 'orvix_ai_sub_v2_cache_budget_mb_v1';

  /// Every key this class owns.
  static const List<String> allKeys = <String>[
    engineEnabledKey,
    providerKey,
    modelKey,
    endpointKey,
    toneKey,
    hardGateKey,
    dualSubtitlesKey,
    pretranslateFullKey,
    cacheBudgetMbKey,
  ];

  static const String defaultProviderId = 'orvix';
  static const int defaultCacheBudgetMb =
      kDefaultCacheBudgetBytes ~/ (1024 * 1024);
  static const int minCacheBudgetMb = 20;
  static const int maxCacheBudgetMb = 2048;

  /// Whether the V2 engine is switched on. False unless it was explicitly
  /// set to true, and false if preferences cannot be read. Reading never
  /// writes a value.
  Future<bool> isV2EngineEnabled() async {
    try {
      final prefs = await _prefs();
      final value = prefs.get(engineEnabledKey);
      return value is bool ? value : engineEnabledDefault;
    } catch (_) {
      return engineEnabledDefault;
    }
  }

  /// Whether a video waits until its whole subtitle is translated. False
  /// unless it was explicitly set to true.
  Future<bool> isPretranslateFullEnabled() async {
    try {
      final prefs = await _prefs();
      return prefs.get(pretranslateFullKey) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> setV2EngineEnabled(bool enabled) async {
    final prefs = await _prefs();
    await prefs.setBool(engineEnabledKey, enabled);
  }

  /// All V2 settings; defaults for anything unset or unreadable.
  Future<V2EngineSettings> load() async {
    final SharedPreferences prefs;
    try {
      prefs = await _prefs();
    } catch (_) {
      return const V2EngineSettings();
    }
    String? text(String key) {
      final value = prefs.get(key);
      if (value is! String) return null;
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    bool flag(String key) {
      final value = prefs.get(key);
      return value is bool && value;
    }

    final toneName = text(toneKey);
    var tone = TranslationTone.spoken;
    for (final candidate in TranslationTone.values) {
      if (candidate.name == toneName) tone = candidate;
    }
    final budget = prefs.get(cacheBudgetMbKey);
    return V2EngineSettings(
      providerId: text(providerKey) ?? defaultProviderId,
      model: text(modelKey),
      endpoint: text(endpointKey),
      tone: tone,
      hardGate: flag(hardGateKey),
      dualSubtitles: flag(dualSubtitlesKey),
      pretranslateFull: flag(pretranslateFullKey),
      cacheBudgetMb: budget is int
          ? budget.clamp(minCacheBudgetMb, maxCacheBudgetMb).toInt()
          : defaultCacheBudgetMb,
    );
  }

  /// Saves the provider with its model and endpoint, and nothing else.
  Future<void> saveProvider({
    required String providerId,
    String? model,
    String? endpoint,
  }) async {
    final prefs = await _prefs();
    Future<void> setText(String key, String? value) async {
      if (value == null || value.trim().isEmpty) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, value.trim());
      }
    }

    await prefs.setString(providerKey, providerId);
    await setText(modelKey, model);
    await setText(endpointKey, endpoint);
  }

  Future<void> save(V2EngineSettings settings) async {
    final prefs = await _prefs();
    await saveProvider(
      providerId: settings.providerId,
      model: settings.model,
      endpoint: settings.endpoint,
    );
    await prefs.setString(toneKey, settings.tone.name);
    await prefs.setBool(hardGateKey, settings.hardGate);
    await prefs.setBool(dualSubtitlesKey, settings.dualSubtitles);
    await prefs.setBool(pretranslateFullKey, settings.pretranslateFull);
    await prefs.setInt(
      cacheBudgetMbKey,
      settings.cacheBudgetMb.clamp(minCacheBudgetMb, maxCacheBudgetMb).toInt(),
    );
  }
}
