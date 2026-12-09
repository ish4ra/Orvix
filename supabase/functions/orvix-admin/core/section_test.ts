// deno test --allow-read supabase/functions/orvix-admin/
import { combine, markStale, ok, unavailable } from "./section.ts";
import { freshness } from "./time.ts";
import { assertEquals } from "../test_assert.ts";

const warn = { code: "x", severity: "warning" as const, message: "m" };
const info = { code: "i", severity: "info" as const, message: "m" };

Deno.test("ok with a warning is partial; info keeps ok", () => {
  assertEquals(ok(1, ["s"], null, [warn]).status, "partial");
  assertEquals(ok(1, ["s"], null, [info]).status, "ok");
});

Deno.test("combine: all failed is unavailable, some failed is partial, missing outranks stale", () => {
  const good = ok(1, ["a"], "2026-01-02T00:00:00Z");
  const bad = unavailable<number>(["b"], [warn]);
  const stale = markStale(ok(1, ["c"], null), warn);
  assertEquals(combine(0, [bad, bad]).status, "unavailable");
  assertEquals(combine(0, [bad, bad]).data, null);
  assertEquals(combine(0, [good, bad]).status, "partial");
  assertEquals(combine(0, [good, stale]).status, "stale");
  assertEquals(combine(0, [stale, bad]).status, "partial");
  assertEquals(combine(0, [good]).sources, ["a"]);
  assertEquals(combine(0, [good], [warn]).status, "partial");
});

Deno.test("markStale never revives an unavailable section", () => {
  assertEquals(markStale(unavailable(["a"], []), warn).status, "unavailable");
});

Deno.test("freshness boundaries", () => {
  const now = Date.parse("2026-10-21T12:00:00Z");
  const at = (s: number) => new Date(now - s * 1000).toISOString();
  assertEquals(freshness(at(600), now).state, "fresh");
  assertEquals(freshness(at(601), now).state, "quiet");
  assertEquals(freshness(at(6 * 3600), now).state, "quiet");
  assertEquals(freshness(at(6 * 3600 + 1), now).state, "stale");
  assertEquals(freshness(null, now).state, "none");
  assertEquals(freshness("garbage", now).state, "none");
  assertEquals(freshness(at(0), now, true), { state: "unknown", latest_telemetry_at: null, age_seconds: null });
  assertEquals(freshness(new Date(now + 5000).toISOString(), now).age_seconds, 0, "future clamps to 0");
});
