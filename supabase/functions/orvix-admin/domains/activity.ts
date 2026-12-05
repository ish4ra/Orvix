// Headline activity: how many installations are active, sessions, and the
// 30-day daily series. All numbers come straight from orvix_cc_activity;
// this module only shapes them and attaches definitions-relevant metadata.
//
// Identity reminder: an installation is a random ID per Orvix build per
// device install. Reinstalling or clearing data creates a new one; a phone
// and a TV are two. It is not a person and not a hardware device.

import { type Section } from "../core/section.ts";
import type { Freshness } from "../core/time.ts";
import type { DbActivity } from "../data/rpc_types.ts";
import { applyFreshness } from "./telemetry.ts";

export type Activity = {
  windows: DbActivity["windows"];
  online: { sessions: number; installations: number };
  active: { m5: number; h24: number; d7: number; d30: number };
  installations_total: number;
  new_installations: { h24: number; d7: number; d30: number };
  signed_in_accounts_30d: number;
  sessions: {
    total: number;
    d30: number;
    avg_seconds: number | null;
    median_seconds: number | null;
    p90_seconds: number | null;
    single_message: number;
    ended_explicitly: number;
    capped: number;
    future_timestamps: number;
  };
  errors_30d: { total: number; fatal: number };
  daily: DbActivity["daily"];
};

export function buildActivity(source: Section<DbActivity>, fresh: Freshness): Section<Activity> {
  if (source.status === "unavailable" || !source.data) return source as unknown as Section<Activity>;
  const a = source.data;
  const data: Activity = {
    windows: a.windows,
    online: { sessions: a.online_sessions, installations: a.online_installations },
    active: { m5: a.active_5m, h24: a.active_24h, d7: a.active_7d, d30: a.active_30d },
    installations_total: a.installations_total,
    new_installations: { h24: a.new_installations_24h, d7: a.new_installations_7d, d30: a.new_installations_30d },
    signed_in_accounts_30d: a.signed_in_accounts_30d,
    sessions: {
      total: a.sessions_total,
      d30: a.session_stats.sessions,
      avg_seconds: a.session_stats.avg_seconds,
      median_seconds: a.session_stats.median_seconds,
      p90_seconds: a.session_stats.p90_seconds,
      single_message: a.session_stats.single_message_sessions,
      ended_explicitly: a.session_stats.ended_explicitly,
      capped: a.session_stats.capped_sessions,
      future_timestamps: a.session_stats.future_timestamps,
    },
    errors_30d: { total: a.errors_30d, fatal: a.fatal_errors_30d },
    daily: a.daily,
  };
  return applyFreshness({ ...source, data }, fresh);
}
