// AI Sinhala V2 keys follow the Orvix account (D7-a): a key saved on a
// phone or computer reaches a TV signed in to the same account, removing it
// removes it from the account, and the debrid credential sync is unchanged.
//
// Every key here is a made-up placeholder.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/secrets/ai_credential_sync.dart';
import 'package:orvix/ai_subtitles/secrets/key_vault.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:orvix/services/cloud_preferences_service.dart';
import 'package:orvix/services/orvix_account_backend.dart';
import 'package:orvix/services/orvix_account_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _me = OrvixAccountUser(id: 'user-1', email: 'viewer@example.com');
const _torboxKey = 'orvix_torbox_api_token_v1';
const _torboxToken = 'test-torbox-token-AAA';
const _geminiSecret = 'AIzaSy-test-gemini-key-0000000000000000';
const _openRouterSecret = 'sk-or-test-key-1111111111111111';
const _syncStateKey = 'orvix_credential_sync_state_v1';

final _geminiAccountKey =
    AiSubtitleKeySlots.accountKey(AiSubtitleKeySlots.gemini);
final _openRouterAccountKey =
    AiSubtitleKeySlots.accountKey('provider.openrouter');

class _CloudBackend implements OrvixAccountBackend {
  OrvixAccountUser? user;
  Map<String, String> cloud = {};
  Map<String, dynamic>? savedState;

  @override
  OrvixAccountUser? get currentUser => user;

  @override
  Future<Map<String, String>> loadCredentials() async =>
      Map<String, String>.from(cloud);

  @override
  Future<void> saveCredentials(Map<String, String> credentials) async =>
      cloud = Map<String, String>.from(credentials);

  @override
  Future<Map<String, dynamic>?> loadUserState(String userId) async => null;

  @override
  Future<void> saveUserState(String userId, Map<String, dynamic> state) async =>
      savedState = state;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// One device's AI keys.
class _MemoryAiStore implements AiSubtitleCredentialStore {
  final Map<String, String> values = {};
  bool unreadable = false;

  @override
  List<String> get keys => KeyVaultCredentialStore().keys;

