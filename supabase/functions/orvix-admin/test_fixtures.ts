// Shared fixtures for the action tests and the Control Center page tests:
// a store that answers with fixtures/rpc/*.json (the real output of the
// database functions on supabase/tests/control_center/fixture.sql) and a
// cached GitHub release list. Test-only; nothing here is deployed with a
// handler import.

import type { CachedGithubResult } from "./data/github.ts";
import { type AnalyticsStore, type AuthUser, StoreError } from "./data/store.ts";

export const NOW = Date.parse("2026-10-21T12:00:00Z");
export const id = (n: number) => `00000000-0000-4000-8000-00000000000${n}`;
export const user = (n: number) => `10000000-0000-4000-8000-00000000000${n}`;

const read = async (name: string) =>
  JSON.parse(await Deno.readTextFile(new URL(`./fixtures/${name}`, import.meta.url)));

export const rpcFixtures: Record<string, unknown> = {
  orvix_cc_health: await read("rpc/health.json"),
  orvix_cc_activity: await read("rpc/activity.json"),
  orvix_cc_versions: await read("rpc/versions.json"),
  orvix_cc_live: await read("rpc/live.json"),
  orvix_cc_installations: await read("rpc/installations.json"),
  orvix_cc_installation: await read("rpc/installation_i1.json"),
  orvix_cc_account_links: await read("rpc/account_links.json"),
  orvix_cc_events: await read("rpc/events_30.json"),
  orvix_cc_errors: await read("rpc/errors_30.json"),
  orvix_cc_error: await read("rpc/error_4.json"),
};
const population30 = await read("rpc/population_30.json");
const populationAll = await read("rpc/population_all.json");
const githubReleases = await read("github_releases.json");

export const USERS: AuthUser[] = [
  { id: user(1), email: "owner@example.test", user_metadata: { display_name: "Owner" }, created_at: "2026-09-01T00:00:00Z" },
  { id: user(2), email: "second@example.test", user_metadata: {}, created_at: "2026-09-02T00:00:00Z" },
  { id: user(3), email: "third@example.test", user_metadata: { full_name: "Third" }, created_at: "2026-09-03T00:00:00Z" },
  { id: "10000000-0000-4000-8000-000000000009", email: "never@example.test", created_at: "2026-09-04T00:00:00Z" },
];

export class FixtureStore implements AnalyticsStore {
  calls: [string, Record<string, unknown>][] = [];
  failures = new Map<string, StoreError>();
  overrides = new Map<string, unknown>();
  userFailure: StoreError | null = null;

  rpc(fn: string, args: Record<string, unknown>) {
    this.calls.push([fn, args]);
    const failure = this.failures.get(fn);
    if (failure) return Promise.reject(failure);
    if (this.overrides.has(fn)) return Promise.resolve(structuredClone(this.overrides.get(fn)));
    if (fn === "orvix_cc_population") {
      return Promise.resolve(structuredClone(args.p_days === null ? populationAll : population30));
    }
    if (!(fn in rpcFixtures)) return Promise.reject(new StoreError("migration_missing", fn));
    return Promise.resolve(structuredClone(rpcFixtures[fn]));
  }
  listUsers() {
    if (this.userFailure) return Promise.reject(this.userFailure);
    return Promise.resolve({ users: structuredClone(USERS), truncated: false });
  }
}

export const github = (overrides: Partial<CachedGithubResult> = {}): CachedGithubResult => ({
  ok: true,
  releases: structuredClone(githubReleases),
  fetched_at: "2026-10-21T11:58:00Z",
  pages: 1,
  truncated: false,
  error: null,
  source: "cache",
  last_error: null,
  ...overrides,
});

