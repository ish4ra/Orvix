// Shared helpers for the translate-subtitle-si tests, which run with
// `deno test --no-remote` and no network or environment access.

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

export interface RecordedCall {
  url: string;
  method: string;
  headers: Record<string, string>;
  body: string;
}

/** Replaces globalThis.fetch for the duration of `run`. */
export async function withFetch<T>(
  handler: (call: RecordedCall) => Response | Promise<Response>,
  run: (calls: RecordedCall[]) => Promise<T>,
): Promise<T> {
  const original = globalThis.fetch;
  const calls: RecordedCall[] = [];
  globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
    const call = await record(input, init);
    calls.push(call);
    return handler(call);
  }) as typeof fetch;
  try {
    return await run(calls);
  } finally {
    globalThis.fetch = original;
  }
}

export async function record(input: string | URL | Request, init?: RequestInit): Promise<RecordedCall> {
  const request = new Request(input, init);
  const headers: Record<string, string> = {};
  request.headers.forEach((value, key) => headers[key] = value);
  return { url: request.url, method: request.method, headers, body: await request.text() };
}

/** Captures console output for the duration of `run`. */
export async function captureConsole<T>(run: () => Promise<T>): Promise<{ result: T; lines: string[] }> {
  const lines: string[] = [];
  const names = ["log", "info", "warn", "error", "debug"] as const;
  const saved = names.map((name) => console[name]);
  for (const name of names) {
    console[name] = (...args: unknown[]) => {
      lines.push(args.map((a) => typeof a === "string" ? a : JSON.stringify(a)).join(" "));
    };
  }
  try {
    return { result: await run(), lines };
  } finally {
    names.forEach((name, i) => console[name] = saved[i]);
  }
}

/** A JWT-shaped token with the given role claim (not signed; Auth is faked). */
export function fakeJwt(role: string, sub = "user"): string {
  const encode = (value: unknown) =>
    btoa(JSON.stringify(value)).replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
  return `${encode({ alg: "HS256", typ: "JWT" })}.${encode({ role, sub })}.signature`;
}
