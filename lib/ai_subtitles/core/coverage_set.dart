/// Parts of a title, merged and sorted.
class CoverageSet {
  CoverageSet();

  CoverageSet.of(CoverageSet other) {
    _ranges.addAll(other._ranges);
  }

  final List<(Duration, Duration)> _ranges = <(Duration, Duration)>[];

  List<(Duration, Duration)> get ranges =>
      List<(Duration, Duration)>.unmodifiable(_ranges);

  bool get isEmpty => _ranges.isEmpty;

  /// Returns whether any of it is new.
  bool add(Duration from, Duration to) {
    if (to <= from || coveredUntil(from) >= to) return false;
    var start = from;
    var end = to;
    final kept = <(Duration, Duration)>[];
    for (final range in _ranges) {
      if (range.$2 < start || range.$1 > end) {
        kept.add(range);
      } else {
        if (range.$1 < start) start = range.$1;
        if (range.$2 > end) end = range.$2;
      }
    }
    kept.add((start, end));
    kept.sort((a, b) => a.$1.compareTo(b.$1));
    _ranges
      ..clear()
      ..addAll(kept);
    return true;
  }

  bool covers(Duration at) =>
      _ranges.any((range) => range.$1 <= at && at < range.$2);

  /// The end of the covered run containing [at], or [at] when uncovered.
  Duration coveredUntil(Duration at) {
    for (final range in _ranges) {
      if (range.$1 <= at && at < range.$2) return range.$2;
    }
    return at;
  }

  /// The start of the first covered part after [at], or null.
  Duration? nextCoveredAfter(Duration at) {
    for (final range in _ranges) {
      if (range.$1 > at) return range.$1;
    }
    return null;
  }
}
