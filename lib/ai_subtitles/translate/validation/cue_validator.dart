import '../../core/normalized_cue.dart';
import '../contract/line_protocol.dart';

/// One item that was sent for translation.
class SourceItem {
  const SourceItem({
    required this.id,
    required this.english,
    this.duration = Duration.zero,
    this.flags = CueFlags.none,
  });

  final String id;
  final String english;

  /// How long the cue is on screen, for the reading-speed check.
  final Duration duration;
  final CueFlags flags;
}

/// Why a translated item was rejected.
enum RejectReason {
  /// The id appeared more than once with different text.
  duplicateId,

  /// The item was missing from the reply.
  missing,

  /// Empty after trimming.
  empty,

  /// JSON, markdown or protocol text leaked into the translation.
  artifact,

  /// Too little Sinhala script for an English sentence.
  notSinhala,

  /// The English came back (nearly) unchanged.
  englishEcho,

  /// Much longer than the English, or more than three lines.
  tooLong,

  /// One word repeated in a loop.
  repetitionLoop,

  /// The same Sinhala came back for different English in one batch.
  alignmentSlip,

  /// Broken Unicode: replacement characters, lone surrogates, an orphan
  /// virama or a dangling joiner.
  invalidUnicode,
}

class AcceptedItem {
  const AcceptedItem(this.id, this.sinhala, {this.highCps = false});

  final String id;

  /// The translation, composed to NFC for Sinhala vowel signs.
  final String sinhala;

  /// Advisory: more than [CueValidator.highCpsThreshold] characters per
  /// second of screen time. Never a reason to reject.
  final bool highCps;

  @override
  String toString() => 'AcceptedItem($id${highCps ? ', highCps' : ''})';
}

class RejectedItem {
  const RejectedItem(this.id, this.reason);

  final String id;
  final RejectReason reason;

  @override
  String toString() => 'RejectedItem($id, ${reason.name})';
}

/// The result of validating one reply. Good items are in [accepted] and can
/// be committed straight away, whatever happened to the rest.
class ValidationReport {
  const ValidationReport({
    required this.accepted,
    required this.rejected,
    required this.unknownIds,
    required this.duplicateIds,
  });

  final List<AcceptedItem> accepted;

  /// Rejected and missing items; retry these.
  final List<RejectedItem> rejected;

  /// Ids in the reply that were never sent. Ignored.
  final List<String> unknownIds;

  /// Ids that appeared more than once in the reply.
  final List<String> duplicateIds;

  List<String> get missingIds => <String>[
        for (final item in rejected)
          if (item.reason == RejectReason.missing) item.id,
      ];

  bool get allAccepted => rejected.isEmpty;

  Map<String, String> get acceptedById => <String, String>{
        for (final item in accepted) item.id: item.sinhala,
      };
}

/// Deterministic per-item checks on a translated batch:
///
/// 1. ids map one to one: unknown ids are ignored, repeated ids with
///    different text are rejected, missing ids are reported;
/// 2. not empty, and no JSON, markdown or protocol artifacts;
/// 3. at least [minSinhalaShare] of the letters are Sinhala when the source
///    has at least three Latin words and is not exempt (names only, lyrics,
///    numbers or acronyms only);
/// 4. Latin-word Jaccard overlap with the English below [maxEchoJaccard];
/// 5. length at most `3 × English + 40` characters and at most 3 lines;
/// 6. no word repeated more than [maxRepeats] times in a row;
/// 7. no identical Sinhala for clearly different English items in one
///    batch (a sign that the model slipped by one item);
/// 8. valid Unicode: no U+FFFD or lone surrogates, no virama that does not
///    follow a Sinhala consonant, no virama + ZWJ left dangling at the end
///    of a word; split Sinhala vowel signs are composed to NFC, and valid
///    ZWJ conjuncts (ක්‍ර, ශ්‍රී, ක්‍ය) are kept as they are;
/// 9. timing is never touched (validation sees no times to change);
/// 10. [AcceptedItem.highCps] flags fast reading speed, without rejecting.
class CueValidator {
  const CueValidator({
    this.minSinhalaShare = 0.6,
    this.maxEchoJaccard = 0.6,
    this.maxRepeats = 6,
    this.maxLines = 3,
    this.highCpsThreshold = 25,
  });

  final double minSinhalaShare;
  final double maxEchoJaccard;
  final int maxRepeats;
  final int maxLines;
  final double highCpsThreshold;

