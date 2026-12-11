import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../core/normalized_cue.dart';
import 'store_files.dart';

/// How many previous English cues [contextHash] covers.
const int kJournalContextCues = 2;

/// A short deterministic hash of the English cues just before a cue (at most
/// the last [kJournalContextCues] of [previousEnglish]), each passed through
/// [normalizeForKey]. The same line can be translated differently in
/// different contexts; this tells those translations apart.
String contextHash(List<String> previousEnglish) {
  final start = previousEnglish.length > kJournalContextCues
      ? previousEnglish.length - kJournalContextCues
      : 0;
  final context = <String>[
    for (var i = start; i < previousEnglish.length; i++)
      normalizeForKey(previousEnglish[i]),
  ];
  final digest = sha1.convert(utf8.encode(jsonEncode(context))).toString();
  return digest.substring(0, 12);
}

/// One translated cue as stored in the journal.
class JournalEntry {
  const JournalEntry({
    required this.textKey,
    required this.contextHash,
    required this.sinhala,
    this.epochMs = 0,
  });

  /// [NormalizedCue.textKey] of the English cue.
  final String textKey;

  /// [contextHash] of the cues before it.
  final String contextHash;

  /// The accepted translation, lines joined by `\n`.
  final String sinhala;

  /// When the entry was committed, in milliseconds since the epoch.
  final int epochMs;

  Map<String, Object> toJson() => <String, Object>{
        'k': textKey,
        'c': contextHash,
        'si': sinhala,
        't': epochMs,
      };

  /// Parses one journal record, or returns null when it is not one.
  static JournalEntry? tryParse(String line) {
    if (line.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map) return null;
      final k = decoded['k'];
      final c = decoded['c'];
      final si = decoded['si'];
      final t = decoded['t'];
      if (k is! String || k.isEmpty || c is! String || si is! String) {
        return null;
      }
      if (si.isEmpty) return null;
      return JournalEntry(
        textKey: k,
        contextHash: c,
        sinhala: si,
        epochMs: t is int ? t : 0,
      );
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is JournalEntry &&
      other.textKey == textKey &&
      other.contextHash == contextHash &&
      other.sinhala == sinhala &&
      other.epochMs == epochMs;

  @override
  int get hashCode => Object.hash(textKey, contextHash, sinhala, epochMs);
}

/// Which journal lookup rule produced a hit, best first.
enum JournalMatch {
  /// Same text and same context, in this journal.
  exact,

  /// Same text in another context, in this journal.
  textOnly,

  /// Same text and context in an older model or prompt journal.
  olderExact,

  /// Same text in an older model or prompt journal.
  olderTextOnly,
}

/// A cached translation found by [TranslationJournal.lookup].
class JournalHit {
  const JournalHit(this.sinhala, this.match);

  final String sinhala;
  final JournalMatch match;

  @override
  String toString() => 'JournalHit(${match.name})';
}

class _Memory {
  final Map<String, String> exact = <String, String>{};
  final Map<String, String> byText = <String, String>{};

  void add(JournalEntry entry) {
    exact['${entry.textKey}|${entry.contextHash}'] = entry.sinhala;
    byText[entry.textKey] = entry.sinhala;
  }

  String? exactFor(String textKey, String ctx) => exact['$textKey|$ctx'];
}

/// Append-only, crash-safe JSONL translation memory for one title, target
/// language, provider/model and prompt version.
///
/// The file is `<root>/<titleKey>/tm.<target>.<providerModelHash>.<promptVersion>.jsonl`.
/// Each line is `{"k": textKey, "c": ctxHash, "si": "...", "t": epochMs}`.
///
/// Lookups use the English text only (never timing), so a retimed copy or
/// another source with the same lines reuses earlier translations:
/// 1. the same `(textKey, ctxHash)`;
/// 2. any entry with the same `textKey` in this journal;
/// 3. with [open]'s `includeOlderVersions`, the same two rules in other
///    journals of the same title and target (older models or prompts),
///    which are only read, never written.
///
/// Every [commitBatch] is flushed before it completes. On load, a torn or
/// corrupt line is skipped; a torn last line (a crash mid-append) is cut off
/// so the next append starts on a fresh line.
class TranslationJournal {
  TranslationJournal._(this.file, this._clock);

  /// The journal file this instance appends to.
  final File file;
  final int Function() _clock;
  final _Memory _own = _Memory();
  final _Memory _older = _Memory();
  int _entries = 0;
  int _skippedLines = 0;
  Future<void> _pending = Future<void>.value();

  /// Number of records loaded or committed through this instance.
  int get length => _entries;

  /// Lines skipped while loading because they were torn or corrupt.
  int get skippedLines => _skippedLines;

  /// The journal file name for these parameters.
  static String fileNameFor({
    required String target,
    required String providerModelHash,
    required String promptVersion,
  }) {
    requireSafePathSegment(target, 'target');
    requireSafePathSegment(providerModelHash, 'providerModelHash');
    requireSafePathSegment(promptVersion, 'promptVersion');
    return 'tm.$target.$providerModelHash.$promptVersion.jsonl';
  }

  /// A short stable hash identifying a provider and model, for the file
  /// name: the first 12 hex characters of SHA-1 over `provider|model`.
  static String providerModelHash(String provider, String model) =>
      sha1.convert(utf8.encode('$provider|$model')).toString().substring(0, 12);