  @override
  Future<Map<String, String>> readAll() async {
    if (unreadable) throw StateError('vault locked');
    return Map<String, String>.from(values);
  }

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _MemorySecure implements SecureStoreAdapter {
  final Map<String, String> values = {};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late OrvixAccountBackend originalBackend;
  late _CloudBackend backend;
  late _MemoryAiStore phone;

  setUp(() {
    originalBackend = OrvixAccountService.backend;
    backend = _CloudBackend()..user = _me;
    OrvixAccountService.backend = backend;
    phone = _MemoryAiStore();
    OrvixAccountService.aiSubtitleCredentialStore = phone;
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  tearDown(() {
    OrvixAccountService.backend = originalBackend;
    OrvixAccountService.aiSubtitleCredentialStore = KeyVaultCredentialStore();
  });

  test('synced slots: BYOK providers only, under the vault namespace', () {
    expect(AiSubtitleKeySlots.synced, [
      'provider.gemini',
      'provider.custom',
      'provider.openrouter',
      'provider.groq',
      'provider.deepseek',
      'provider.together',
    ]);
    expect(_geminiAccountKey, 'orvix.ai_subtitles.v2.provider.gemini');
    expect(AiSubtitleKeySlots.forProvider('orvix'), isNull);
    expect(AiSubtitleKeySlots.forProvider('ollama'), isNull);
    expect(AiSubtitleKeySlots.forProvider('groq'), 'provider.groq');
    expect(AiSubtitleKeySlots.forProvider('custom'), 'provider.custom');
  });

  test('a key saved on the phone uploads at once next to debrid tokens',
      () async {
    backend.cloud = {_torboxKey: _torboxToken};
    phone.values[_geminiAccountKey] = _geminiSecret;

    final result =
        await OrvixAccountService.aiSubtitleKeySaved(AiSubtitleKeySlots.gemini);

    expect(result, ProviderCredentialSyncResult.synced);
    expect(backend.cloud, {
      _torboxKey: _torboxToken,
      _geminiAccountKey: _geminiSecret,
    });
  });

  test(
      'a TV signing in receives the key; clearing it on the phone removes '
      'it from the account', () async {
    backend.cloud = {
      _geminiAccountKey: _geminiSecret,
      _openRouterAccountKey: _openRouterSecret,
    };
    final revision = OrvixAccountService.aiSubtitleCredentialRevision.value;
    final providerRevision =
        OrvixAccountService.providerCredentialRevision.value;

    final tv = _MemoryAiStore();
    OrvixAccountService.aiSubtitleCredentialStore = tv;
    await OrvixAccountService.syncCredentialsIfSignedIn();

    expect(tv.values, {
      _geminiAccountKey: _geminiSecret,
      _openRouterAccountKey: _openRouterSecret,
    });
    expect(
        OrvixAccountService.aiSubtitleCredentialRevision.value, revision + 1);
    // Debrid panes are not told to recheck for an AI key.
    expect(
        OrvixAccountService.providerCredentialRevision.value, providerRevision);

    // The TV keeps only fingerprints in its sync bookkeeping.
    final state =
        await const FlutterSecureStorage().read(key: _syncStateKey) ?? '';
    expect(state, isNot(contains(_geminiSecret)));
    expect(state, isNot(contains(_openRouterSecret)));
    final synced = (jsonDecode(state) as Map)['synced'] as Map;
    expect(
        synced.keys, containsAll([_geminiAccountKey, _openRouterAccountKey]));

    // Later the phone removes its Gemini key.
    tv.values.remove(_geminiAccountKey);
    final removed = await OrvixAccountService.aiSubtitleKeyRemoved(
        AiSubtitleKeySlots.gemini);
    expect(removed, ProviderCredentialSyncResult.synced);
    expect(backend.cloud, {_openRouterAccountKey: _openRouterSecret});

    // A sync does not bring it back.
    await OrvixAccountService.syncCredentialsIfSignedIn();
    expect(backend.cloud, {_openRouterAccountKey: _openRouterSecret});
    expect(tv.values.containsKey(_geminiAccountKey), isFalse);
  });

  test('a replaced key on one device wins over the older copy', () async {
    phone.values[_geminiAccountKey] = _geminiSecret;
    await OrvixAccountService.syncCredentialsIfSignedIn();
    phone.values[_geminiAccountKey] = '${_geminiSecret}NEW';
    await OrvixAccountService.aiSubtitleKeySaved(AiSubtitleKeySlots.gemini);
    expect(backend.cloud[_geminiAccountKey], '${_geminiSecret}NEW');
  });

  test('an unreadable vault leaves AI keys alone and debrid sync unchanged',
      () async {
    backend.cloud = {_geminiAccountKey: _geminiSecret};
    FlutterSecureStorage.setMockInitialValues({_torboxKey: _torboxToken});
    phone.unreadable = true;

    await OrvixAccountService.syncCredentialsIfSignedIn();

    expect(backend.cloud, {
      _geminiAccountKey: _geminiSecret,
      _torboxKey: _torboxToken,
    });
    expect(phone.values, isEmpty);
  });

  test('not signed in: an AI key stays on this device', () async {
    backend.user = null;
    phone.values[_geminiAccountKey] = _geminiSecret;
    final result =
        await OrvixAccountService.aiSubtitleKeySaved(AiSubtitleKeySlots.gemini);
    expect(result, ProviderCredentialSyncResult.localOnly);
    expect(backend.cloud, isEmpty);
  });

  test('KeyVaultCredentialStore round-trips through the vault', () async {
    final support = await Directory.systemTemp.createTemp('orvix_ai_sync_');
    addTearDown(() => support.delete(recursive: true));
    final secure = _MemorySecure();
    KeyVault vault() => KeyVault(
          secure: secure,
          appSupportDirectory: () async => support,
          posix: false,
        );
    final store = KeyVaultCredentialStore(vault: vault);
    await vault().write(AiSubtitleKeySlots.gemini, _geminiSecret);

    expect(await store.readAll(), {_geminiAccountKey: _geminiSecret});
    await store.write(_openRouterAccountKey, _openRouterSecret);
    expect(await vault().read('provider.openrouter'), _openRouterSecret);
    expect(() => store.write(_torboxKey, 'x'), throwsArgumentError);
  });

  test('the V2 kill switch never syncs; the V2 settings still do', () async {
    SharedPreferences.setMockInitialValues({
      V2EnginePreferences.engineEnabledKey: true,
      V2EnginePreferences.providerKey: 'gemini',
      V2EnginePreferences.toneKey: 'formal',
    });
    await OrvixAccountService.pushLocalStateIfSignedIn();
    final preferences = backend.savedState!['preferences'] as Map;
    expect(
        preferences.containsKey(V2EnginePreferences.engineEnabledKey), isFalse);
    expect(preferences[V2EnginePreferences.toneKey], 'formal');

    // The provider travels with its key: here a device would only ever take
    // it over when it had none, and never the model that belongs to it.
    expect(preferences.containsKey(V2EnginePreferences.providerKey), isFalse);
    await OrvixAccountService.syncCredentialsIfSignedIn();
    expect(backend.cloud, {
      'orvix.ai_subtitles.v2.provider_choice': '{"provider":"gemini"}',
    });
  });

  test('debrid connect still uploads only debrid keys', () async {
    FlutterSecureStorage.setMockInitialValues({_torboxKey: _torboxToken});
    final result =
        await OrvixAccountService.providerConnected(CloudProvider.torbox);
    expect(result, ProviderCredentialSyncResult.synced);
    expect(backend.cloud, {_torboxKey: _torboxToken});
  });
}
