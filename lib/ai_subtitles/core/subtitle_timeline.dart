import 'coverage_set.dart';
import 'normalized_cue.dart';

/// An immutable, time-sorted list of cues with fast lookup of what is on
/// screen at a given moment.
///
/// Cues are ordered by start time; cues that start together keep the order
/// they were given in. Cues may overlap: every cue that covers a moment is
/// returned, stacked in start order. A cue covers `[start, end)`.
class SubtitleTimeline {
  /// [read]: the parts of the title that [cues] come from, while the rest
  /// has not been read yet. Null for the whole title.
  SubtitleTimeline(Iterable<NormalizedCue> cues, {CoverageSet? read})
      : cues = List<NormalizedCue>.unmodifiable(_sorted(cues)),
        _read = read == null ? null : CoverageSet.of(read) {
    _maxEndUpTo = List<Duration>.filled(this.cues.length, Duration.zero);
    var maxEnd = Duration.zero;
    for (var i = 0; i < this.cues.length; i++) {
      if (this.cues[i].end > maxEnd) maxEnd = this.cues[i].end;
      _maxEndUpTo[i] = maxEnd;
    }
  }

  static final SubtitleTimeline empty =
      SubtitleTimeline(const <NormalizedCue>[]);

  final List<NormalizedCue> cues;
  final CoverageSet? _read;

  /// `_maxEndUpTo[i]` is the latest end among `cues[0..i]`. It never
  /// decreases, which lets a lookup stop walking back as soon as no earlier
  /// cue can still be showing.
  late final List<Duration> _maxEndUpTo;

  int get length => cues.length;
  bool get isEmpty => cues.isEmpty;
  bool get isNotEmpty => cues.isNotEmpty;

  /// Whether these are the lines of the whole title.
  bool get isComplete => _read == null;

  /// Until when every line from [at] on is known: [at] itself where nothing
  /// has been read, null when nothing is missing up to the end. Without a
  /// cue the title is silent up to then, and unknown after it.
  Duration? knownUntil(Duration at) => _read?.coveredUntil(at);

  /// How much of the title has been read, while it is not complete.
  Duration get readLength => (_read?.ranges ?? const <(Duration, Duration)>[])
      .fold(Duration.zero, (sum, range) => sum + (range.$2 - range.$1));

  /// The end of the last cue to finish, or zero when empty.
  Duration get endTime => cues.isEmpty ? Duration.zero : _maxEndUpTo.last;

  /// Index of the last cue starting at or before [at], or -1.
  int lastStartingAtOrBefore(Duration at) {
    var low = 0;
    var high = cues.length - 1;
    var index = -1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (cues[mid].start <= at) {
        index = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return index;
  }

  /// Cues showing at [position], in start order. A positive [offset] shows
  /// every cue later, a negative one earlier.
  List<NormalizedCue> cuesAt(
    Duration position, {
    Duration offset = Duration.zero,
  }) {
    final at = position - offset;
    if (cues.isEmpty || at < Duration.zero) return const <NormalizedCue>[];
    final last = lastStartingAtOrBefore(at);
    if (last < 0) return const <NormalizedCue>[];
    final showing = <NormalizedCue>[];
    for (var i = last; i >= 0 && _maxEndUpTo[i] > at; i--) {
      if (at < cues[i].end) showing.add(cues[i]);
    }
    if (showing.length < 2) return showing;
    return showing.reversed.toList(growable: false);
  }

  /// Lines showing at [position], cue by cue in start order. See [cuesAt].
  List<CueLine> linesAt(
    Duration position, {
    Duration offset = Duration.zero,
  }) {
    final showing = cuesAt(position, offset: offset);
    if (showing.isEmpty) return const <CueLine>[];
    if (showing.length == 1) return showing.first.lines;
    return <CueLine>[for (final cue in showing) ...cue.lines];
  }

  /// Cues that overlap `[from, to)`, in start order. Useful for prefetching
  /// the translation window ahead of playback.
  List<NormalizedCue> between(Duration from, Duration to) {
    if (cues.isEmpty || to <= from) return const <NormalizedCue>[];
    final last = lastStartingAtOrBefore(to - const Duration(microseconds: 1));
    final found = <NormalizedCue>[];
    for (var i = last; i >= 0 && _maxEndUpTo[i] > from; i--) {
      if (cues[i].end > from) found.add(cues[i]);
    }
    return found.reversed.toList(growable: false);
  }

  /// The first cue starting strictly after [at], or null.
  NormalizedCue? nextAfter(Duration at) {
    final index = lastStartingAtOrBefore(at) + 1;
    return index < cues.length ? cues[index] : null;
  }

  static List<NormalizedCue> _sorted(Iterable<NormalizedCue> input) {
    final indexed = input.toList(growable: false);
    final order = List<int>.generate(indexed.length, (i) => i);
    // List.sort is not guaranteed stable; the index breaks ties.
    order.sort((a, b) {
      final byStart = indexed[a].start.compareTo(indexed[b].start);
      return byStart != 0 ? byStart : a.compareTo(b);
    });
    return <NormalizedCue>[for (final i in order) indexed[i]];
  }
}
