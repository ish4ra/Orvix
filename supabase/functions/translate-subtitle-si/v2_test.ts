// deno test --no-remote supabase/functions/translate-subtitle-si/
//
// Orvix Managed v2 (`v: 2`): signed-in users only, a per-user daily cue
// quota, the key only in the x-goog-api-key header, `<id>|<Sinhala>` SSE that
// the app's OrvixManagedProvider parses, and nothing sensitive in the logs.
import { handleTranslateSubtitle, type TranslateDeps } from "./handler.ts";
import { buildSystem, buildUser, escapeText } from "./prompt.ts";
import {
  DEFAULT_DAILY_CUE_LIMIT,
  parseDailyCueLimit,
  type QuotaResult,
  type QuotaStore,
  type V2Deps,
} from "./v2.ts";
import { productionV2Deps } from "./production.ts";
import { assert, assertEquals, captureConsole, fakeJwt, record, type RecordedCall } from "./test_support.ts";

const SERVER_KEY = "AIzaSy-server-key-placeholder-0123456789";
const USER_TOKEN = fakeJwt("authenticated", "user-1");
const ANON_TOKEN = fakeJwt("anon");
const SECRET_LINE = "The vault code is 4417, tell nobody";
const NOW = new Date("2026-12-12T08:30:00Z");

class MemoryQuota implements QuotaStore {
  used = new Map<string, number>();
  calls: string[] = [];
  fail = false;
  consume(userId: string, day: string, cues: number, limit: number): Promise<QuotaResult> {
    this.calls.push(`consume:${day}:${cues}`);
    if (this.fail) return Promise.reject(new Error("db down"));
    const key = `${userId}:${day}`;
    const used = this.used.get(key) ?? 0;
    const resetAt = "2026-12-13T00:00:00.000Z";
    if (used + cues > limit) return Promise.resolve({ allowed: false, used, resetAt });
    this.used.set(key, used + cues);
    return Promise.resolve({ allowed: true, used: used + cues, resetAt });
  }
  release(userId: string, day: string, cues: number): Promise<void> {
    this.calls.push(`release:${cues}`);
    const key = `${userId}:${day}`;
    this.used.set(key, Math.max(0, (this.used.get(key) ?? 0) - cues));
    return Promise.resolve();
  }
}

interface Harness {
  deps: TranslateDeps;
  v2: V2Deps;
  calls: RecordedCall[];
  logs: string[];
  quota: MemoryQuota;
  verified: string[];
}

function harness(upstream: (call: RecordedCall) => Response, options: { limit?: number } = {}): Harness {
  const calls: RecordedCall[] = [];
  const logs: string[] = [];
  const quota = new MemoryQuota();
  const verified: string[] = [];
  const v2: V2Deps = {
    geminiApiKey: SERVER_KEY,
    model: "gemini-3.1-flash-lite",
    dailyCueLimit: options.limit ?? 1500,
    verifyUser(token) {
      verified.push(token);
      return Promise.resolve(token === USER_TOKEN ? { id: "user-1" } : null);
    },
    quota,
    fetch: (async (input: string | URL | Request, init?: RequestInit) => {
      const call = await record(input, init);
      calls.push(call);
      return upstream(call);
    }) as typeof fetch,
    now: () => NOW,
    log: (message) => logs.push(message),
  };
  return {
    deps: { geminiApiKey: () => SERVER_KEY, v2: () => v2 },
    v2,
    calls,
    logs,
    quota,
    verified,
  };
}

function v2Request(body: Record<string, unknown>, token: string | null = USER_TOKEN): Request {
  const headers: Record<string, string> = {
    apikey: "sb_publishable_placeholder",
    "content-type": "application/json; charset=utf-8",
    accept: "text/event-stream",
  };
  if (token !== null) headers.authorization = `Bearer ${token}`;
  return new Request("https://example.test/functions/v1/translate-subtitle-si", {
    method: "POST",
    headers,
    body: JSON.stringify(body),
  });
}