  static final RegExp _latinWord = RegExp(r"[A-Za-z][A-Za-z'’]*");
  static final RegExp _letter = RegExp(r'\p{L}', unicode: true);
  static final RegExp _artifact = RegExp(
    r'```|^\s*[\[{]\s*"|"(?:id|si)"\s*:|^\s*\d{1,6}[a-z]?\s*[|｜]|'
    r'^\s*(?:ITEMS|BEFORE|AFTER|GLOSSARY|TITLE)\s*:|\*\*|^\s*#{1,6}\s',
    multiLine: true,
  );

  ValidationReport validate({
    required List<SourceItem> expected,
    required List<ParsedItem> received,
  }) {
    final byId = <String, SourceItem>{
      for (final item in expected) item.id.toLowerCase(): item,
    };
    final firstText = <String, String>{};
    final conflicting = <String>{};
    final duplicates = <String>[];
    final unknown = <String>[];
    for (final item in received) {
      if (!byId.containsKey(item.id)) {
        if (!unknown.contains(item.id)) unknown.add(item.id);
        continue;
      }
      final earlier = firstText[item.id];
      if (earlier == null) {
        firstText[item.id] = item.text;
      } else {
        if (!duplicates.contains(item.id)) duplicates.add(item.id);
        if (earlier != item.text) conflicting.add(item.id);
      }
    }

    final accepted = <AcceptedItem>[];
    final rejected = <RejectedItem>[];
    final candidates = <String, String>{};
    for (final source in expected) {
      final id = source.id.toLowerCase();
      final text = firstText[id];
      if (text == null) {
        rejected.add(RejectedItem(id, RejectReason.missing));
        continue;
      }
      if (conflicting.contains(id)) {
        rejected.add(RejectedItem(id, RejectReason.duplicateId));
        continue;
      }
      final composed = composeSinhala(text.trim());
      final reason = checkItem(source, composed);
      if (reason != null) {
        rejected.add(RejectedItem(id, reason));
      } else {
        candidates[id] = composed;
      }
    }

    final slipped = _alignmentSlips(byId, candidates);
    for (final source in expected) {
      final id = source.id.toLowerCase();
      final si = candidates[id];
      if (si == null) continue;
      if (slipped.contains(id)) {
        rejected.add(RejectedItem(id, RejectReason.alignmentSlip));
        continue;
      }
      accepted
          .add(AcceptedItem(id, si, highCps: isHighCps(si, source.duration)));
    }
    return ValidationReport(
      accepted: accepted,
      rejected: rejected,
      unknownIds: unknown,
      duplicateIds: duplicates,
    );
  }

  /// Checks 2 to 6 and 8 for one item; null when it passes.
  RejectReason? checkItem(SourceItem source, String si) {
    if (si.trim().isEmpty) return RejectReason.empty;
    if (_artifact.hasMatch(si)) return RejectReason.artifact;
    final unicode = unicodeProblem(si);
    if (unicode != null) return RejectReason.invalidUnicode;

    final englishWords = _latinWords(source.english);
    final exempt = isExempt(source);
    if (!exempt &&
        englishWords.length >= 3 &&
        sinhalaShare(si) < minSinhalaShare) {
      return RejectReason.notSinhala;
    }
    if (!exempt && englishWords.length >= 2) {
      final siWords = _latinWords(si);
      if (siWords.isNotEmpty &&
          jaccard(englishWords.toSet(), siWords.toSet()) >= maxEchoJaccard) {
        return RejectReason.englishEcho;
      }
    }
    if (si.length > 3 * source.english.length + 40) return RejectReason.tooLong;
    if (si.split('\n').length > maxLines) return RejectReason.tooLong;
    if (hasRepetitionLoop(si)) return RejectReason.repetitionLoop;
    return null;
  }

  /// Whether [source] may legitimately come back with little Sinhala:
  /// lyrics, only numbers or acronyms, or only capitalized names.
  static bool isExempt(SourceItem source) {
    if (source.flags.lyrics || source.english.contains(RegExp('[♪♫]'))) {
      return true;
    }
    final words = _latinWords(source.english);
    if (words.isEmpty) return true;
    if (!source.english.contains(RegExp('[a-z]'))) return true;
    const small = <String>{'of', 'the', 'and', 'de', 'van', 'von', 'la', 'da'};
    return words.every((word) =>
        small.contains(word) ||
        word.codeUnitAt(0) >= 0x41 && word.codeUnitAt(0) <= 0x5A);
  }

  static List<String> _latinWords(String text) => <String>[
        for (final match in _latinWord.allMatches(text)) match.group(0)!,
      ];

  /// Share of letters in [text] that are Sinhala (U+0D80–U+0DFF).
  static double sinhalaShare(String text) {
    var sinhala = 0;
    var letters = 0;
    for (final rune in text.runes) {
      if (rune >= 0x0D80 && rune <= 0x0DFF) {
        sinhala++;
        letters++;
      } else if (_letter.hasMatch(String.fromCharCode(rune))) {
        letters++;
      }
    }
    return letters == 0 ? 0 : sinhala / letters;
  }

