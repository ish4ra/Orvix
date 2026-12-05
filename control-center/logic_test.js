// deno test control-center/   (pure modules only; the DOM parts are covered
// by control-center/e2e/control_center_e2e.cjs in Chromium)
import { ApiError, createApi } from "./web/src/api.js";
import { createCache, keyOf } from "./web/src/cache.js";
import { ago, country, duration, num, percent, utcDay } from "./web/src/format.js";
import { decodeDevices, encodeDevices, errorFilter, installationFilter, metricState, pick } from "./web/src/model.js";
import { href, parseHash } from "./web/src/router.js";

function eq(actual, expected, message = "") {
  const a = JSON.stringify(actual);
  const b = JSON.stringify(expected);
  if (a !== b) throw new Error(`${message}\nexpected ${b}\n  actual ${a}`);
}

Deno.test("format: missing values are a dash, never 0", () => {
  eq([num(null), num(undefined), num(NaN), num(0), num(1234)], ["—", "—", "—", "0", "1,234"]);
  eq([percent(null), percent(0), percent(0.004), percent(0.5)], ["—", "0%", "<1%", "50%"]);
  eq([duration(null), duration(42), duration(870), duration(11203), duration(172800)], ["—", "42s", "15m", "3.1h", "2d"]);
  const now = Date.parse("2026-10-21T12:00:00Z");
  eq([ago(null, now), ago("2026-10-21T11:59:58Z", now), ago("2026-10-21T13:00:00Z", now), ago("2026-10-21T11:00:00Z", now)], ["—", "just now", "just now", "1h ago"]);
  eq(utcDay("2026-10-21"), "21 Oct");
  eq(country(null), "Unknown");
  eq(country("LK"), "Sri Lanka (LK)");
});

Deno.test("router: round trip of view, segments and query", () => {
  const link = href("installations", { platform: "Android TV", page: 2, empty: "" }, ["abc"]);
  eq(link, "#/installations/abc?platform=Android+TV&page=2");
  eq(parseHash(link), { view: "installations", segments: ["abc"], query: { platform: "Android TV", page: "2" } });
  eq(parseHash(""), { view: "overview", segments: [], query: {} });
});

Deno.test("model: a failed or stale source is never a plain zero", () => {
  const ok = { status: "ok", data: {}, issues: [] };
  eq(metricState(ok, 0), { kind: "zero", note: "0 observed" });
  eq(metricState(ok, 5), { kind: "value", note: null });
  eq(metricState({ ...ok, status: "stale" }, 0), { kind: "stale", note: "0 observed, telemetry stale" });
  eq(metricState({ ...ok, status: "partial" }, null), { kind: "unavailable", note: "Unavailable" });
  eq(metricState({ status: "unavailable", data: null, issues: [{ severity: "error", message: "boom" }] }, 0), { kind: "unavailable", note: "boom" });
  eq(metricState(undefined, 3).kind, "unavailable");
});

Deno.test("model: route filters only pass values the API accepts", () => {
  eq(installationFilter({ platform: "Android TV", version: "0.7.9", country: "LK", active_days: "30", signed_in: "false", search: "ABC-1" }),
    { platform: "Android TV", version: "0.7.9", country: "LK", active_days: 30, signed_in: false, search: "abc-1" });
  eq(installationFilter({ platform: "Foo", version: "a b", country: "Lanka", active_days: "9999", signed_in: "maybe", search: "<b>", account: "x" }), {});
  const devices = decodeDevices(encodeDevices([{ manufacturer: "samsung", model: "SM-S928B" }, { manufacturer: null, model: "X" }]));
  eq(devices, [["samsung", "SM-S928B"], [null, "X"]]);
  eq(installationFilter({}, devices), { devices });
  eq([decodeDevices("nope"), decodeDevices("[]"), decodeDevices('[["a"]]'), decodeDevices("[[1,2]]")], [null, null, null, null]);
  eq(errorFilter({ platform: "macOS", issue: "da8b66b47866", fatal: "true", version: "0.7.9" }), { platform: "macOS", version: "0.7.9", fingerprint: "da8b66b47866", fatal: true });
  eq(errorFilter({ issue: "zz", fatal: "yes" }), {});
  eq([pick("7", [7, 30], 30), pick("8", [7, 30], 30), pick(undefined, [7, 30], 30)], [7, 30, 30]);
});