// The body OrvixManagedProvider.buildBody sends.
function clientBody(items: { id: string; en: string }[], extra: Record<string, unknown> = {}) {
  return {
    v: 2,
    target: "si",
    tone: "spoken",
    sourceLanguage: "en",
    protocol: "lines",
    metadata: { title: "Heist", year: 2024, kind: "movie" },
    glossary: { Sam: "සෑම්" },
    before: [{ en: "Where were you?", si: "ඔයා කොහෙද හිටියේ?" }],
    after: ["Let's go."],
    items,
    ...extra,
  };
}

/** Gemini's streamGenerateContent?alt=sse reply, split into the given text chunks. */
function geminiSse(chunks: string[], finishReason = "STOP"): Response {
  const events = chunks.map((text, i) =>
    `data: ${JSON.stringify({
      candidates: [{
        content: { parts: [{ text }], role: "model" },
        ...(i === chunks.length - 1 ? { finishReason } : {}),
      }],
    })}\r\n\r\n`
  ).join("");
  return new Response(events, { headers: { "content-type": "text/event-stream" } });
}

// A port of the app's decodeSse + OrvixManagedProvider.translate parsing:
// returns the parsed items, the done reason and any error event.
async function parseLikeClient(response: Response) {
  const text = await response.text();
  const items: { id: string; text: string }[] = [];
  let finishReason: string | undefined;
  let error: Record<string, unknown> | undefined;
  let sawDone = false;
  for (const block of text.split("\n\n")) {
    if (!block.trim()) continue;
    let event = "message";
    const data: string[] = [];
    for (const line of block.split("\n")) {
      if (line.startsWith("event:")) event = line.slice(6).trim();
      else if (line.startsWith("data:")) data.push(line.slice(5).replace(/^ /, ""));
    }
    const payload = data.join("\n");
    if (event === "error") {
      error = JSON.parse(payload);
      break;
    }
    if (event === "done") {
      finishReason = JSON.parse(payload).finishReason;
      continue;
    }
    if (payload.trim() === "[DONE]") {
      sawDone = true;
      break;
    }
    const match = /^\s*(?:[-*•]\s*)?\[?(\d{1,6}[A-Za-z]?)\]?\.?\s*[|｜]\s?(.*)$/.exec(payload);
    if (match) items.push({ id: match[1].toLowerCase(), text: unescape(match[2].trim()).trim() });
  }
  return { items, finishReason, error, sawDone };
}

// PromptBuilder.unescapeText.
function unescape(text: string): string {
  let out = "";
  for (let i = 0; i < text.length;) {
    const c = text[i];
    if (c === "\\" && i + 1 < text.length && "\\|/".includes(text[i + 1])) {
      out += text[i + 1];
      i += 2;
      continue;
    }
    if (c === " " && text.startsWith(" / ", i)) {
      out += "\n";
      i += 3;
      continue;
    }
    out += c;
    i++;
  }
  return out;
}

Deno.test("v2 rejects guests, anon tokens and invalid users with 401 auth_required", async () => {
  const h = harness(() => {
    throw new Error("no model call expected");
  });
  const body = clientBody([{ id: "1", en: "Hello" }]);
  const cases: [string | null, string][] = [
    [null, "no Authorization header"],
    ["not-a-jwt", "malformed token"],
    [ANON_TOKEN, "the anon/guest function token"],
    [fakeJwt("service_role"), "a service token"],
    [fakeJwt("authenticated", "someone-else"), "a token Auth does not accept"],
  ];
  for (const [token, reason] of cases) {
    const response = await handleTranslateSubtitle(v2Request(body, token), h.deps);
    assertEquals(response.status, 401, reason);
    assertEquals(await response.json(), { error: "auth_required" }, reason);
  }
  // Only the JWT-shaped authenticated tokens reach Auth.
  assertEquals(h.verified.length, 1);
  assertEquals(h.calls.length, 0);
  assertEquals(h.quota.calls.length, 0);
  // The probe is guarded the same way.
  const probe = await handleTranslateSubtitle(v2Request({ v: 2, probe: true }, ANON_TOKEN), h.deps);
  assertEquals(probe.status, 401);
});

