import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../../services/secure_storage_factory.dart';
import '../store/store_files.dart';

/// Where API keys are actually kept.
enum KeyStorageBackend {
  /// The platform keychain or keystore.
  secureStorage,

  /// A private file in the app support folder (`0600` on POSIX), used when
  /// the keychain is unavailable, for example on ad-hoc signed macOS builds
  /// (`errSecMissingEntitlement`, -34018). The UI must say so.
  privateAppFile,
}

/// The few secure-storage calls the vault needs. Lets tests run without an
/// OS keychain.
abstract interface class SecureStoreAdapter {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// [SecureStoreAdapter] over `flutter_secure_storage`, using only
/// `read`, `write` and `delete` with a `key` (and `value`), which have the
/// same signatures in 10.3.4 (Legacy iOS) and 11.x.
class FlutterSecureStoreAdapter implements SecureStoreAdapter {
  FlutterSecureStoreAdapter([FlutterSecureStorage? storage])
      : _storage = storage ?? createOrvixSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Sets POSIX permissions on a path, for example `600`.
typedef PermissionSetter = Future<void> Function(String path, String mode);

/// Stores API keys for the V2 providers.
///
/// A write goes to secure storage and is read back and compared. If secure
/// storage throws (a `PlatformException` such as -34018 on macOS) or the
/// read-back differs, the key is written instead to
/// `<AppSupport>/ai_subtitles/keys.json`, created `0600` (directory `0700`)
/// on macOS and Linux before any secret is written to it, and [backend]
/// reports [KeyStorageBackend.privateAppFile].
///
/// Reads try secure storage first, then the file. Keys are namespaced
/// under `orvix.ai_subtitles.v2.`. Values are never logged.
class KeyVault {
  KeyVault({
    SecureStoreAdapter? secure,
    Future<Directory> Function()? appSupportDirectory,
    PermissionSetter? setPermissions,
    bool? posix,
  })  : _secure = secure ?? FlutterSecureStoreAdapter(),
        _appSupport = appSupportDirectory ?? getApplicationSupportDirectory,
        _setPermissions = setPermissions ?? _chmod,
        _posix = posix ?? (Platform.isMacOS || Platform.isLinux);

  static const String namespace = 'orvix.ai_subtitles.v2.';

  final SecureStoreAdapter _secure;
  final Future<Directory> Function() _appSupport;
  final PermissionSetter _setPermissions;
  final bool _posix;

  KeyStorageBackend? _backend;
  String? _lastSecureError;

  /// The backend used by the last successful write, or null before one.
  KeyStorageBackend? get backend => _backend;

  /// The error code of the last secure-storage failure (for example
  /// `-34018`), for diagnostics. Never contains a key.
  String? get lastSecureError => _lastSecureError;

  static final RegExp _slot = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

  String _key(String slot) {
    if (!_slot.hasMatch(slot)) {
      throw ArgumentError.value(slot, 'slot', 'invalid key slot');
    }
    return '$namespace$slot';
  }

  /// Stores [value] under [slot] and returns where it went.
  Future<KeyStorageBackend> write(String slot, String value) async {
    final key = _key(slot);
    if (value.isEmpty) {
      await delete(slot);
      return _backend ?? KeyStorageBackend.secureStorage;
    }
    var secureOk = false;
    try {
      await _secure.write(key, value);
      final readBack = await _secure.read(key);
      secureOk = readBack == value;
      if (!secureOk) _lastSecureError = 'read-back mismatch';
    } catch (error) {
      _lastSecureError = _errorCode(error);
    }
    if (secureOk) {
      await _removeFromFile(key);
      return _backend = KeyStorageBackend.secureStorage;
    }
    try {
      await _secure.delete(key);
    } catch (_) {
      // The keychain is unusable; nothing to clean up there.
    }
    await _writeToFile(key, value);
    return _backend = KeyStorageBackend.privateAppFile;
  }

  /// The value stored under [slot], or null.
  Future<String?> read(String slot) async {
    final key = _key(slot);
    try {
      final value = await _secure.read(key);
      if (value != null && value.isNotEmpty) return value;
    } catch (error) {
      _lastSecureError = _errorCode(error);
    }
    final file = await _readFile();
    final value = file[key];
    return value is String && value.isNotEmpty ? value : null;
  }

  /// Like [read] for the account credential sync: the private file is read
  /// only when secure storage itself fails (as on unsigned Macs), so the
  /// sync never touches the file system on devices with a working keychain.
  Future<String?> readForSync(String slot) async {
    final key = _key(slot);
    try {
      final value = await _secure.read(key);
      return value != null && value.isNotEmpty ? value : null;
    } catch (error) {
      _lastSecureError = _errorCode(error);
    }
    final value = (await _readFile())[key];
    return value is String && value.isNotEmpty ? value : null;
  }

  /// Where the value under [slot] is kept, or null when there is none.
  /// Reads only; for the settings screen's storage badge.
  Future<KeyStorageBackend?> locate(String slot) async {
    final key = _key(slot);
    try {
      final value = await _secure.read(key);
      if (value != null && value.isNotEmpty) {
        return KeyStorageBackend.secureStorage;
      }
    } catch (error) {
      _lastSecureError = _errorCode(error);
    }
    final value = (await _readFile())[key];
    return value is String && value.isNotEmpty
        ? KeyStorageBackend.privateAppFile
        : null;
  }

  /// Removes [slot] from both backends.
  Future<void> delete(String slot) async {
    final key = _key(slot);
    try {
      await _secure.delete(key);
    } catch (error) {
      _lastSecureError = _errorCode(error);
    }
    await _removeFromFile(key);
  }

  static String _errorCode(Object error) {
    // Keep only the code, never the message.
    if (error is PlatformException &&
        RegExp(r'^[A-Za-z0-9_.-]{1,40}$').hasMatch(error.code)) {
      return error.code;
    }
    return error.runtimeType.toString();
  }

  Future<File> _file() async {
    final base = await _appSupport();
    return File('${base.path}/ai_subtitles/keys.json');
  }

  Future<Map<String, dynamic>> _readFile() async {
    try {
      final file = await _file();
      if (!await file.exists()) return <String, dynamic>{};
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } on FormatException {
      return <String, dynamic>{};
    } on FileSystemException {
      return <String, dynamic>{};
    }
  }

  Future<void> _writeToFile(String key, String value) async {
    final entries = await _readFile();
    entries[key] = value;
    await _saveFile(entries);
  }

  Future<void> _removeFromFile(String key) async {
    final file = await _file();
    if (!await file.exists()) return;
    final entries = await _readFile();
    if (entries.remove(key) == null) return;
    if (entries.isEmpty) {
      await file.delete();
    } else {
      await _saveFile(entries);
    }
  }

  Future<void> _saveFile(Map<String, dynamic> entries) async {
    final file = await _file();
    final dir = file.parent;
    await dir.create(recursive: true);
    if (_posix) await _setPermissions(dir.path, '700');
    await writeFileAtomically(
      file,
      jsonEncode(entries),
      beforeWrite: _posix ? (temp) => _setPermissions(temp.path, '600') : null,
    );
    if (_posix) await _setPermissions(file.path, '600');
  }

  static Future<void> _chmod(String path, String mode) async {
    final result = await Process.run('chmod', <String>[mode, path]);
    if (result.exitCode != 0) {
      throw FileSystemException('could not restrict permissions', path);
    }
  }
}
