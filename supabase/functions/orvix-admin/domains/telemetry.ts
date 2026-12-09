// Telemetry freshness: is data arriving at all? Every response carries it,
// and windowed sections are marked stale when nothing has arrived for hours,
// so "0 active" is never mistaken for "nobody uses Orvix" when the real
// cause is that telemetry stopped.

import { type Issue, markStale, type Section } from "../core/section.ts";
import { type Freshness, freshness, parseTime } from "../core/time.ts";
import type { DbHealth } from "../data/rpc_types.ts";

export function latestTelemetryAt(health: DbHealth): string | null {
  const times = Object.values(health.latest ?? {})
    .map((value) => parseTime(value))
    .filter((value): value is number => value !== null);
  return times.length ? new Date(Math.max(...times)).toISOString() : null;
}

export function telemetryFreshness(health: Section<DbHealth>, now: number): Freshness {
  if (health.status === "unavailable" || !health.data) return freshness(null, now, true);
  return freshness(latestTelemetryAt(health.data), now);
}

function formatAge(seconds: number): string {
  if (seconds < 3600) return `${Math.round(seconds / 60)} minutes`;
  if (seconds < 172800) return `${Math.round(seconds / 3600)} hours`;
  return `${Math.round(seconds / 86400)} days`;
}

/// For sections whose numbers depend on telemetry arriving recently.
export function applyFreshness<T>(section: Section<T>, fresh: Freshness): Section<T> {
  if (fresh.state === "stale" && fresh.age_seconds !== null) {
    return markStale(section, {
      code: "telemetry_stale",
      severity: "warning",
      message: `No telemetry has arrived for ${formatAge(fresh.age_seconds)}. Low counts may mean telemetry is not reaching the backend, not that Orvix is unused.`,
    });
  }
  if (fresh.state === "none" && section.status !== "unavailable") {
    const issue: Issue = {
      code: "no_telemetry",
      severity: "info",
      message: "No telemetry has been received yet; zero counts are not meaningful.",
    };
    return { ...section, issues: [...section.issues, issue] };
  }
  return section;
}