  static double jaccard(Set<String> a, Set<String> b) {
    final la = a.map((w) => w.toLowerCase()).toSet();
    final lb = b.map((w) => w.toLowerCase()).toSet();
    final union = la.union(lb);
    if (union.isEmpty) return 0;
    return la.intersection(lb).length / union.length;
  }

  bool hasRepetitionLoop(String text) {
    String? previous;
    var run = 0;
    for (final token in text.split(RegExp(r'\s+'))) {
      final word = token.replaceAll(RegExp(r'[.,!?…;:]+$'), '');
      if (word.isEmpty) continue;
      if (word == previous) {
        run++;
        if (run > maxRepeats) return true;
      } else {
        previous = word;
        run = 1;
      }
    }
    return false;
  }

  /// Ids whose translation is identical to another item's while their
  /// English is clearly different. Short replies ("ඔව්.") are allowed to
  /// repeat.
  Set<String> _alignmentSlips(
    Map<String, SourceItem> sources,
    Map<String, String> candidates,
  ) {
    final groups = <String, List<String>>{};
    candidates.forEach((id, si) {
      final key =
          normalizeForKey(si).replaceAll(RegExp(r'[\s.,!?…]+'), ' ').trim();
      if (key.runes.length < 10) return;
      groups.putIfAbsent(key, () => <String>[]).add(id);
    });
    final slipped = <String>{};
    for (final ids in groups.values) {
      if (ids.length < 2) continue;
      for (var i = 0; i < ids.length; i++) {
        for (var j = i + 1; j < ids.length; j++) {
          final a = sources[ids[i]]!.english;
          final b = sources[ids[j]]!.english;
          final wa = _latinWords(a).toSet();
          final wb = _latinWords(b).toSet();
          final substantial = wa.length >= 3 || wb.length >= 3;
          if (substantial &&
              normalizeForKey(a).toLowerCase() !=
                  normalizeForKey(b).toLowerCase() &&
              jaccard(wa, wb) < 0.5) {
            slipped
              ..add(ids[i])
              ..add(ids[j]);
          }
        }
      }
    }
    return slipped;
  }

  bool isHighCps(String si, Duration duration) {
    if (duration <= Duration.zero) return false;
    final chars = si.runes
        .where((r) => r != 0x20 && r != 0x0A && r != 0x200D && r != 0x200C)
        .length;
    return chars / (duration.inMicroseconds / 1e6) > highCpsThreshold;
  }

  static bool _isConsonant(int rune) => rune >= 0x0D9A && rune <= 0x0DC6;

  /// Describes the first Unicode problem in [text], or null.
  static String? unicodeProblem(String text) {
    if (text.contains('�')) return 'replacement character';
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (unit >= 0xD800 && unit <= 0xDBFF) {
        if (i + 1 >= text.length) return 'lone surrogate';
        final next = text.codeUnitAt(i + 1);
        if (next < 0xDC00 || next > 0xDFFF) return 'lone surrogate';
        i++;
      } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
        return 'lone surrogate';
      }
    }
    final runes = text.runes.toList(growable: false);
    for (var i = 0; i < runes.length; i++) {
      if (runes[i] != 0x0DCA) continue;
      // A virama (al-lakuna) must sit on a consonant. Before Unicode 5.0 a
      // ZWJ could come first (C + ZWJ + virama), so allow that too.
      final prev = i > 0 ? runes[i - 1] : -1;
      final prev2 = i > 1 ? runes[i - 2] : -1;
      final onConsonant =
          _isConsonant(prev) || (prev == 0x200D && _isConsonant(prev2));
      if (!onConsonant) return 'orphan virama';
      // Virama + ZWJ asks to join the next consonant; with none it dangles.
      if (i + 1 < runes.length && runes[i + 1] == 0x200D) {
        final after = i + 2 < runes.length ? runes[i + 2] : -1;
        if (!_isConsonant(after)) return 'dangling joiner';
      }
    }
    return null;
  }

  /// Composes split Sinhala two-part vowel signs to their NFC code points
  /// (U+0DDA, U+0DDC, U+0DDD, U+0DDE). Other text is unchanged.
  static String composeSinhala(String text) {
    if (!text.contains('ෙ') && !text.contains('ො')) return text;
    return text
        .replaceAll('ෝ', 'ෝ')
        .replaceAll('ේ', 'ේ')
        .replaceAll('ො', 'ො')
        .replaceAll('ෝ', 'ෝ')
        .replaceAll('ෞ', 'ෞ');
  }
}
