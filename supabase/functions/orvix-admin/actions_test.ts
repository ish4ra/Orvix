// deno test --allow-read supabase/functions/orvix-admin/
//
// End-to-end tests of every action against fixtures/rpc/*.json, the real
// output of the database functions on supabase/tests/control_center/fixture.sql
// (regenerate with supabase/tests/control_center/export_fixtures.sh). The
// expected numbers are the hand-computed values documented in that fixture.

import { type ActionResponse, Loaders, runAction, UnknownActionError } from "./actions.ts";
import type { Section } from "./core/section.ts";
import type { CachedGithubResult } from "./data/github.ts";
import { type AnalyticsStore, type AuthUser, RequestContext, StoreError } from "./data/store.ts";
import type { Accounts } from "./domains/accounts.ts";
import type { Activity } from "./domains/activity.ts";
import type { Adoption } from "./domains/adoption.ts";
import type { Audience } from "./domains/audience.ts";
import type { Health } from "./domains/health.ts";
import type { InstallationLookup, InstallationPage } from "./domains/installations.ts";
import type { Live } from "./domains/live.ts";
import type { Downloads } from "./domains/releases.ts";
import type { Reliability } from "./domains/reliability.ts";
import { ParamError } from "./http/params.ts";
import { assert, assertEquals } from "./test_assert.ts";

const NOW = Date.parse("2026-10-21T12:00:00Z");
const id = (n: number) => `00000000-0000-4000-8000-00000000000${n}`;
const user = (n: number) => `10000000-0000-4000-8000-00000000000${n}`;

const read = async (name: string) =>
  JSON.parse(await Deno.readTextFile(new URL(`./fixtures/${name}`, import.meta.url)));

const rpcFixtures: Record<string, unknown> = {
  orvix_cc_health: await read("rpc/health.json"),
  orvix_cc_activity: await read("rpc/activity.json"),
  orvix_cc_versions: await read("rpc/versions.json"),
  orvix_cc_live: await read("rpc/live.json"),
  orvix_cc_installations: await read("rpc/installations.json"),
  orvix_cc_installation: await read("rpc/installation_i1.json"),
  orvix_cc_account_links: await read("rpc/account_links.json"),
  orvix_cc_events: await read("rpc/events_30.json"),
  orvix_cc_errors: await read("rpc/errors_30.json"),
};
const population30 = await read("rpc/population_30.json");
const populationAll = await read("rpc/population_all.json");
const githubReleases = await read("github_releases.json");

const USERS: AuthUser[] = [
  { id: user(1), email: "owner@example.test", user_metadata: { display_name: "Owner" }, created_at: "2026-09-01T00:00:00Z" },
  { id: user(2), email: "second@example.test", user_metadata: {}, created_at: "2026-09-02T00:00:00Z" },
  { id: user(3), email: "third@example.test", user_metadata: { full_name: "Third" }, created_at: "2026-09-03T00:00:00Z" },
  { id: "10000000-0000-4000-8000-000000000009", email: "never@example.test", created_at: "2026-09-04T00:00:00Z" },
];

