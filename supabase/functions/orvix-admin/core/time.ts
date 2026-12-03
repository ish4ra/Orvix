// Time semantics shared by every Control Center section.
//
// * One clock per request: the Edge Function picks `now` once and passes it
//   to every database function (`p_now`), so all sections of a response
//   agree on "now".
// * Every stored timestamp is set by the server (orvix-telemetry or the
//   database), never by the client, so device clock skew cannot move data.
// * "Active in the last N" windows are rolling intervals ending at `now`
//   (24 h is not "today").
// * Daily series are UTC calendar days; the newest day is partial.
// * The window lengths below are the ones the database functions implement;
//   supabase/tests/control_center checks the boundaries they return.

export const WINDOWS = {
  active_5m: { seconds: 5 * 60, label: "5 minutes" },
  active_24h: { seconds: 24 * 3600, label: "24 hours" },
  active_7d: { seconds: 7 * 86400, label: "7 days" },
  active_30d: { seconds: 30 * 86400, label: "30 days" },
} as const;

export const HEARTBEAT_INTERVAL_SECONDS = 60;
/// Online: foreground, not ended, heartbeat younger than three intervals.
export const ONLINE_WINDOW_SECONDS = 3 * HEARTBEAT_INTERVAL_SECONDS;
/// Live view: sessions with any message this recently.
export const LIVE_WINDOW_SECONDS = 30 * 60;
/// Session durations are capped so a session left open for days does not dominate.
export const MAX_SESSION_SECONDS = 24 * 3600;
export const DAILY_SERIES_DAYS = 30;

/// No telemetry for this long: windowed counts are marked stale.
export const TELEMETRY_QUIET_SECONDS = 10 * 60;
export const TELEMETRY_STALE_SECONDS = 6 * 3600;
/// Database and Edge Function clocks may differ by this much before it is flagged.
export const CLOCK_SKEW_WARNING_SECONDS = 60;

export type FreshnessState = "fresh" | "quiet" | "stale" | "none" | "unknown";

export type Freshness = {
  state: FreshnessState;
  latest_telemetry_at: string | null;
  age_seconds: number | null;
};

export function parseTime(value: unknown): number | null {
  if (typeof value !== "string" || !value) return null;
  const ms = Date.parse(value);
  return Number.isFinite(ms) ? ms : null;
}

/// "fresh" ≤ 10 min, "quiet" ≤ 6 h, "stale" beyond, "none" when nothing was
/// ever received, "unknown" when it could not be checked.
export function freshness(latest: string | null | undefined, now: number, failed = false): Freshness {
  if (failed) return { state: "unknown", latest_telemetry_at: null, age_seconds: null };
  const at = parseTime(latest ?? null);
  if (at === null) return { state: "none", latest_telemetry_at: null, age_seconds: null };
  const age = Math.max(0, Math.round((now - at) / 1000));
  return {
    state: age <= TELEMETRY_QUIET_SECONDS ? "fresh" : age <= TELEMETRY_STALE_SECONDS ? "quiet" : "stale",
    latest_telemetry_at: new Date(at).toISOString(),
    age_seconds: age,
  };
}

export function daysBetween(fromIso: string | null, now: number): number | null {
  const from = parseTime(fromIso);
  if (from === null) return null;
  return Math.max(0, Math.floor((now - from) / 86400000));
}