Deno.test("v2 streams id|si lines the app parses, key only in x-goog-api-key", async () => {
  const items = [
    { id: "17", en: "We need to go.\nNow!" },
    { id: "18a", en: "Who's there?" },
    { id: "18b", en: SECRET_LINE },
  ];
  const h = harness(() =>
    geminiSse([
      "17|අපි යන්න ඕනේ. / දැන්!\n18",
      "a|කවුද ඔතන?\nnote: ignore me\n99|not requested\n",
      "18b|එ\\|ක රහසක්",
    ])
  );
  const { result: response, lines } = await captureConsole(() =>
    handleTranslateSubtitle(v2Request(clientBody(items)), h.deps)
  );
  assertEquals(response.status, 200);
  assertEquals(response.headers.get("content-type"), "text/event-stream; charset=utf-8");
  const parsed = await parseLikeClient(response);
  assertEquals(parsed.items, [
    { id: "17", text: "අපි යන්න ඕනේ.\nදැන්!" },
    { id: "18a", text: "කවුද ඔතන?" },
    { id: "18b", text: "එ|ක රහසක්" },
  ]);
  assert(parsed.sawDone, "ends with [DONE]");
  assertEquals(parsed.finishReason, undefined);
  assertEquals(parsed.error, undefined);

  assertEquals(h.calls.length, 1);
  const call = h.calls[0];
  assertEquals(
    call.url,
    "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.1-flash-lite:streamGenerateContent?alt=sse",
  );
  assert(!call.url.includes("key="), "no key in the URL");
  assert(!call.url.includes(SERVER_KEY), "no key in the URL");
  assertEquals(call.headers["x-goog-api-key"], SERVER_KEY);
  assert(call.headers["authorization"] === undefined, "the user token is not forwarded");
  const sent = JSON.parse(call.body);
  assertEquals(sent.safetySettings, [
    { category: "HARM_CATEGORY_HARASSMENT", threshold: "BLOCK_NONE" },
    { category: "HARM_CATEGORY_HATE_SPEECH", threshold: "BLOCK_NONE" },
    { category: "HARM_CATEGORY_SEXUALLY_EXPLICIT", threshold: "BLOCK_NONE" },
    { category: "HARM_CATEGORY_DANGEROUS_CONTENT", threshold: "BLOCK_NONE" },
  ]);
  assertEquals(sent.generationConfig.thinkingConfig, { thinkingLevel: "minimal" });
  assertEquals(sent.systemInstruction.parts[0].text, buildSystem("spoken", "en", "lines"));
  assertEquals(
    sent.contents[0].parts[0].text,
    [
      "TITLE: Heist (2024) · movie",
      "GLOSSARY:",
      "Sam => සෑම්",
      "BEFORE:",
      "Where were you? => ඔයා කොහෙද හිටියේ?",
      "AFTER:",
      "Let's go.",
      "ITEMS:",
      "17|We need to go. / Now!",
      "18a|Who's there?",
      `18b|${SECRET_LINE}`,
    ].join("\n"),
  );
  assertEquals(h.quota.calls, ["consume:2026-12-12:3"]);
  // Nothing was logged on the happy path, by the handler or the console.
  assertEquals(h.logs, []);
  assertEquals(lines, []);
});

Deno.test("v2 json protocol uses generateContent and still replies with id|si SSE", async () => {
  const h = harness(() =>
    Response.json({
      candidates: [{
        content: { parts: [{ text: JSON.stringify({ items: [{ id: "4", si: "ඔව් | නැහැ\nහරි" }] }) }] },
        finishReason: "STOP",
      }],
    })
  );
  const response = await handleTranslateSubtitle(
    v2Request(clientBody([{ id: "4", en: "Yes or no\nfine" }], { protocol: "json", tone: "formal" })),
    h.deps,
  );
  assertEquals(response.status, 200);
  const parsed = await parseLikeClient(response);
  assertEquals(parsed.items, [{ id: "4", text: "ඔව් | නැහැ\nහරි" }]);
  const call = h.calls[0];
  assertEquals(
    call.url,
    "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.1-flash-lite:generateContent",
  );
  assertEquals(call.headers["x-goog-api-key"], SERVER_KEY);
  const sent = JSON.parse(call.body);
  assertEquals(sent.generationConfig.responseMimeType, "application/json");
  assertEquals(sent.systemInstruction.parts[0].text, buildSystem("formal", "en", "json"));
  assertEquals(escapeText("a | b\nc"), "a \\| b / c");
});

