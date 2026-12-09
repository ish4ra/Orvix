// Live view: sessions that sent a message in the last 30 minutes, with their
// state. "online" means foreground, not ended, and a heartbeat in the last
// 3 minutes (heartbeats come every 60 s while the app is on screen). It does
// not mean someone is watching. "lost" sessions stopped sending heartbeats
// without ending (app killed, network gone); "background" sessions are off
// screen.

import { describeDevice, type Device } from "../core/devices.ts";
import { combine, type Issue, isUsable, type Section } from "../core/section.ts";
import { type Freshness, parseTime } from "../core/time.ts";
import type { DbLive, DbLiveSession } from "../data/rpc_types.ts";
import type { AuthUser } from "../data/store.ts";
import { directory } from "./accounts.ts";
import { applyFreshness } from "./telemetry.ts";

export type LiveSession = DbLiveSession & {
  display_name: string | null;
  email: string | null;
  device: Device;
  duration_seconds: number | null;
  idle_seconds: number | null;
};

export type Live = Omit<DbLive, "sessions"> & { sessions: LiveSession[] };

export function buildLive(
  live: Section<DbLive>,
  users: Section<{ users: AuthUser[] }>,
  fresh: Freshness,
  now: number,
): Section<Live> {
  if (!isUsable(live)) return live as unknown as Section<Live>;
  const people = directory(users);
  const sessions = live.data.sessions.map((s): LiveSession => {
    const started = parseTime(s.started_at);
    const last = parseTime(s.last_heartbeat_at);
    const person = s.user_id ? people.get(s.user_id) : undefined;
    return {
      ...s,
      display_name: person?.display_name ?? null,
      email: person?.email ?? null,
      device: describeDevice({ platform: s.platform, manufacturer: s.device_manufacturer, model: s.device_model, device_type: s.device_type }),
      duration_seconds: started === null || last === null ? null : Math.max(0, Math.round((Math.min(now, last) - started) / 1000)),
      idle_seconds: last === null ? null : Math.max(0, Math.round((now - last) / 1000)),
    };
  });
  const extra: Issue[] = [];
  if (live.data.truncated) {
    extra.push({ code: "truncated", severity: "warning", message: `Showing ${sessions.length} of ${live.data.counts.total} recent sessions.` });
  }
  const signedIn = sessions.some((s) => s.user_id);
  const parts: Section<unknown>[] = signedIn ? [live, users] : [live];
  return applyFreshness(combine({ ...live.data, sessions }, parts, extra), fresh);
}
