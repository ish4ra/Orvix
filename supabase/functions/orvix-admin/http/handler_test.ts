// deno test --allow-read supabase/functions/orvix-admin/
import { UnknownActionError } from "../actions.ts";
import { type AdminDeps, DASHBOARD_REDIRECT, handleAdminRequest } from "./handler.ts";
import { ParamError } from "./params.ts";
import { assertEquals } from "../test_assert.ts";

class FakeDeps implements AdminDeps {
  tokens: string[] = [];
  calls: [string, unknown][] = [];
  owner: boolean | Error = true;
  result: unknown | Error = { contract: 2 };
  logs: string[] = [];

  isOwner(token: string) {
    this.tokens.push(token);
    return this.owner instanceof Error ? Promise.reject(this.owner) : Promise.resolve(this.owner);
  }
  runAction(action: string, params: unknown) {
    this.calls.push([action, params]);
    return this.result instanceof Error ? Promise.reject(this.result) : Promise.resolve(this.result);
  }
  log(message: string) {
    this.logs.push(message);
  }
}

const post = (headers: Record<string, string>, body = '{"action":"overview"}') =>
  new Request("https://example.test/functions/v1/orvix-admin", { method: "POST", headers, body });

Deno.test("no token, malformed header and non-owner are refused before any data is read", async () => {
  const cases: Record<string, string>[] = [{}, { authorization: "Basic abc" }, { authorization: "Bearer " }];
  for (const headers of cases) {
    const deps = new FakeDeps();
    const response = await handleAdminRequest(post(headers), deps);
    assertEquals(response.status, 403);
    assertEquals(deps.tokens.length, 0);
    assertEquals(deps.calls.length, 0);
  }
  const deps = new FakeDeps();
  deps.owner = false;
  const response = await handleAdminRequest(post({ authorization: "Bearer someone-else" }), deps);
  assertEquals(response.status, 403);
  assertEquals(await response.json(), { error: "Not authorized for Orvix Control Center" });
  assertEquals(deps.calls.length, 0);
});

Deno.test("a non-owner learns nothing about the action, even an invalid one", async () => {
  const deps = new FakeDeps();
  deps.owner = false;
  for (const body of ["{", '{"action":"nope"}', '{"action":"installation","params":{"id":"x"}}']) {
    const response = await handleAdminRequest(post({ authorization: "Bearer t" }, body), deps);
    assertEquals(response.status, 403);
  }
  assertEquals(deps.calls.length, 0);
});

Deno.test("an auth backend failure is refused, not allowed", async () => {
  const deps = new FakeDeps();
  deps.owner = new Error("auth down");
  const response = await handleAdminRequest(post({ authorization: "Bearer t" }), deps);
  assertEquals(response.status, 403);
  assertEquals(deps.calls.length, 0);
});

Deno.test("the owner runs the requested action with no-store caching", async () => {
  const deps = new FakeDeps();
  const response = await handleAdminRequest(
    post({ authorization: "Bearer owner-token" }, '{"action":"audience","params":{"days":7}}'),
    deps,
  );
  assertEquals(response.status, 200);
  assertEquals(response.headers.get("cache-control"), "no-store");
  assertEquals(await response.json(), { contract: 2 });
  assertEquals(deps.tokens, ["owner-token"]);
  assertEquals(deps.calls, [["audience", { days: 7 }]]);
});

Deno.test("bad body, unknown action, bad params and loader failure", async () => {
  const deps = new FakeDeps();
  const auth = { authorization: "Bearer t" };
  assertEquals((await handleAdminRequest(post(auth, "{"), deps)).status, 400);
  assertEquals((await handleAdminRequest(post(auth, "[]"), deps)).status, 400);
  assertEquals((await handleAdminRequest(post(auth, '{"action":7}'), deps)).status, 400);
  deps.result = new UnknownActionError("dashboard");
  const unknown = await handleAdminRequest(post(auth, '{"action":"dashboard"}'), deps);
  assertEquals([unknown.status, await unknown.json()], [400, { error: "Unknown action" }]);
  deps.result = new ParamError("days must be one of 1, 7");
  const bad = await handleAdminRequest(post(auth), deps);
  assertEquals([bad.status, await bad.json()], [400, { error: "Invalid parameters: days must be one of 1, 7" }]);
  deps.result = new Error("db exploded with secret detail");
  const failed = await handleAdminRequest(post(auth), deps);
  assertEquals(failed.status, 500);
  assertEquals(await failed.json(), { error: "Control Center data unavailable" });
});

Deno.test("GET redirects, OPTIONS answers CORS, other methods are refused", async () => {
  const deps = new FakeDeps();
  const get = await handleAdminRequest(new Request("https://example.test/", { method: "GET" }), deps);
  assertEquals([get.status, get.headers.get("location")], [302, DASHBOARD_REDIRECT]);
  const options = await handleAdminRequest(new Request("https://example.test/", { method: "OPTIONS" }), deps);
  assertEquals(options.status, 200);
  const del = await handleAdminRequest(new Request("https://example.test/", { method: "DELETE" }), deps);
  assertEquals(del.status, 405);
  assertEquals(deps.calls.length, 0);
});