Deno.test("v2 reports a safety stop as event: done with the finish reason", async () => {
  const h = harness(() => geminiSse(["1|"], "SAFETY"));
  const response = await handleTranslateSubtitle(v2Request(clientBody([{ id: "1", en: "Hi" }])), h.deps);
  const parsed = await parseLikeClient(response);
  assertEquals(parsed.items, []);
  assertEquals(parsed.finishReason, "SAFETY");
  // Nothing was delivered, so the cue is given back.
  assertEquals(h.quota.calls, ["consume:2026-12-12:1", "release:1"]);
});

Deno.test("v2 enforces the per-user daily cue quota with 429 daily_quota", async () => {
  const h = harness(() => geminiSse(["1|එක\n2|දෙක\n3|තුන"]), { limit: 5 });
  const three = clientBody(["1", "2", "3"].map((id) => ({ id, en: `Line ${id}` })));
  const first = await handleTranslateSubtitle(v2Request(three), h.deps);
  assertEquals(first.status, 200);
  assertEquals(first.headers.get("x-orvix-ai-quota-remaining"), "2");
  await first.text();

  const second = await handleTranslateSubtitle(v2Request(three), h.deps);
  assertEquals(second.status, 429);
  const body = await second.json();
  assertEquals(body, { error: "daily_quota", resetAt: "2026-12-13T00:00:00.000Z", limit: 5 });
  assertEquals(h.calls.length, 1, "no model call once the quota is used");

  // The probe reports what is left without charging anything.
  const probe = await handleTranslateSubtitle(v2Request({ v: 2, probe: true }), h.deps);
  assertEquals(probe.status, 200);
  assertEquals(await probe.json(), {
    ok: true,
    limit: 5,
    remaining: 2,
    resetAt: "2026-12-13T00:00:00.000Z",
  });

  // A failing quota store fails closed.
  h.quota.fail = true;
  const closed = await handleTranslateSubtitle(v2Request(three), h.deps);
  assertEquals(closed.status, 503);
  assertEquals(await closed.json(), { error: "quota_unavailable" });
  assertEquals(h.calls.length, 1);
});

Deno.test("v2 daily limit comes from ORVIX_AI_SI_V2_DAILY_CUE_LIMIT", () => {
  assertEquals(DEFAULT_DAILY_CUE_LIMIT, 1500);
  assertEquals(parseDailyCueLimit(undefined), 1500);
  assertEquals(parseDailyCueLimit("300"), 300);
  for (const bad of ["", "0", "-5", "1.5", "lots"]) assertEquals(parseDailyCueLimit(bad), 1500, bad);
  const env: Record<string, string> = { ORVIX_AI_SI_V2_DAILY_CUE_LIMIT: "250", GEMINI_API_KEY: SERVER_KEY };
  const deps = productionV2Deps((name) => env[name]);
  assertEquals(deps.dailyCueLimit, 250);
  assertEquals(deps.model, "gemini-3.1-flash-lite");
});

