import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../translate/provider_config.dart';
import '../translate/provider_registry.dart';
import '../v2_engine_preferences.dart';
import 'ai_credential_sync.dart';
import 'key_vault.dart';

/// Engine V2's translation provider, with its model and endpoint, as one
/// entry of the account's credential set.
///
/// It travels with the keys because a key is no use on a device that still
/// translates with another provider. Every device starts with Orvix Managed,
/// so that counts as "nothing chosen": it is never stored in the account, and
/// a provider chosen on another device replaces it.
///
/// A model that runs on this computer belongs to this device. While one is
/// selected [readAll] throws, so a sync neither uploads it nor replaces it.
class ProviderChoiceStore implements AiSubtitleCredentialStore {
  ProviderChoiceStore({Future<SharedPreferences> Function()? prefs})
      : _prefs = prefs ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _prefs;

  static const String accountKey = '${KeyVault.namespace}provider_choice';

  @override
  List<String> get keys => const [accountKey];

  @override
  Future<Map<String, String>> readAll() async {
    final prefs = await _prefs();
    final settings = await V2EnginePreferences(prefs: () async => prefs).load();
    final id = settings.providerId;
    if (id == V2EnginePreferences.defaultProviderId) return const {};
    if (!_worksElsewhere(id, settings.endpoint)) {
      throw StateError('This provider belongs to this device.');
    }
    return {
      accountKey: jsonEncode({
        'provider': id,
        if (settings.model != null) 'model': settings.model,
        if (settings.endpoint != null) 'endpoint': settings.endpoint,
      }),
    };
  }

  /// Selects the account's provider here. Throws on one this version does
  /// not know, or that could not work here; the account keeps it either way.
  @override
  Future<void> write(String key, String value) async {
    if (key != accountKey) throw ArgumentError.value(key, 'key');
    final choice = jsonDecode(value) as Map<String, dynamic>;
    final id = choice['provider'] as String;
    final endpoint = choice['endpoint'] as String?;
    if (!_worksElsewhere(id, endpoint)) {
      throw const FormatException('unknown provider');
    }
    await V2EnginePreferences(prefs: _prefs).saveProvider(
      providerId: id,
      model: choice['model'] as String?,
      endpoint: endpoint,
    );
  }

  /// The chosen provider's name for a message, or null when [value] is not a
  /// choice this version knows.
  static String? nameOf(String value) {
    try {
      final id = (jsonDecode(value) as Map)['provider'] as String;
      return switch (id) {
        'gemini' => 'Gemini',
        'custom' => 'a custom endpoint',
        _ => ProviderRegistry.preset(id)?.displayName,
      };
    } catch (_) {
      return null;
    }
  }

  /// Whether the choice means the same on another device.
  static bool _worksElsewhere(String id, String? endpoint) {
    if (id == 'gemini') return true;
    if (id == 'custom') {
      return endpoint != null &&
          EndpointPolicy.isAllowed(endpoint) &&
          !EndpointPolicy.isThisMachine(Uri.parse(endpoint).host);
    }
    final preset = ProviderRegistry.preset(id);
    return preset != null && !preset.isLocalExperimental;
  }
}
