/// A bounded, deterministic glossary of proper nouns and their accepted
/// Sinhala spelling, built from accepted translations so that names stay
/// consistent from batch to batch.
///
/// Names are found in the English as capitalized words that do not start a
/// sentence (or that were already seen mid-sentence). For each name the
/// glossary counts the Sinhala words of the accepted translations that
/// contain it, and accepts the longest word stem (Sinhala adds case
/// endings to names) that appears in at least [minSupport] of them and in
/// at least [minShare] of them. A cue that is only the name
/// (`Walter!` → `වෝල්ටර්!`) is accepted at once. Pinned entries ([pin])
/// always win.
///
/// At most [maxEntries] names are kept for the prompt: pinned ones first,
/// then the most often seen, ties by first appearance.
class Glossary {
  Glossary({
    this.maxEntries = 40,
    this.minSupport = 3,
    this.minShare = 0.75,
    this.maxTrackedNames = 400,
  });

  final int maxEntries;
  final int minSupport;
  final double minShare;

  /// Upper bound on names being tracked, to bound memory on long titles.
  final int maxTrackedNames;

  final Map<String, String> _pinned = <String, String>{};
  final Map<String, _NameStats> _names = <String, _NameStats>{};
  final Set<String> _midSentenceNames = <String>{};
  int _order = 0;

  static final RegExp _word = RegExp(r"[A-Za-z][A-Za-z'’\-]*");
  static final RegExp _sinhalaWord = RegExp('[඀-෿‌‍]+');
  static final RegExp _sentenceEnd = RegExp(r'[.!?…]["”’)\]]*$');

  static const Set<String> _notNames = <String>{
    'I',
    'I\'m',
    'I\'ll',
    'I\'ve',
    'I\'d',
    'OK',
    'Okay',
    'Mr',
    'Mrs',
    'Ms',
    'Dr',
    'Sir',
    'Madam',
    'Mom',
    'Dad',
    'God',
    'Oh',
    'Hey',
    'Yes',
    'No',
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
    'English',
  };

  /// Adds a fixed entry that is always kept, for example from the user.
  void pin(String sourceName, String sinhala) {
    final name = sourceName.trim();
    final si = sinhala.trim();
    if (name.isEmpty || si.isEmpty) return;
    _pinned[name] = si;
  }

  /// Proper-noun candidates in [english], in order of appearance.
  List<String> namesIn(String english) {
    final names = <String>[];
    var sentenceStart = true;
    for (final rawToken in english.split(RegExp(r'\s+'))) {
      if (rawToken.isEmpty) continue;
      final match = _word.firstMatch(rawToken);
      if (match != null) {
        final word = match.group(0)!.replaceAll(RegExp(r"['’]s$"), '');
        final capitalized = word.length >= 2 &&
            _isUpper(word.codeUnitAt(0)) &&
            word.substring(1) != word.substring(1).toUpperCase();
        if (capitalized && !_notNames.contains(word)) {
          if (!sentenceStart) {
            _midSentenceNames.add(word);
            names.add(word);
          } else if (_midSentenceNames.contains(word) ||
              _pinned.containsKey(word)) {
            names.add(word);
          }
        }
      }
      sentenceStart = _sentenceEnd.hasMatch(rawToken) || rawToken == '-';
    }
    return names;
  }

  static bool _isUpper(int unit) => unit >= 0x41 && unit <= 0x5A;