Deno.test("v2 validates the batch and maps model failures without leaking them", async () => {
  const h = harness(() => new Response(JSON.stringify({ error: { message: `quota for key ${SERVER_KEY}` } }), {
    status: 429,
    headers: { "retry-after": "7" },
  }));
  for (const [body, error] of [
    [clientBody([]), "invalid_items"],
    [clientBody([{ id: "1", en: "a" }, { id: "1", en: "b" }]), "invalid_items"],
    [clientBody([{ id: "x1", en: "a" }]), "invalid_items"],
    [clientBody([{ id: "1", en: "a".repeat(1300) }]), "segment_too_large"],
    [clientBody([{ id: "1", en: "a" }], { target: "ta" }), "unsupported_target"],
  ] as [Record<string, unknown>, string][]) {
    const response = await handleTranslateSubtitle(v2Request(body), h.deps);
    assertEquals(response.status, 400, error);
    assertEquals(await response.json(), { error }, error);
  }
  const { result: limited, lines } = await captureConsole(() =>
    handleTranslateSubtitle(v2Request(clientBody([{ id: "1", en: SECRET_LINE }])), h.deps)
  );
  assertEquals(limited.status, 429);
  assertEquals(limited.headers.get("retry-after"), "7");
  const body = await limited.json();
  assertEquals(body, { error: "rate_limited", status: 429, retryAfterSeconds: 7 });
  // The model's own body (which names a quota) is not passed on, so the app
  // does not mistake an Orvix-wide limit for the user's daily quota.
  assert(!JSON.stringify(body).includes("quota"), "no upstream body");
  assertEquals(h.quota.calls, ["consume:2026-12-12:1", "release:1"]);
  assertEquals(lines, []);
  assertEquals(h.logs, ["translate-subtitle-si v2: model returned 429"]);

  const unauthorizedKey = harness(() => new Response("API key not valid", { status: 400 }));
  unauthorizedKey.v2.fetch = (() => Promise.resolve(new Response("denied", { status: 403 }))) as typeof fetch;
  const denied = await handleTranslateSubtitle(v2Request(clientBody([{ id: "1", en: "Hi" }])), unauthorizedKey.deps);
  // A bad server key is a server problem, never "sign in again".
  assertEquals(denied.status, 503);
  assertEquals(await denied.json(), { error: "ai_not_configured", status: 503 });
});

const THREE = [{ id: "1", en: "One" }, { id: "2", en: "Two" }, { id: "3", en: "Three" }];

/** Gemini's reply up to `chunks`, and then nothing more until somebody hangs up. */
function silentAfter(chunks: string[], onHangUp: () => void = () => {}): Response {
  const whole = geminiSse([...chunks, "never sent"]);
  return new Response(
    new ReadableStream<Uint8Array>({
      async start(controller) {
        const events = (await whole.text()).split("\r\n\r\n").slice(0, chunks.length);
        for (const event of events) controller.enqueue(new TextEncoder().encode(`${event}\r\n\r\n`));
      },
      cancel: onHangUp,
    }),
    { headers: { "content-type": "text/event-stream" } },
  );
}

Deno.test("v2 charges only the cues that were delivered", async () => {
  const short = harness(() => geminiSse(["1|එක\n2|දෙක"], "MAX_TOKENS"));
  const cut = await parseLikeClient(await handleTranslateSubtitle(v2Request(clientBody(THREE)), short.deps));
  assertEquals(cut.items.length, 2);
  assertEquals(cut.finishReason, "MAX_TOKENS");
  assertEquals(short.quota.calls, ["consume:2026-12-12:3", "release:1"]);

  const failing = harness(() =>
    new Response(`data: ${JSON.stringify({
      candidates: [{ content: { parts: [{ text: "1|එක\n" }] } }],
    })}\n\ndata: ${JSON.stringify({ error: { code: 503, message: "overloaded" } })}\n\n`)
  );
  const failed = await parseLikeClient(await handleTranslateSubtitle(v2Request(clientBody(THREE)), failing.deps));
  assertEquals(failed.items, [{ id: "1", text: "එක" }]);
  assertEquals(failed.error, { error: "translation_unavailable", status: 503 });
  assertEquals(failing.quota.calls, ["consume:2026-12-12:3", "release:2"]);
});