class FixtureStore implements AnalyticsStore {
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

const github = (overrides: Partial<CachedGithubResult> = {}): CachedGithubResult => ({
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

async function run(
  action: string,
  params: unknown = {},
  setup: (store: FixtureStore) => void = () => {},
  options: { now?: number; github?: CachedGithubResult } = {},
): Promise<{ response: ActionResponse; store: FixtureStore }> {
  const store = new FixtureStore();
  setup(store);
  const loaders = new Loaders(new RequestContext(store, options.now ?? NOW), () => Promise.resolve(options.github ?? github()));
  return { response: await runAction(action, params, loaders), store };
}

const section = <T>(r: ActionResponse, key: string) => r.sections[key] as Section<T>;

Deno.test("overview: headline activity matches the fixture's hand-computed values", async () => {
  const { response, store } = await run("overview");
  assertEquals(response.contract, 2);
  assertEquals(response.generated_at, "2026-10-21T12:00:00.000Z");
  assertEquals(response.telemetry.state, "fresh");
  const activity = section<Activity>(response, "activity");
  assertEquals(activity.status, "ok");
  assertEquals(activity.data!.active, { m5: 2, h24: 4, d7: 5, d30: 6 });
  assertEquals(activity.data!.online, { sessions: 2, installations: 2 });
  assertEquals(activity.data!.installations_total, 7);
  assertEquals(activity.data!.new_installations, { h24: 1, d7: 2, d30: 5 });
  assertEquals(activity.data!.signed_in_accounts_30d, 2);
  assertEquals(
    [activity.data!.sessions.d30, activity.data!.sessions.avg_seconds, activity.data!.sessions.median_seconds, activity.data!.sessions.p90_seconds],
    [9, 11203, 870, 23040],
  );
  assertEquals(activity.data!.daily.length, 30);
  // One clock for every query of the request.
  assert(store.calls.every(([, args]) => args.p_now === "2026-10-21T12:00:00.000Z"), "p_now shared");
});

Deno.test("overview: audience merges raw device groups into readable labels", async () => {
  const { response } = await run("overview");
  const audience = section<Audience>(response, "audience").data!;
  assertEquals(audience.installations, 6);
  const labels = Object.fromEntries(audience.devices.map((d) => [d.label, [d.installations, d.confidence]]));
  assertEquals(labels["Samsung Galaxy S24 Ultra"], [1, "exact"]);
  assertEquals(labels["Xiaomi Mi Box (MIBOX4)"], [1, "family"]);
  assertEquals(labels["Windows PC"], [1, "platform"]);
  assertEquals(audience.devices.reduce((sum, d) => sum + d.installations, 0), 6, "groups are disjoint");
  assertEquals(audience.countries.map((c) => [c.country, c.installations]), [["LK", 2], [null, 2], ["DE", 1], ["US", 1]]);
  assertEquals(audience.quality.unknown_platform_labels, ["android"]);
  assertEquals(audience.form_factors.find((f) => f.form_factor === "Desktop")?.installations, 3);
});

Deno.test("overview: adoption relates telemetry versions to GitHub releases", async () => {
  const { response } = await run("overview");
  const adoption = section<Adoption>(response, "adoption");
  assertEquals(adoption.status, "ok");
  const a = adoption.data!;
  assertEquals(a.latest.stable?.version, "0.7.9");
  assertEquals(a.latest.prerelease?.version, "0.7.10-beta.4");
  assertEquals(a.summary, { latest_stable: 2, latest_prerelease: 2, behind_stable: 0, behind_prerelease: 0, ahead: 1, unknown: 1 });
  assertEquals(a.by_channel, { stable: 2, prerelease: 2, draft: 0, not_published: 1, unknown: 1 });
  const rows = Object.fromEntries(a.current!.map((r) => [r.version ?? "null", [r.installations, r.status, r.channel, r.releases_behind]]));
  assertEquals(rows, {
    "0.8.0-beta.1": [1, "ahead", "not_published", 0],
    "0.7.10-beta.4": [2, "latest_prerelease", "prerelease", 0],
    "0.7.9": [2, "latest_stable", "stable", 1],
    "null": [1, "unknown", "unknown", null],
  });
  assertEquals(a.current!.find((r) => r.version === "0.7.10-beta.4")!.by_platform, { "Android TV": 1, macOS: 1 });
  const reach = a.reach!.find((r) => r.version === "0.7.10-beta.4")!;
  assertEquals([reach.installations_ever, reach.installations_30d, reach.release_age_days], [3, 2, 6]);
  assertEquals(a.daily!.days.length, 30);
});

Deno.test("overview: downloads stay GitHub counts and drafts stay out of totals", async () => {
  const { response } = await run("overview");
  const downloads = section<Downloads>(response, "downloads");
  assertEquals(downloads.status, "ok");
  assertEquals(downloads.sources, ["github:releases"]);
  assertEquals(downloads.data!.totals.public_app_downloads, 134);
  assertEquals(downloads.data!.totals.draft.releases, 1);
  assertEquals(downloads.data!.latest_stable?.tag, "v0.7.9");
});

Deno.test("overview: accounts show every installation an account used", async () => {
  const { response } = await run("overview");
  const accounts = section<Accounts>(response, "accounts").data!;
  assertEquals([accounts.registered, accounts.with_telemetry, accounts.links_total], [4, 3, 4]);
  const owner = accounts.accounts.find((a) => a.id === user(1))!;
  assertEquals([owner.display_name, owner.installations_ever, owner.installations_current], ["Owner", 2, 2]);
  assertEquals(owner.latest?.device, "Xiaomi Mi Box (MIBOX4)");
  const third = accounts.accounts.find((a) => a.id === user(3))!;
  assertEquals([third.installations_ever, third.installations_current, third.installations_active_30d], [1, 0, 0]);
  const never = accounts.accounts.find((a) => a.email === "never@example.test")!;
  assertEquals([never.installations_ever, never.latest], [0, null]);
});

Deno.test("a failed query is unavailable with a reason, never zero", async () => {
  const { response } = await run("overview", {}, (s) => s.failures.set("orvix_cc_activity", new StoreError("query_failed", "x")));
  const activity = section<Activity>(response, "activity");
  assertEquals([activity.status, activity.data], ["unavailable", null]);
  assertEquals(activity.issues[0].code, "query_failed");
  assertEquals(section<Audience>(response, "audience").status, "ok", "other sections are unaffected");
});

Deno.test("a missing migration is named in the issue", async () => {
  const { response } = await run("overview", {}, (s) => s.failures.set("orvix_cc_versions", new StoreError("migration_missing", "x")));
  const adoption = section<Adoption>(response, "adoption");
  assertEquals(adoption.status, "partial");
  assertEquals(adoption.data!.reach, null);
  assert(adoption.issues.some((i) => i.code === "migration_missing" && i.message.includes("20261203120000")), "names the migration");
  assertEquals(adoption.data!.current!.length, 4, "current versions still shown");
});

Deno.test("GitHub failure: downloads unavailable, channels inferred and flagged", async () => {
  const failed = github({
    ok: false,
    releases: [],
    source: "live",
    error: { code: "rate_limited", message: "GitHub API rate limit reached", http_status: 403, rate_limit_reset_at: "2026-10-21T13:00:00Z" },
  });
  const { response } = await run("overview", {}, () => {}, { github: failed });
  const downloads = section<Downloads>(response, "downloads");
  assertEquals([downloads.status, downloads.data], ["unavailable", null]);
  assertEquals(downloads.issues[0].code, "github_rate_limited");
  const adoption = section<Adoption>(response, "adoption");
  assertEquals(adoption.status, "partial");
  assert(adoption.issues.some((i) => i.code === "channels_inferred"), "inference flagged");
  const beta = adoption.data!.current!.find((r) => r.version === "0.7.10-beta.4")!;
  assertEquals([beta.channel, beta.channel_source, beta.status], ["prerelease", "version_string", "unknown"]);
});

Deno.test("GitHub stale copy is shown and marked stale", async () => {
  const stale = github({
    source: "stale",
    last_error: { code: "timeout", message: "GitHub did not answer in time", http_status: null, rate_limit_reset_at: null },
  });
  const { response } = await run("releases", {}, () => {}, { github: stale });
  const downloads = section<Downloads>(response, "downloads");
  assertEquals(downloads.status, "stale");
  assertEquals(downloads.data!.totals.public_app_downloads, 134);
  assert(downloads.issues.some((i) => i.code === "github_stale"), "stale issue");
});

Deno.test("stale telemetry marks windowed sections stale but keeps values", async () => {
  const { response } = await run("overview", {}, () => {}, { now: NOW + 2 * 86400000 });
  assertEquals(response.telemetry.state, "stale");
  const activity = section<Activity>(response, "activity");
  assertEquals(activity.status, "stale");
  assertEquals(activity.data!.active.m5, 2);
  assert(activity.issues.some((i) => i.code === "telemetry_stale"), "stale reason");
  assertEquals(section<Downloads>(response, "downloads").status, "ok", "GitHub data is not telemetry");
});

Deno.test("no telemetry at all and an unknown freshness are reported", async () => {
  const empty = { ...rpcFixtures.orvix_cc_health as object, latest: { installation_seen_at: null, session_heartbeat_at: null, event_at: null, error_at: null } };
  const { response } = await run("overview", {}, (s) => s.overrides.set("orvix_cc_health", empty));
  assertEquals(response.telemetry.state, "none");
  assert(section(response, "activity").issues.some((i) => i.code === "no_telemetry"), "no telemetry note");
  const { response: unknown } = await run("overview", {}, (s) => s.failures.set("orvix_cc_health", new StoreError("timeout", "x")));
  assertEquals(unknown.telemetry.state, "unknown");
});

Deno.test("live: states, names and device labels; missing names make it partial", async () => {
  const { response } = await run("live");
  const live = section<Live>(response, "live");
  assertEquals(live.status, "ok");
  assertEquals(live.data!.counts, { lost: 1, ended: 0, total: 4, online: 2, background: 1 });
  const first = live.data!.sessions[0];
  assertEquals([first.state, first.display_name, first.device.label, first.duration_seconds, first.idle_seconds], ["online", "Owner", "Xiaomi Mi Box (MIBOX4)", 870, 30]);
  const { response: noUsers } = await run("live", {}, (s) => (s.userFailure = new StoreError("query_failed", "x")));
  const partial = section<Live>(noUsers, "live");
  assertEquals([partial.status, partial.data!.sessions[0].display_name], ["partial", null]);
});

Deno.test("live: a capped list is partial, not silently short", async () => {
  const capped = { ...rpcFixtures.orvix_cc_live as object, truncated: true };
  const { response } = await run("live", {}, (s) => s.overrides.set("orvix_cc_live", capped));
  const live = section<Live>(response, "live");
  assertEquals(live.status, "partial");
  assertEquals(live.issues.find((i) => i.code === "truncated")?.severity, "warning");
});

Deno.test("installations: filters are validated and passed to the database", async () => {
  const filter = { platform: "Android Mobile", version: "0.7.9", country: "unknown", devices: [["samsung", "SM-S928B"]], search: "00000000-0000" };
  const { response, store } = await run("installations", { filter, sort: "first_seen", limit: 20, offset: 40 });
  const call = store.calls.find(([fn]) => fn === "orvix_cc_installations")!;
  assertEquals([call[1].p_filter, call[1].p_sort, call[1].p_limit, call[1].p_offset], [filter, "first_seen", 20, 40]);
  const page = section<InstallationPage>(response, "installations").data!;
  assertEquals(page.total, 7);
  assertEquals(page.rows[0].device.label, "Xiaomi Mi Box (MIBOX4)");
  assertEquals(page.rows[0].display_name, "Owner");
});

Deno.test("invalid parameters are refused before any query runs", async () => {
  const bad: [string, unknown][] = [
    ["installations", { filter: { platform: "Android" } }],
    ["installations", { filter: { colour: "red" } }],
    ["installations", { filter: { account: "not-a-uuid" } }],
    ["installations", { filter: { devices: [] } }],
    ["installations", { filter: { search: "'; drop" } }],
    ["installations", { limit: 1000 }],
    ["installations", { sort: "random" }],
    ["audience", { days: 3 }],
    ["reliability", { filter: { fingerprint: "xyz" } }],
    ["installation", { id: "nope" }],
    ["error", {}],
    ["overview", { extra: true }],
    ["overview", []],
  ];
  for (const [action, params] of bad) {
    const store = new FixtureStore();
    const loaders = new Loaders(new RequestContext(store, NOW), () => Promise.resolve(github()));
    let error: unknown = null;
    try {
      await runAction(action, params, loaders);
    } catch (e) {
      error = e;
    }
    assert(error instanceof ParamError, `${action} ${JSON.stringify(params)} must be refused`);
    assertEquals(store.calls.length, 0, `${action}: no query`);
  }
});

Deno.test("unknown actions, including the V1 dashboard action, are refused", async () => {
  for (const action of ["dashboard", "__proto__", "constructor", "toString"]) {
    const loaders = new Loaders(new RequestContext(new FixtureStore(), NOW), () => Promise.resolve(github()));
    let error: unknown = null;
    try {
      await runAction(action, {}, loaders);
    } catch (e) {
      error = e;
    }
    assert(error instanceof UnknownActionError, action);
  }
});

Deno.test("installation detail and not-found", async () => {
  const { response } = await run("installation", { id: id(1) });
  const found = section<InstallationLookup>(response, "installation").data!;
  assert(found.found, "found");
  if (found.found) {
    assertEquals(found.totals, { events: 2, errors: 1, sessions: 3 });
    assertEquals(found.accounts.map((a) => [a.display_name, a.currently_linked]), [["Owner", true]]);
    assertEquals(found.installation.device.label, "Xiaomi Mi Box (MIBOX4)");
  }
  const { response: missing } = await run("installation", { id: id(9) }, (s) => s.overrides.set("orvix_cc_installation", null));
  const lookup = section<InstallationLookup>(missing, "installation");
  assertEquals([lookup.status, lookup.data], ["ok", { found: false }]);
});

Deno.test("reliability: issues, new-issue flag and filters", async () => {
  const { response, store } = await run("reliability", { days: 30, filter: { fatal: true } });
  const call = store.calls.find(([fn]) => fn === "orvix_cc_errors")!;
  assertEquals([call[1].p_days, call[1].p_filter], [30, { fatal: true }]);
  const r = section<Reliability>(response, "reliability").data!;
  assertEquals(r.totals, { errors: 3, fatal: 1, groups: 2, installations: 3 });
  assertEquals(r.groups.map((g) => [g.error_type, g.installations, g.is_new]), [["PlatformException", 2, false], ["StateError", 1, true]]);
});

Deno.test("error detail: found and not found", async () => {
  const row = { id: 4, error_type: "StateError", message: "Bad state: x", stack: "at main.dart:1", fatal: true };
  const { response } = await run("error", { id: 4 }, (s) => s.overrides.set("orvix_cc_error", row));
  assertEquals(section(response, "error").data, { found: true, ...row });
  const { response: missing } = await run("error", { id: 99 }, (s) => s.overrides.set("orvix_cc_error", null));
  assertEquals(section(missing, "error").data, { found: false });
});

Deno.test("health: every source is checked and failures are named", async () => {
  const { response } = await run("health", {}, (s) => {
    s.failures.set("orvix_cc_live", new StoreError("timeout", "x"));
    s.userFailure = new StoreError("query_failed", "x");
  });
  const health = section<Health>(response, "health").data!;
  const checks = Object.fromEntries(health.checks.map((c) => [c.id, c.status]));
  assertEquals(checks, {
    health: "ok", activity: "ok", population: "ok", versions: "ok", live: "unavailable", installations: "ok",
    events: "ok", errors: "ok", account_links: "ok", users: "unavailable", github: "ok",
  });
  assertEquals(health.checks.find((c) => c.id === "live")!.issues[0].code, "timeout");
  assert(health.checks.every((c) => typeof c.ms === "number"), "every check is timed");
  assertEquals([health.contract.ok, health.github.status, health.telemetry.state], [true, "ok", "fresh"]);
  assertEquals(health.data_quality.sessions?.future_timestamps, 1);
  assertEquals(health.data_quality.population?.unknown_country, 2);
});

Deno.test("health: a database without the new functions is diagnosed", async () => {
  const { response } = await run("health", {}, (s) => {
    for (const fn of Object.keys(rpcFixtures).concat("orvix_cc_population")) s.failures.set(fn, new StoreError("migration_missing", fn));
  });
  assertEquals(response.telemetry.state, "unknown");
  const health = section<Health>(response, "health");
  assertEquals(health.status, "partial");
  assert(health.data!.checks.filter((c) => c.status === "unavailable").length >= 9, "all database checks fail");
  assert(health.issues.some((i) => i.code === "migration_missing"), "migration named");
});
