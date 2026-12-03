// Minimal assertions so the tests run with `deno test --no-remote`.

/// JSON with object keys sorted, so key order never decides equality
/// (database functions return jsonb, whose key order is not insertion order).
function canonical(value: unknown): string {
  return JSON.stringify(value, (_key, v) =>
    v && typeof v === "object" && !Array.isArray(v)
      ? Object.fromEntries(Object.keys(v).sort().map((k) => [k, (v as Record<string, unknown>)[k]]))
      : v);
}

export function assertEquals(actual: unknown, expected: unknown, message = "") {
  const a = canonical(actual);
  const e = canonical(expected);
  if (a !== e) throw new Error(`${message} expected ${e}, got ${a}`);
}

export function assert(condition: unknown, message = "assertion failed") {
  if (!condition) throw new Error(message);
}
