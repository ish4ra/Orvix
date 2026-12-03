// Prints the real Control Center API responses for the page tests: every
// action run by the real runAction against the shared database fixtures.
// Usage: deno run --allow-read control-center/e2e/payload.ts > payloads.json
//
// Output: { "<action>|<params json>": ActionResponse, ... } plus failure
// variants used by control_center_e2e.cjs.

import { Loaders, runAction } from "../../supabase/functions/orvix-admin/actions.ts";
import { RequestContext, StoreError } from "../../supabase/functions/orvix-admin/data/store.ts";
import { FixtureStore, github, id, NOW } from "../../supabase/functions/orvix-admin/test_fixtures.ts";

type Setup = (s: FixtureStore) => void;
const out: Record<string, unknown> = {};

async function add(key: string, action: string, params: Record<string, unknown>, setup: Setup = () => {}, githubOk = true) {
  const store = new FixtureStore();
  setup(store);
  const gh = githubOk ? github() : github({
    ok: false,
    releases: [],
    error: { code: "rate_limited", message: "GitHub rate limit reached", http_status: 403, rate_limit_reset_at: null },
  });
  const loaders = new Loaders(new RequestContext(store, NOW), () => Promise.resolve(gh));
  out[key] = await runAction(action, params, loaders);
}

const fail = (...fns: string[]): Setup => (s) => {
  for (const fn of fns) s.failures.set(fn, new StoreError("migration_missing", fn));
};

for (const action of ["overview", "live", "versions", "releases", "accounts", "health"]) await add(action, action, {});
for (const days of [1, 7, 30, 90, "all"]) await add(`audience:${days}`, "audience", { days });
for (const days of [7, 30, 90]) await add(`usage:${days}`, "usage", { days });
await add("reliability", "reliability", { days: 30 });
await add("installations", "installations", {});
await add("installation", "installation", { id: id(1) });
await add("installation:missing", "installation", { id: id(9) }, (s) => s.overrides.set("orvix_cc_installation", null));
await add("error", "error", { id: 4 });
// Failure variants.
await add("overview:partial", "overview", {}, fail("orvix_cc_versions"), false);
await add("overview:unavailable", "overview", {}, (s) => {
  fail("orvix_cc_activity", "orvix_cc_population", "orvix_cc_versions", "orvix_cc_errors", "orvix_cc_account_links", "orvix_cc_health")(s);
  s.userFailure = new StoreError("query_failed", "auth");
}, false);
await add("releases:github_down", "releases", {}, () => {}, false);

console.log(JSON.stringify({ now: NOW, responses: out }));
