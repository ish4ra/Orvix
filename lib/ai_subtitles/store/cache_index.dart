import 'dart:convert';
import 'dart:io';

import 'store_files.dart';

/// Default byte budget for the whole AI subtitle cache.
const int kDefaultCacheBudgetBytes = 150 * 1024 * 1024;

/// Size and last use of one cached title.
class TitleUsage {
  const TitleUsage({required this.bytes, required this.lastUsed});

  final int bytes;

  /// Milliseconds since the epoch.
  final int lastUsed;

  Map<String, int> toJson() => <String, int>{
        'bytes': bytes,
        'lastUsed': lastUsed,
      };

  @override
  bool operator ==(Object other) =>
      other is TitleUsage && other.bytes == bytes && other.lastUsed == lastUsed;

  @override
  int get hashCode => Object.hash(bytes, lastUsed);

  @override
  String toString() => 'TitleUsage($bytes bytes, lastUsed $lastUsed)';
}

/// LRU bookkeeping for the cache root: `<root>/index.json` records
/// `{titles: {titleKey: {bytes, lastUsed}}}` and every title's data lives in
/// `<root>/<titleKey>/`.
///
/// [enforceBudget] evicts whole title directories, least recently used
/// first, until the total is within [budgetBytes]. It never evicts the
/// active title, even when that title alone is over budget.
///
/// The index is a cache of what is on disk: [rescan] rebuilds it, and an
/// unreadable `index.json` is treated as empty and rebuilt.
class CacheIndex {
  CacheIndex._(this.root, this.budgetBytes, this._clock);

  final Directory root;
  final int budgetBytes;
  final int Function() _clock;
  final Map<String, TitleUsage> _titles = <String, TitleUsage>{};

  static const String fileName = 'index.json';

  File get file => File('${root.path}/$fileName');

  /// Every indexed title, unmodifiable.
  Map<String, TitleUsage> get titles =>
      Map<String, TitleUsage>.unmodifiable(_titles);

  /// Loads the index and reconciles it with the title directories on disk.
  static Future<CacheIndex> open(
    Directory root, {
    int budgetBytes = kDefaultCacheBudgetBytes,
    int Function()? clock,
  }) async {
    if (budgetBytes < 0) {
      throw ArgumentError.value(budgetBytes, 'budgetBytes', 'must be >= 0');
    }
    final index = CacheIndex._(
      root,
      budgetBytes,
      clock ?? () => DateTime.now().millisecondsSinceEpoch,
    );
    await root.create(recursive: true);
    await index._load();
    await index.rescan();
    return index;
  }

  Future<void> _load() async {
    try {
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      final titles = decoded is Map ? decoded['titles'] : null;
      if (titles is! Map) return;
      titles.forEach((Object? key, Object? value) {
        if (key is! String || !isSafePathSegment(key) || value is! Map) return;
        final bytes = value['bytes'];
        final lastUsed = value['lastUsed'];
        if (bytes is int && lastUsed is int) {
          _titles[key] = TitleUsage(bytes: bytes, lastUsed: lastUsed);
        }
      });
    } on FormatException {
      _titles.clear();
    } on FileSystemException {
      _titles.clear();
    }
  }

  /// Re-measures every title directory, drops entries whose directory is
  /// gone, adds directories missing from the index (last used = their
  /// modification time) and saves the result.
  Future<void> rescan() async {
    final seen = <String>{};
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (!isSafePathSegment(name)) continue;
      seen.add(name);
      final bytes = await directorySizeBytes(entity);
      final known = _titles[name];
      final lastUsed = known?.lastUsed ??
          (await entity.stat()).modified.millisecondsSinceEpoch;
      _titles[name] = TitleUsage(bytes: bytes, lastUsed: lastUsed);
    }
    _titles.removeWhere((key, _) => !seen.contains(key));
    await _save();
  }

  /// Sum of the indexed title sizes.
  int get totalBytes =>
      _titles.values.fold<int>(0, (sum, usage) => sum + usage.bytes);

  Directory titleDirectory(String titleKey) {
    requireSafePathSegment(titleKey, 'titleKey');
    return Directory('${root.path}/$titleKey');
  }

  /// Marks [titleKey] as used now and re-measures its directory.
  Future<void> touch(String titleKey) async {
    final dir = titleDirectory(titleKey);
    final bytes = await directorySizeBytes(dir);
    _titles[titleKey] = TitleUsage(bytes: bytes, lastUsed: _clock());
    await _save();
  }

  /// Evicts least recently used titles until [totalBytes] is within
  /// [budgetBytes]. [activeTitleKey] is never evicted. Returns the evicted
  /// title keys, oldest first.
  Future<List<String>> enforceBudget({String? activeTitleKey}) async {
    final evicted = <String>[];
    if (totalBytes <= budgetBytes) return evicted;
    final candidates =
        _titles.entries.where((entry) => entry.key != activeTitleKey).toList()
          ..sort((a, b) {
            final byTime = a.value.lastUsed.compareTo(b.value.lastUsed);
            return byTime != 0 ? byTime : a.key.compareTo(b.key);
          });
    for (final candidate in candidates) {
      if (totalBytes <= budgetBytes) break;
      await _deleteTitle(candidate.key);
      evicted.add(candidate.key);
    }
    await _save();
    return evicted;
  }

  /// Deletes one title's cache (for example before a re-translate).
  Future<void> evictTitle(String titleKey) async {
    await _deleteTitle(titleKey);
    await _save();
  }

  /// Deletes every cached title and the index itself.
  Future<void> clearAll() async {
    for (final key in _titles.keys.toList()) {
      await _deleteTitle(key);
    }
    await for (final entity in root.list(followLinks: false)) {
      if (entity is Directory) {
        final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (isSafePathSegment(name)) await entity.delete(recursive: true);
      }
    }
    _titles.clear();
    if (await file.exists()) await file.delete();
  }

  Future<void> _deleteTitle(String titleKey) async {
    final dir = titleDirectory(titleKey);
    if (await dir.exists()) await dir.delete(recursive: true);
    _titles.remove(titleKey);
  }

  Future<void> _save() {
    final sortedKeys = _titles.keys.toList()..sort();
    return writeFileAtomically(
      file,
      jsonEncode(<String, Object>{
        'v': 1,
        'titles': <String, Object>{
          for (final key in sortedKeys) key: _titles[key]!.toJson(),
        },
      }),
    );
  }
}
