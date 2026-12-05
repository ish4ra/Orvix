// Health of the analytics system itself: is telemetry arriving, did each
// query succeed and how long did it take, does the database have the
// expected functions, do the clocks agree, and what data-quality problems
// are visible. "There are no active users" and "the active-user query
// failed" must never look the same; this section is where they differ.

import { ok, type Section } from "../core/section.ts";
import { CLOCK_SKEW_WARNING_SECONDS, type Freshness, parseTime } from "../core/time.ts";
import type { CachedGithubResult } from "../data/github.ts";
import type { DbHealth, DbPopulation } from "../data/rpc_types.ts";
import type { Timing } from "../data/store.ts";
import type { Activity } from "./activity.ts";

export const EXPECTED_CONTRACT = 1;

export type Check = {
  id: string;
  label: string;
  status: Section<unknown>["status"];
  ms: number | null;
  issues: Section<unknown>["issues"];
};

export type Health = {
  telemetry: Freshness;
  latest: DbHealth["latest"] | null;
  contract: { expected: number; actual: number | null; ok: boolean | null };
  clock: { db_now: string | null; edge_now: string; skew_seconds: number | null; ok: boolean | null };
  approx_rows: Record<string, number> | null;
  future_rows: DbHealth["future_rows"] | null;
  checks: Check[];
  github: {
    status: Section<unknown>["status"] | "not_checked";
    source: CachedGithubResult["source"] | null;
    fetched_at: string | null;
    error: string | null;
    rate_limit_reset_at: string | null;
    truncated: boolean | null;
  };
  data_quality: {
    window_days: number | null;
    population: DbPopulation["quality"] | null;
    installations_considered: number | null;
    sessions: {
      sessions_30d: number;
      single_message: number;
      future_timestamps: number;
      capped: number;
      ended_explicitly: number;
    } | null;
  };
};

export type HealthInput = {
  now: number;
  health: Section<DbHealth>;
  telemetry: Freshness;
  timings: Timing[];
  /// Every section the request built, keyed by id, with a readable label.
  sections: { id: string; label: string; section: Section<unknown>; source?: string }[];
  github: CachedGithubResult | null;
  githubStatus: Section<unknown>["status"] | null;
  population: Section<DbPopulation> | null;
  activity: Section<Activity> | null;
};

export function buildHealth(input: HealthInput): Section<Health> {
  const h = input.health.status !== "unavailable" ? input.health.data : null;
  const dbNow = parseTime(h?.db_now ?? null);
  const skew = dbNow === null ? null : Math.round((dbNow - input.now) / 1000);
  const timing = (source?: string) => input.timings.find((t) => t.source === source)?.ms ?? null;
  const github = input.github;
  const githubError = github?.last_error ?? github?.error ?? null;
  const pop = input.population && input.population.status !== "unavailable" ? input.population.data : null;
  const act = input.activity && input.activity.status !== "unavailable" ? input.activity.data : null;

  const data: Health = {
    telemetry: input.telemetry,
    latest: h?.latest ?? null,
    contract: {
      expected: EXPECTED_CONTRACT,
      actual: h?.contract ?? null,
      ok: h ? h.contract === EXPECTED_CONTRACT : null,
    },
    clock: {
      db_now: h?.db_now ?? null,
      edge_now: new Date(input.now).toISOString(),
      skew_seconds: skew,
      ok: skew === null ? null : Math.abs(skew) <= CLOCK_SKEW_WARNING_SECONDS,
    },
    approx_rows: h?.approx_rows ?? null,
    future_rows: h?.future_rows ?? null,
    checks: input.sections.map(({ id, label, section, source }) => ({
      id,
      label,
      status: section.status,
      ms: timing(source ?? section.sources[0]),
      issues: section.issues,
    })),
    github: {
      status: input.githubStatus ?? "not_checked",
      source: github?.source ?? null,
      fetched_at: github?.fetched_at ?? null,
      error: githubError?.message ?? null,
      rate_limit_reset_at: githubError?.rate_limit_reset_at ?? null,
      truncated: github ? github.truncated : null,
    },
    data_quality: {
      window_days: pop?.window_days ?? null,
      population: pop?.quality ?? null,
      installations_considered: pop?.installations ?? null,
      sessions: act
        ? {
          sessions_30d: act.sessions.d30,
          single_message: act.sessions.single_message,
          future_timestamps: act.sessions.future_timestamps,
          capped: act.sessions.capped,
          ended_explicitly: act.sessions.ended_explicitly,
        }
        : null,
    },
  };

  const issues = [...input.health.issues];
  if (data.contract.ok === false) {
    issues.push({
      code: "contract_mismatch",
      severity: "error",
      message: `The database functions report contract ${data.contract.actual}, this function expects ${EXPECTED_CONTRACT}. Apply the latest Control Center migration.`,
    });
  }
  if (data.clock.ok === false) {
    issues.push({
      code: "clock_skew",
      severity: "warning",
      message: `Database and Edge Function clocks differ by ${skew} s; time windows may be shifted.`,
    });
  }
  if (input.health.status === "unavailable") {
    return { status: "partial", data, issues, sources: input.health.sources, as_of: new Date(input.now).toISOString() };
  }
  return ok(data, input.health.sources, input.health.as_of, issues);
}
