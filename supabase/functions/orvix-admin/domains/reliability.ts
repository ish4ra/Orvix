// Errors grouped into issues (same type and message apart from ids and
// numbers, see orvix_cc_error_fingerprint), with the platforms and versions
// each issue affects, when it first appeared, and a daily series.
// Messages and stacks were redacted by orvix-telemetry before storage.

import { type Section } from "../core/section.ts";
import { parseTime } from "../core/time.ts";
import type { DbErrorGroup, DbErrors } from "../data/rpc_types.ts";

/// An issue first seen this recently is flagged as new (possible regression).
export const NEW_ISSUE_DAYS = 7;

export type ErrorGroup = DbErrorGroup & { is_new: boolean };
export type Reliability = Omit<DbErrors, "groups"> & { groups: ErrorGroup[]; new_issue_days: number };

export function buildReliability(errors: Section<DbErrors>, now: number): Section<Reliability> {
  if (errors.status === "unavailable" || !errors.data) return errors as unknown as Section<Reliability>;
  const since = now - NEW_ISSUE_DAYS * 86400000;
  const groups = errors.data.groups.map((g) => ({ ...g, is_new: (parseTime(g.first_seen_at) ?? 0) >= since }));
  const issues = errors.data.groups_truncated
    ? [...errors.issues, { code: "truncated", severity: "warning" as const, message: "Only the 100 highest-impact issues are listed." }]
    : errors.issues;
  return {
    ...errors,
    status: errors.data.groups_truncated && errors.status === "ok" ? "partial" : errors.status,
    issues,
    data: { ...errors.data, groups, new_issue_days: NEW_ISSUE_DAYS },
  };
}