Deno.test("v2 passes on how long Google asks to wait", async () => {
  // As the Gemini API answers: no Retry-After header, the time in RetryInfo.
  const error = {
    code: 429,
    message: "You exceeded your current quota.",
    status: "RESOURCE_EXHAUSTED",
    details: [
      { "@type": "type.googleapis.com/google.rpc.QuotaFailure", violations: [{ quotaId: "PerMinute" }] },
      { "@type": "type.googleapis.com/google.rpc.RetryInfo", retryDelay: "36.4s" },
    ],
  };
  const expected = { error: "rate_limited", status: 429, retryAfterSeconds: 37 };
  const refused = harness(() => new Response(JSON.stringify({ error }, null, 2), { status: 429 }));
  const response = await handleTranslateSubtitle(v2Request(clientBody(THREE)), refused.deps);
  assertEquals(response.status, 429);
  assertEquals(response.headers.get("retry-after"), "37");
  assertEquals(await response.json(), expected);
  assertEquals(refused.calls.length, 1, "asking again would only make it longer");

  const later = harness(() => new Response(`data: ${JSON.stringify({ error })}\n\n`));
  const parsed = await parseLikeClient(await handleTranslateSubtitle(v2Request(clientBody(THREE)), later.deps));
  assertEquals(parsed.error, expected);

  const silent = harness(() => new Response("{}", { status: 429 }));
  const unknown = await handleTranslateSubtitle(v2Request(clientBody(THREE)), silent.deps);
  assertEquals((await unknown.json()).retryAfterSeconds, 20);
});

Deno.test("v2 asks a model that is too busy for a moment once more", async () => {
  let calls = 0;
  const once = harness(() => {
    calls++;
    if (calls === 1) return new Response("overloaded", { status: 503 });
    return geminiSse(["1|එක\n2|දෙක\n3|තුන"]);
  });
  const parsed = await parseLikeClient(await handleTranslateSubtitle(v2Request(clientBody(THREE)), once.deps));
  assertEquals(parsed.items.length, 3);
  assertEquals(once.quota.calls, ["consume:2026-12-12:3"]);
  assertEquals(once.logs, []);

  const always = harness(() => new Response("overloaded", { status: 503 }));
  const response = await handleTranslateSubtitle(v2Request(clientBody(THREE)), always.deps);
  assertEquals(response.status, 503);
  assertEquals(await response.json(), { error: "translation_unavailable", status: 503 });
  assertEquals(always.calls.length, 2);
  assertEquals(always.quota.calls, ["consume:2026-12-12:3", "release:3"]);
});

Deno.test("v2 gives up on a model that falls silent", async () => {
  const never = harness(() => new Response());
  never.v2.modelPatienceMs = 20;
  never.v2.fetch = ((_: unknown, init?: RequestInit) =>
    new Promise((_, reject) =>
      init!.signal!.addEventListener("abort", () => reject(new Error("aborted")))
    )) as typeof fetch;
  const response = await handleTranslateSubtitle(v2Request(clientBody(THREE)), never.deps);
  assertEquals(response.status, 503);
  assertEquals(await response.json(), { error: "translation_unavailable", status: 503 });
  assertEquals(never.quota.calls, ["consume:2026-12-12:3", "release:3"]);

  let hungUp = 0;
  const midway = harness(() => silentAfter(["1|එක\n", "2|දෙක\n"], () => hungUp++));
  midway.v2.modelPatienceMs = 20;
  const parsed = await parseLikeClient(await handleTranslateSubtitle(v2Request(clientBody(THREE)), midway.deps));
  assertEquals(parsed.items.map((item) => item.id), ["1", "2"]);
  assertEquals(parsed.error, { error: "translation_unavailable", status: 503 });
  assertEquals(midway.quota.calls, ["consume:2026-12-12:3", "release:1"]);
  assertEquals(hungUp, 1);
});

Deno.test("v2 stops the model once the app has called the request off", async () => {
  let hungUp = 0;
  const h = harness(() => silentAfter(["1|එක\n"], () => hungUp++));
  const background: Promise<void>[] = [];
  h.v2.background = (work) => void background.push(work);
  const { lines } = await captureConsole(async () => {
    const response = await handleTranslateSubtitle(v2Request(clientBody(THREE)), h.deps);
    const reader = response.body!.getReader();
    const first = await reader.read();
    assertEquals(new TextDecoder().decode(first.value), "data: 1|එක\n\n");
    await reader.cancel();
    await Promise.all(background);
  });
  assertEquals(background.length, 1, "the refund outlives the request");
  assertEquals(h.quota.calls, ["consume:2026-12-12:3", "release:2"]);
  assertEquals(hungUp, 1);
  // That is not a failure, so there is nothing to report.
  assertEquals([...h.logs, ...lines], []);
});