function fakeFetch(status, body) {
  const calls = [];
  const fn = (url, init) => {
    calls.push({ url, init });
    if (status === "network") return Promise.reject(new TypeError("Failed to fetch"));
    if (status === "timeout") return Promise.reject(new DOMException("timed out", "TimeoutError"));
    return Promise.resolve(new Response(typeof body === "string" ? body : JSON.stringify(body), { status }));
  };
  fn.calls = calls;
  return fn;
}

async function failure(promise) {
  try {
    await promise;
  } catch (error) {
    if (!(error instanceof ApiError)) throw error;
    return error.kind;
  }
  throw new Error("expected a failure");
}

Deno.test("api: request shape and every failure kind", async () => {
  const good = { contract: 2, action: "overview", generated_at: "x", telemetry: {}, sections: {} };
  const fetchOk = fakeFetch(200, good);
  const api = (fetchImpl, token = "t") => createApi({ endpoint: "https://x/fn", publishableKey: "pk", getToken: () => Promise.resolve(token), fetchImpl });
  eq(await api(fetchOk).call("overview", { a: 1 }), good);
  eq(JSON.parse(fetchOk.calls[0].init.body), { action: "overview", params: { a: 1 } });
  eq(fetchOk.calls[0].init.headers.Authorization, "Bearer t");
  eq(fetchOk.calls[0].init.headers.apikey, "pk");
  eq(await failure(api(fetchOk, null).call("overview")), "auth");
  eq(fetchOk.calls.length, 1, "no request without a session");
  eq(await failure(api(fakeFetch(401, { error: "x" })).call("overview")), "auth");
  eq(await failure(api(fakeFetch(403, { error: "x" })).call("overview")), "forbidden");
  eq(await failure(api(fakeFetch(400, { error: "Unknown action" })).call("overview")), "outdated");
  eq(await failure(api(fakeFetch(400, { error: "Invalid parameters: days" })).call("overview")), "bad_request");
  eq(await failure(api(fakeFetch(500, { error: "Control Center data unavailable" })).call("overview")), "server");
  eq(await failure(api(fakeFetch(502, "<html>")).call("overview")), "server");
  eq(await failure(api(fakeFetch(200, "not json")).call("overview")), "malformed");
  eq(await failure(api(fakeFetch(200, { sections: null, contract: 2 })).call("overview")), "malformed");
  eq(await failure(api(fakeFetch(200, { ...good, contract: 1 })).call("overview")), "outdated");
  eq(await failure(api(fakeFetch("network")).call("overview")), "network");
  eq(await failure(api(fakeFetch("timeout")).call("overview")), "timeout");
});

Deno.test("cache: reuses fresh answers, keeps the last good answer on failure", async () => {
  let t = 0;
  let calls = 0;
  let fail = false;
  const api = { call: () => (calls++, fail ? Promise.reject(new ApiError("server", "down")) : Promise.resolve({ n: calls })) };
  const cache = createCache(api, { ttlMs: 1000, now: () => t });
  eq(await cache.load("a", {}), { n: 1 });
  eq(await cache.load("a", {}), { n: 1 }, "fresh answer reused");
  t = 2000;
  eq(await cache.load("a", {}), { n: 2 }, "expired answer reloaded");
  const p1 = cache.load("a", {}, { force: true });
  const p2 = cache.load("a", {});
  eq(p1, p2, "concurrent loads share one request");
  await p1;
  fail = true;
  await cache.load("a", {}, { force: true }).catch(() => {});
  const entry = cache.get("a", {});
  eq(entry.response, { n: 3 }, "last good answer kept");
  eq(entry.error.kind, "server");
  eq(keyOf("a", { x: 1 }) === keyOf("a", { x: 2 }), false);
});