  /// Opens (creating if needed) the journal and loads it into memory.
  static Future<TranslationJournal> open({
    required Directory root,
    required String titleKey,
    required String target,
    required String providerModelHash,
    required String promptVersion,
    bool includeOlderVersions = false,
    int Function()? clock,
  }) async {
    requireSafePathSegment(titleKey, 'titleKey');
    final name = fileNameFor(
      target: target,
      providerModelHash: providerModelHash,
      promptVersion: promptVersion,
    );
    final titleDir = Directory('${root.path}/$titleKey');
    await titleDir.create(recursive: true);
    final journal = TranslationJournal._(
      File('${titleDir.path}/$name'),
      clock ?? () => DateTime.now().millisecondsSinceEpoch,
    );
    await journal._loadOwn();
    if (includeOlderVersions) {
      await journal._loadOlder(titleDir, target, name);
    }
    return journal;
  }

  Future<void> _loadOwn() async {
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return;
    final lastNewline = bytes.lastIndexOf(0x0A);
    final completeLength = lastNewline + 1;
    _readLines(bytes.sublist(0, completeLength), _own, countEntries: true);
    if (completeLength == bytes.length) return;

    // The last line has no newline: the app stopped mid-append. Keep it if
    // it is a whole record, otherwise cut it off.
    final tail =
        utf8.decode(bytes.sublist(completeLength), allowMalformed: true);
    final entry = JournalEntry.tryParse(tail);
    final handle = await file.open(mode: FileMode.append);
    try {
      if (entry != null) {
        _own.add(entry);
        _entries++;
        await handle.writeFrom(const <int>[0x0A]);
      } else {
        _skippedLines++;
        await handle.truncate(completeLength);
      }
      await handle.flush();
    } finally {
      await handle.close();
    }
  }

  void _readLines(List<int> bytes, _Memory into, {required bool countEntries}) {
    final text = utf8.decode(bytes, allowMalformed: true);
    for (final line in const LineSplitter().convert(text)) {
      if (line.trim().isEmpty) continue;
      final entry = JournalEntry.tryParse(line);
      if (entry == null) {
        if (countEntries) _skippedLines++;
        continue;
      }
      into.add(entry);
      if (countEntries) _entries++;
    }
  }

  Future<void> _loadOlder(
      Directory titleDir, String target, String ownName) async {
    final prefix = 'tm.$target.';
    final others = <File>[];
    await for (final entity in titleDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (name == ownName ||
          !name.startsWith(prefix) ||
          !name.endsWith('.jsonl')) {
        continue;
      }
      others.add(entity);
    }
    // Oldest first, so the most recently written journal wins a conflict.
    final stamped = <MapEntry<File, DateTime>>[];
    for (final other in others) {
      stamped.add(MapEntry<File, DateTime>(other, await other.lastModified()));
    }
    stamped.sort((a, b) {
      final byTime = a.value.compareTo(b.value);
      return byTime != 0 ? byTime : a.key.path.compareTo(b.key.path);
    });
    for (final other in stamped) {
      try {
        _readLines(await other.key.readAsBytes(), _older, countEntries: false);
      } on FileSystemException {
        // An unreadable older journal is just not used.
      }
    }
  }

  /// The best cached translation for [textKey] in context [ctxHash].
  JournalHit? lookup(String textKey, String ctxHash) {
    final exact = _own.exactFor(textKey, ctxHash);
    if (exact != null) return JournalHit(exact, JournalMatch.exact);
    final text = _own.byText[textKey];
    if (text != null) return JournalHit(text, JournalMatch.textOnly);
    final olderExact = _older.exactFor(textKey, ctxHash);
    if (olderExact != null) {
      return JournalHit(olderExact, JournalMatch.olderExact);
    }
    final olderText = _older.byText[textKey];
    if (olderText != null) {
      return JournalHit(olderText, JournalMatch.olderTextOnly);
    }
    return null;
  }

  /// Appends [entries] as one write and flushes it. Entries without a time
  /// get the journal clock's. Commits are applied in call order.
  Future<void> commitBatch(Iterable<JournalEntry> entries) {
    final stamped = <JournalEntry>[];
    for (final entry in entries) {
      if (entry.textKey.isEmpty || entry.sinhala.isEmpty) continue;
      stamped.add(entry.epochMs != 0
          ? entry
          : JournalEntry(
              textKey: entry.textKey,
              contextHash: entry.contextHash,
              sinhala: entry.sinhala,
              epochMs: _clock(),
            ));
    }
    if (stamped.isEmpty) return _pending;
    final next = _pending.then((_) => _append(stamped));
    // Keep the queue alive after a failed write; the caller still sees it.
    _pending = next.catchError((Object _) {});
    return next;
  }

  Future<void> _append(List<JournalEntry> entries) async {
    final buffer = StringBuffer();
    for (final entry in entries) {
      buffer
        ..write(jsonEncode(entry.toJson()))
        ..write('\n');
    }
    final handle = await file.open(mode: FileMode.append);
    try {
      await handle.writeFrom(utf8.encode(buffer.toString()));
      await handle.flush();
    } finally {
      await handle.close();
    }
    for (final entry in entries) {
      _own.add(entry);
      _entries++;
    }
  }

  /// Completes when every commit started so far has been written.
  Future<void> flush() => _pending;
}
