import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The Gemini key of the main Settings page, used by the current AI Sinhala
/// engine and, when it has no key of its own, by Engine V2. It follows the
/// Orvix account (see `AiTranslationCredentialStore`).
class AiTranslationCredentialsService {
  AiTranslationCredentialsService._();

  static const _storage = FlutterSecureStorage();
  static const _geminiKey = 'orvix_ai_gemini_api_key_v1';

  /// The key's name in the account's credential set.
  static const accountKey = _geminiKey;

  static Future<String?> geminiApiKey() async {
    final value = (await _storage.read(key: _geminiKey))?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  static Future<bool> hasGeminiApiKey() async =>
      (await geminiApiKey()) != null;

  static Future<void> setGeminiApiKey(String value) async {
    final clean = value.trim();
    if (clean.isEmpty) {
      await _storage.delete(key: _geminiKey);
      return;
    }
    await _storage.write(key: _geminiKey, value: clean);
  }

  static Future<void> clearGeminiApiKey() =>
      _storage.delete(key: _geminiKey);
}
