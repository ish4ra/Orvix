// deno test --allow-read supabase/functions/orvix-admin/
import { classifyDbError, RequestContext, StoreError, type SupabaseLike, SupabaseStore } from "./store.ts";
import { assert, assertEquals } from "../test_assert.ts";

Deno.test("database errors are classified without leaking details", () => {
  assertEquals(classifyDbError({ code: "PGRST202", message: "Could not find the function" }), "migration_missing");
  assertEquals(classifyDbError({ code: "42883" }), "migration_missing");
  assertEquals(classifyDbError({ code: "22023" }), "invalid_argument");
  assertEquals(classifyDbError({ code: "57014" }), "timeout");
  assertEquals(classifyDbError({ code: "XX000" }), "query_failed");
  assertEquals(classifyDbError(null), "query_failed");
});

function client(rpc: SupabaseLike["rpc"], pages: { users: unknown[] }[] = []): SupabaseLike {
  let page = 0;
  return {
    rpc,
    auth: {
      admin: {
        listUsers: () => Promise.resolve({ data: pages[page++] as { users: [] }, error: null }),
      },
    },
  };
}

Deno.test("SupabaseStore turns errors, throws and hangs into StoreErrors", async () => {
  const logs: string[] = [];
  const log = (m: string) => logs.push(m);
  const kinds: string[] = [];
  const cases: SupabaseLike["rpc"][] = [
    () => Promise.resolve({ data: null, error: { code: "PGRST202" } }),
    () => Promise.reject(new Error("socket")),
    () => new Promise(() => {}),
  ];
  for (const rpc of cases) {
    try {
      await new SupabaseStore(client(rpc), log, 20).rpc("orvix_cc_activity", {});
    } catch (error) {
      assert(error instanceof StoreError, "StoreError");
      kinds.push((error as StoreError).kind);
    }
  }
  assertEquals(kinds, ["migration_missing", "query_failed", "timeout"]);
  assertEquals(logs.length, 2, "raw errors go to the log only");
  assertEquals(await new SupabaseStore(client(() => Promise.resolve({ data: { a: 1 }, error: null })), log).rpc("f", {}), { a: 1 });
});

Deno.test("user paging stops on a short page and reports the cap", async () => {
  const full = { users: Array.from({ length: 1000 }, (_, i) => ({ id: String(i) })) };
  const store = new SupabaseStore(client(() => Promise.resolve({ data: null, error: null }), [full, { users: [{ id: "x" }] }]), () => {});
  const result = await store.listUsers();
  assertEquals([result.users.length, result.truncated], [1001, false]);
  const capped = new SupabaseStore(client(() => Promise.resolve({ data: null, error: null }), Array(10).fill(full)), () => {});
  assertEquals((await capped.listUsers()).truncated, true);
});

Deno.test("RequestContext memoizes identical calls and times each source", async () => {
  let calls = 0;
  const store = {
    rpc: () => {
      calls++;
      return Promise.resolve({ ok: true });
    },
    listUsers: () => Promise.reject(new StoreError("query_failed", "x")),
  };
  let t = 0;
  const ctx = new RequestContext(store, Date.parse("2026-10-21T12:00:00Z"), () => (t += 5));
  const [a, b] = await Promise.all([ctx.rpc("orvix_cc_activity"), ctx.rpc("orvix_cc_activity")]);
  assertEquals(calls, 1);
  assertEquals([a.status, b.status, a.as_of], ["ok", "ok", "2026-10-21T12:00:00.000Z"]);
  const users = await ctx.users();
  assertEquals([users.status, users.data, users.issues[0].code], ["unavailable", null, "query_failed"]);
  assertEquals(ctx.timings.map((x) => [x.source, x.status, x.ms]), [["database:orvix_cc_activity", "ok", 5], ["auth:users", "failed", 5]]);
});

Deno.test("an empty database answer is unavailable unless null means not found", async () => {
  const store = { rpc: () => Promise.resolve(null), listUsers: () => Promise.resolve({ users: [], truncated: false }) };
  const ctx = new RequestContext(store, 0);
  assertEquals((await ctx.rpc("orvix_cc_activity")).status, "unavailable");
  const lookup = await ctx.rpc("orvix_cc_installation", { p_installation_id: "x" }, true);
  assertEquals([lookup.status, lookup.data], ["ok", null]);
});
