import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/secrets/key_vault.dart';

const String fakeKey = 'AIzaSyFAKE-orvix-vault-key-0000000000000';

class MemoryStore implements SecureStoreAdapter {
  final Map<String, String> values = <String, String>{};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

/// Behaves like an ad-hoc signed macOS build without keychain entitlement.
class MissingEntitlementStore implements SecureStoreAdapter {
  PlatformException get _error => PlatformException(
      code: '-34018',
      message: 'A required entitlement isn\'t present. $fakeKey');

  @override
  Future<void> delete(String key) async => throw _error;

  @override
  Future<String?> read(String key) async => throw _error;

  @override
  Future<void> write(String key, String value) async => throw _error;
}

/// Accepts writes but returns something else on read.
class LossyStore extends MemoryStore {
  @override
  Future<String?> read(String key) async => null;
}

void main() {
  late Directory support;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('orvix_key_vault_');
  });

  tearDown(() async {
    if (await support.exists()) await support.delete(recursive: true);
  });

  File keysFile() => File('${support.path}/ai_subtitles/keys.json');

  KeyVault vault(SecureStoreAdapter secure) => KeyVault(
        secure: secure,
        appSupportDirectory: () async => support,
        posix: true,
      );

  test('uses secure storage when it round-trips', () async {
    final store = MemoryStore();
    final keys = vault(store);
    expect(keys.backend, isNull);
    expect(await keys.write('provider.gemini', fakeKey),
        KeyStorageBackend.secureStorage);
    expect(keys.backend, KeyStorageBackend.secureStorage);
    expect(store.values, <String, String>{
      'orvix.ai_subtitles.v2.provider.gemini': fakeKey,
    });
    expect(await keys.read('provider.gemini'), fakeKey);
    expect(await keysFile().exists(), isFalse);

    await keys.delete('provider.gemini');
    expect(await keys.read('provider.gemini'), isNull);
    expect(store.values, isEmpty);
  });

  test('falls back to a 0600 private file on -34018', () async {
    final keys = vault(MissingEntitlementStore());
    expect(await keys.write('provider.gemini', fakeKey),
        KeyStorageBackend.privateAppFile);
    expect(keys.backend, KeyStorageBackend.privateAppFile);
    expect(keys.lastSecureError, '-34018');
    expect(keys.lastSecureError, isNot(contains(fakeKey)));

    final file = keysFile();
    expect(await file.exists(), isTrue);
    expect(jsonDecode(await file.readAsString()), <String, String>{
      'orvix.ai_subtitles.v2.provider.gemini': fakeKey,
    });
    if (!Platform.isWindows) {
      expect((await file.stat()).mode & 0x1FF, 0x180, reason: 'mode 0600');
      expect((await file.parent.stat()).mode & 0x1FF, 0x1C0,
          reason: 'mode 0700');
    }
    final leftovers =
        await file.parent.list().map((e) => e.uri.pathSegments.last).toList();
    expect(leftovers, <String>['keys.json']);

    expect(await keys.read('provider.gemini'), fakeKey);
    await keys.write('provider.groq', 'gsk_fake_value_123');
    expect(await keys.read('provider.groq'), 'gsk_fake_value_123');

    await keys.delete('provider.gemini');
    expect(await keys.read('provider.gemini'), isNull);
    await keys.delete('provider.groq');
    expect(await file.exists(), isFalse);
  });

  test('restricts the temporary file before the secret is written', () async {
    final calls = <String>[];
    final keys = KeyVault(
      secure: MissingEntitlementStore(),
      appSupportDirectory: () async => support,
      posix: true,
      setPermissions: (path, mode) async {
        final name = path.split(Platform.pathSeparator).last;
        final contents =
            await File(path).exists() ? await File(path).readAsString() : '';
        calls.add('$mode ${name.startsWith('keys.json.tmp-') ? 'temp' : name} '
            '${contents.contains(fakeKey) ? 'secret' : 'empty'}');
      },
    );
    await keys.write('provider.gemini', fakeKey);
    expect(calls, <String>[
      '700 ai_subtitles empty',
      '600 temp empty',
      '600 keys.json secret',
    ]);
  });

  test('falls back when the read-back differs', () async {
    final keys = vault(LossyStore());
    expect(await keys.write('provider.gemini', fakeKey),
        KeyStorageBackend.privateAppFile);
    expect(keys.lastSecureError, 'read-back mismatch');
    expect(await keys.read('provider.gemini'), fakeKey);
  });

  test('moves a key back to secure storage once it works', () async {
    await vault(MissingEntitlementStore())
        .write('provider.gemini', 'old-value-1');
    expect(await keysFile().exists(), isTrue);

    final store = MemoryStore();
    final keys = vault(store);
    expect(await keys.read('provider.gemini'), 'old-value-1');
    expect(await keys.write('provider.gemini', fakeKey),
        KeyStorageBackend.secureStorage);
    expect(await keysFile().exists(), isFalse);
    expect(await keys.read('provider.gemini'), fakeKey);
  });

  test('rejects invalid slots and treats an empty value as delete', () async {
    final store = MemoryStore();
    final keys = vault(store);
    expect(() => keys.write('../x', 'v'), throwsArgumentError);
    expect(() => keys.read(''), throwsArgumentError);
    await keys.write('provider.gemini', fakeKey);
    await keys.write('provider.gemini', '');
    expect(await keys.read('provider.gemini'), isNull);
  });

  test('ignores a corrupt fallback file', () async {
    await keysFile().parent.create(recursive: true);
    await keysFile().writeAsString('{not json');
    final keys = vault(MissingEntitlementStore());
    expect(await keys.read('provider.gemini'), isNull);
    await keys.write('provider.gemini', fakeKey);
    expect(await keys.read('provider.gemini'), fakeKey);
  });
}
