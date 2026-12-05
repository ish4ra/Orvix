// The envelope every Control Center section travels in.
//
// A section carries its own status so the page can tell apart:
//   ok           measured, data is complete
//   partial      measured, but something was capped or missing (see issues)
//   stale        measured, but telemetry has not arrived for a long time, so
//                low numbers may mean "not reporting" rather than "not used"
//   unavailable  the source failed; `data` is null and must never be shown
//                as zero
// "Empty" is not a status: an ok section with zero rows means "0 observed".

export type SectionStatus = "ok" | "partial" | "stale" | "unavailable";

export type IssueSeverity = "info" | "warning" | "error";

export type Issue = {
  /// Stable machine code, e.g. "query_failed", "migration_missing", "truncated".
  code: string;
  severity: IssueSeverity;
  /// One sentence for the owner. Never contains secrets or raw errors.
  message: string;
};

export type Section<T> = {
  status: SectionStatus;
  data: T | null;
  issues: Issue[];
  /// Where the data came from, e.g. "database:orvix_cc_activity", "github:releases".
  sources: string[];
  /// When the underlying data was read (ISO).
  as_of: string | null;
};

export function ok<T>(data: T, sources: string[], asOf: string | null, issues: Issue[] = []): Section<T> {
  const partial = issues.some((issue) => issue.severity !== "info");
  return { status: partial ? "partial" : "ok", data, issues, sources, as_of: asOf };
}

export function unavailable<T>(sources: string[], issues: Issue[]): Section<T> {
  return { status: "unavailable", data: null, issues, sources, as_of: null };
}

/// Marks a section stale (keeps its data) unless it is already unavailable.
export function markStale<T>(section: Section<T>, issue: Issue): Section<T> {
  if (section.status === "unavailable") return section;
  return { ...section, status: "stale", issues: [...section.issues, issue] };
}

/// Combines the status of the parts a section was built from: unavailable
/// wins only when every part failed; otherwise a failed part makes it partial.
export function combine<T>(data: T, parts: Section<unknown>[], extra: Issue[] = []): Section<T> {
  const issues = [...parts.flatMap((part) => part.issues), ...extra];
  const sources = [...new Set(parts.flatMap((part) => part.sources))];
  const asOf = parts.map((part) => part.as_of).filter((v): v is string => !!v).sort()[0] ?? null;
  if (parts.length && parts.every((part) => part.status === "unavailable")) {
    return unavailable(sources, issues);
  }
  // Missing data (partial) outranks old data (stale); both stay in `issues`.
  let status: SectionStatus = "ok";
  if (parts.some((part) => part.status === "stale")) status = "stale";
  if (
    parts.some((part) => part.status === "unavailable" || part.status === "partial") ||
    extra.some((issue) => issue.severity !== "info")
  ) {
    status = "partial";
  }
  return { status, data, issues, sources, as_of: asOf };
}

export function isUsable<T>(section: Section<T>): section is Section<T> & { data: T } {
  return section.status !== "unavailable" && section.data !== null;
}