  /// Learns from one accepted translation.
  void observe(String english, String sinhala) {
    final siWords = _sinhalaWord
        .allMatches(sinhala)
        .map((m) => m.group(0)!)
        .toList(growable: false);
    if (siWords.isEmpty) return;

    final trimmed = english.trim();
    final soleName = _word.firstMatch(trimmed);
    final isSoleName = soleName != null &&
        soleName.start == 0 &&
        RegExp(r'^[\s.!?,…]*$').hasMatch(trimmed.substring(soleName.end)) &&
        soleName.group(0)!.length >= 2 &&
        _isUpper(soleName.group(0)!.codeUnitAt(0)) &&
        !_notNames.contains(soleName.group(0));
    if (isSoleName && siWords.length == 1) {
      final name = soleName.group(0)!;
      _midSentenceNames.add(name);
      final stats = _statsFor(name);
      if (stats != null) {
        stats.direct = siWords.single;
        stats.occurrences++;
      }
      return;
    }

    final stems = <String>{for (final word in siWords) ..._stemsOf(word)};
    for (final name in namesIn(english).toSet()) {
      final stats = _statsFor(name);
      if (stats == null) continue;
      stats.occurrences++;
      for (final stem in stems) {
        stats.stemCounts[stem] = (stats.stemCounts[stem] ?? 0) + 1;
      }
    }
  }

  _NameStats? _statsFor(String name) {
    final existing = _names[name];
    if (existing != null) return existing;
    if (_names.length >= maxTrackedNames) return null;
    return _names[name] = _NameStats(_order++);
  }

  /// Every prefix of [word] of at least two code points that does not end
  /// in a joiner. Sinhala adds case endings to names (ජෙසීට, ජෙසීව), so
  /// the name is the longest prefix shared by most of its occurrences.
  static Iterable<String> _stemsOf(String word) sync* {
    final runes = word.runes.toList(growable: false);
    for (var length = 2; length <= runes.length; length++) {
      final last = runes[length - 1];
      if (last == 0x200D || last == 0x200C) continue;
      yield String.fromCharCodes(runes, 0, length);
    }
  }

  String? _accepted(_NameStats stats) {
    if (stats.direct != null) return stats.direct;
    if (stats.occurrences < minSupport) return null;
    String? best;
    var bestCount = 0;
    stats.stemCounts.forEach((stem, count) {
      if (count < minSupport || count / stats.occurrences < minShare) return;
      final current = best;
      final better = current == null ||
          stem.length > current.length ||
          (stem.length == current.length &&
              (count > bestCount ||
                  (count == bestCount && stem.compareTo(current) < 0)));
      if (better) {
        best = stem;
        bestCount = count;
      }
    });
    final chosen = best;
    if (chosen == null) return null;
    // A stem that shows up with other names as often (a common verb or
    // particle) is not this name.
    var elsewhere = 0;
    _names.forEach((other, otherStats) {
      if (identical(otherStats, stats)) return;
      elsewhere += otherStats.stemCounts[chosen] ?? 0;
    });
    if (elsewhere >= bestCount) return null;
    return chosen;
  }

  /// The accepted entries, bounded by [maxEntries]: pinned first, then by
  /// how often the name was seen, ties by first appearance.
  Map<String, String> get entries {
    final result = <String, String>{};
    final pinnedNames = _pinned.keys.toList()..sort();
    for (final name in pinnedNames) {
      if (result.length >= maxEntries) return result;
      result[name] = _pinned[name]!;
    }
    final learned = <MapEntry<String, _NameStats>>[
      for (final entry in _names.entries)
        if (!_pinned.containsKey(entry.key) && _accepted(entry.value) != null)
          entry,
    ]..sort((a, b) {
        final byCount = b.value.occurrences.compareTo(a.value.occurrences);
        return byCount != 0 ? byCount : a.value.order.compareTo(b.value.order);
      });
    for (final entry in learned) {
      if (result.length >= maxEntries) break;
      result[entry.key] = _accepted(entry.value)!;
    }
    return result;
  }

  /// Entries relevant to [englishTexts] (names that occur in them), for a
  /// lean prompt. Falls back to nothing when none occur.
  Map<String, String> relevantTo(Iterable<String> englishTexts) {
    final all = entries;
    if (all.isEmpty) return all;
    final joined = englishTexts.join('\n');
    return <String, String>{
      for (final entry in all.entries)
        if (RegExp('\\b${RegExp.escape(entry.key)}\\b').hasMatch(joined))
          entry.key: entry.value,
    };
  }
}

class _NameStats {
  _NameStats(this.order);

  final int order;
  int occurrences = 0;
  String? direct;
  final Map<String, int> stemCounts = <String, int>{};
}