Deno.test("v2 never logs subtitle text, tokens or keys", async () => {
  const leaks = [SECRET_LINE, SERVER_KEY, USER_TOKEN, "4417", "ඔයා කොහෙද"];
  const scenarios: [string, () => Response][] = [
    ["ok", () => geminiSse([`1|${SECRET_LINE}`])],
    ["stream error", () =>
      new Response(`data: ${JSON.stringify({ error: { code: 500, message: SECRET_LINE } })}\n\n`)],
    ["broken stream", () => new Response("data: {not json\n\n")],
    ["server error", () => new Response(`${SECRET_LINE} ${SERVER_KEY}`, { status: 500 })],
    ["network", () => {
      throw new Error(`${SECRET_LINE} ${SERVER_KEY}`);
    }],
  ];
  for (const [name, upstream] of scenarios) {
    const h = harness(upstream);
    const { result, lines } = await captureConsole(async () => {
      const response = await handleTranslateSubtitle(
        v2Request(clientBody([{ id: "1", en: SECRET_LINE }])),
        h.deps,
      );
      return { status: response.status, text: await response.text() };
    });
    const logged = [...h.logs, ...lines].join("\n");
    for (const leak of leaks) {
      assert(!logged.includes(leak), `${name}: log leaked ${leak.slice(0, 6)}…`);
    }
    // Error replies carry codes, not upstream text.
    if (name !== "ok") {
      assert(!result.text.includes(SECRET_LINE) && !result.text.includes(SERVER_KEY), `${name}: reply leaked`);
    }
  }
});

Deno.test("v2 prompt matches the app's PromptBuilder for other languages and long cues", () => {
  const user = buildUser(
    [{ id: "1", en: `${"word ".repeat(300)}end` }],
    { metadata: {}, glossary: {}, before: [], after: [] },
    "ko",
  );
  const [first, second, third] = user.split("\n");
  assertEquals(first, "SOURCE LANGUAGE: ko");
  assertEquals(second, "ITEMS:");
  assert(third.startsWith("1|word word") && third.endsWith("…"), "capped at a word");
  assert(third.length <= "1|".length + 1200, "cap length");
  assert(buildSystem("spoken", "ko-KR", "lines").startsWith("You translate Korean film and TV subtitles"), "language name");
});

Deno.test("production services: anonymous users are guests, a missing quota function fails closed", async () => {
  const env: Record<string, string> = {
    SUPABASE_URL: "https://project.example.test/",
    SUPABASE_ANON_KEY: "anon-placeholder",
    SUPABASE_SERVICE_ROLE_KEY: "service-placeholder",
  };
  const calls: RecordedCall[] = [];
  let authUser: Record<string, unknown> = { id: "user-1", role: "authenticated" };
  const fetcher = (async (input: string | URL | Request, init?: RequestInit) => {
    const call = await record(input, init);
    calls.push(call);
    if (call.url.endsWith("/auth/v1/user")) return Response.json(authUser);
    return new Response("{}", { status: 404 });
  }) as typeof fetch;
  const deps = productionV2Deps((name) => env[name], fetcher);

  assertEquals(await deps.verifyUser(USER_TOKEN), { id: "user-1" });
  assertEquals(calls[0].url, "https://project.example.test/auth/v1/user");
  assertEquals(calls[0].headers.authorization, `Bearer ${USER_TOKEN}`);
  authUser = { id: "user-2", role: "authenticated", is_anonymous: true };
  assertEquals(await deps.verifyUser(USER_TOKEN), null);

  let failed = false;
  try {
    await deps.quota.consume("user-1", "2026-12-12", 3, 1500);
  } catch {
    failed = true;
  }
  assert(failed, "a missing quota function throws, so v2 answers 503");
  assertEquals(calls[2].url, "https://project.example.test/rest/v1/rpc/orvix_ai_si_v2_consume_quota");
  assertEquals(deps.modelPatienceMs, undefined, "the limits of v2.ts apply");
  deps.background!(Promise.resolve()); // Outside the Edge Runtime there is nothing to tell.
  assertEquals(JSON.parse(calls[2].body), { p_user_id: "user-1", p_day: "2026-12-12", p_cues: 3, p_limit: 1500 });
});
