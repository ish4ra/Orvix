import '../../services/ai_translation_credentials_service.dart';
import '../translate/provider_registry.dart';
import 'key_vault.dart';

/// The AI Sinhala V2 provider keys that follow the Orvix account (D7-a), so
/// a key entered once on a phone or computer reaches a TV signed in to the
/// same account.
///
/// They travel in the account's provider-credential set next to the debrid
/// tokens, under the vault's own names (`orvix.ai_subtitles.v2.<slot>`),
/// with the same security model: values only in the vault and the account's
/// encrypted credential store, and only SHA-256 fingerprints in the
/// device's sync bookkeeping. Orvix Managed needs no key and local LLM
/// presets (Ollama, LM Studio, llama.cpp) have none, so neither appears here.
class AiSubtitleKeySlots {
  const AiSubtitleKeySlots._();

  static const String gemini = 'provider.gemini';
  static const String custom = 'provider.custom';

  /// The vault slot of a provider id (`gemini`, `custom` or a preset id),
  /// or null when it takes no key.
  static String? forProvider(String providerId) {
    switch (providerId) {
      case 'orvix':
        return null;
      case 'gemini':
        return gemini;
      case 'custom':
        return custom;
    }
    final preset = ProviderRegistry.preset(providerId);
    if (preset == null || !preset.requiresKey) return null;
    return 'provider.${preset.id}';
  }

  /// Every slot that syncs with the account.
  static List<String> get synced => <String>[
        gemini,
        custom,
        for (final preset in ProviderRegistry.presets)
          if (preset.requiresKey) 'provider.${preset.id}',
      ];

  /// The account credential name of [slot].
  static String accountKey(String slot) => '${KeyVault.namespace}$slot';

  /// Whose key the account holds under [accountKey], as messages name it.
  /// Null when the entry is not a key.
  static String? ownerOf(String accountKey) {
    if (accountKey == AiTranslationCredentialsService.accountKey) {
      return _ownerName(gemini);
    }
    for (final slot in synced) {
      if (AiSubtitleKeySlots.accountKey(slot) == accountKey) {
        return _ownerName(slot);
      }
    }
    return null;
  }

  static String _ownerName(String slot) => switch (slot) {
        gemini => 'Gemini',
        custom => 'custom endpoint',
        _ => ProviderRegistry.preset(slot.substring('provider.'.length))!
            .displayName,
      };
}

/// Reads and writes the synced AI keys on this device for the account
/// credential sync. Values are never logged.
abstract interface class AiSubtitleCredentialStore {
  /// Account credential names this store owns.
  List<String> get keys;

  /// The non-empty values on this device, by account credential name.
  /// Throws when the keys cannot be read; the sync then leaves this store's
  /// keys alone on both sides.
  Future<Map<String, String>> readAll();

  /// Saves a value copied from the account. Throws on failure.
  Future<void> write(String key, String value);
}

/// [AiSubtitleCredentialStore] over the [KeyVault], so keys kept in the
/// private-file fallback (unsigned Macs) sync too. Reads use
/// [KeyVault.readForSync], which leaves the file system alone while the
/// keychain works.
class KeyVaultCredentialStore implements AiSubtitleCredentialStore {
  KeyVaultCredentialStore({KeyVault Function()? vault})
      : _vault = vault ?? KeyVault.new;

  final KeyVault Function() _vault;

  @override
  List<String> get keys => <String>[
        for (final slot in AiSubtitleKeySlots.synced)
          AiSubtitleKeySlots.accountKey(slot),
      ];

  @override
  Future<Map<String, String>> readAll() async {
    final vault = _vault();
    final out = <String, String>{};
    for (final slot in AiSubtitleKeySlots.synced) {
      final value = await vault.readForSync(slot);
      if (value != null && value.isNotEmpty) {
        out[AiSubtitleKeySlots.accountKey(slot)] = value;
      }
    }
    return out;
  }

  @override
  Future<void> write(String key, String value) async {
    if (!key.startsWith(KeyVault.namespace)) {
      throw ArgumentError.value(key, 'key', 'not an AI subtitle key');
    }
    await _vault().write(key.substring(KeyVault.namespace.length), value);
  }
}

/// [AiSubtitleCredentialStore] over the Gemini key of the main Settings page.
///
/// It keeps its own name in the account instead of sharing V2's Gemini slot:
/// the current engine sends this key to the Orvix translation endpoint, and
/// a key entered for V2 must only ever go to Google.
class AiTranslationCredentialStore implements AiSubtitleCredentialStore {
  const AiTranslationCredentialStore();

  @override
  List<String> get keys => const [AiTranslationCredentialsService.accountKey];

  @override
  Future<Map<String, String>> readAll() async {
    final value = await AiTranslationCredentialsService.geminiApiKey();
    return {if (value != null) AiTranslationCredentialsService.accountKey: value};
  }

  @override
  Future<void> write(String key, String value) =>
      AiTranslationCredentialsService.setGeminiApiKey(value);
}
