// deno test --allow-read --no-remote supabase/functions/translate-subtitle-si/
//
// The app and this function agree on every request and reply. Both sides are
// checked against one file, so neither can change alone:
// test/fixtures/ai_subtitles/orvix_managed_v2.json is also read by
// test/ai_subtitles/orvix_managed_contract_test.dart.
import { handleTranslateSubtitle } from "./handler.ts";
import type { QuotaResult, V2Deps } from "./v2.ts";
import { assertEquals, fakeJwt, record, type RecordedCall } from "./test_support.ts";

interface Failure {
  when: string;
  status: number;
  retryAfter?: string;
  body: Record<string, unknown>;
}

const contract = JSON.parse(
  await Deno.readTextFile(new URL("../../../test/fixtures/ai_subtitles/orvix_managed_v2.json", import.meta.url)),
);

/** A server on which everything works, except for what `broken` replaces. */
function server(reply: () => Response, broken: Partial<V2Deps> = {}) {
  const asked: RecordedCall[] = [];
  const free: QuotaResult = { allowed: true, used: 0, resetAt: "2026-12-13T00:00:00.000Z" };
  const deps: V2Deps = {
    geminiApiKey: "server-key-placeholder",
    model: "gemini-3.1-flash-lite",
    dailyCueLimit: 1500,
    verifyUser: () => Promise.resolve({ id: "user-1" }),
    quota: { consume: () => Promise.resolve(free), release: () => Promise.resolve() },
    fetch: (async (input: string | URL | Request, init?: RequestInit) => {
      asked.push(await record(input, init));
      return reply();
    }) as typeof fetch,
    now: () => new Date("2026-12-12T08:30:00Z"),
    log: () => {},
    ...broken,
  };
  const send = (body: unknown, token = fakeJwt("authenticated")) =>
    handleTranslateSubtitle(
      new Request("https://example.test/functions/v1/translate-subtitle-si", {
        method: "POST",
        headers: { authorization: `Bearer ${token}`, "content-type": "application/json; charset=utf-8" },
        body: JSON.stringify(body),
      }),
      { geminiApiKey: () => deps.geminiApiKey, v2: () => deps },
    );
  return { asked, send };
}

/** What Gemini streams for `chunks` of model output. */
function gemini(chunks: string[], finishReason = "STOP"): Response {
  return new Response(
    chunks.map((text, i) =>
      `data: ${JSON.stringify({
        candidates: [{
          content: { parts: [{ text }], role: "model" },
          ...(i === chunks.length - 1 ? { finishReason } : {}),
        }],
      })}\r\n\r\n`
    ).join(""),
    { headers: { "content-type": "text/event-stream" } },
  );
}

Deno.test("contract: the app's request gets the reply the app expects", async () => {
  const { request, prompt, modelOutput, reply } = contract.translate;
  const { asked, send } = server(() => gemini(modelOutput));
  const response = await send(request);
  assertEquals(response.status, 200);
  assertEquals(await response.text(), reply);
  const sent = JSON.parse(asked[0].body);
  assertEquals(sent.systemInstruction.parts[0].text, prompt.system);
  assertEquals(sent.contents[0].parts[0].text, prompt.user);
});

Deno.test("contract: a reply that Gemini's filter cut off", async () => {
  const { modelOutput, finishReason, reply } = contract.refused;
  const { send } = server(() => gemini(modelOutput, finishReason));
  assertEquals(await (await send(contract.translate.request)).text(), reply);
});

Deno.test("contract: a reply that breaks off", async () => {
  const { modelOutput, reply } = contract.brokenOff;
  const { send } = server(() => {
    const text = gemini(modelOutput, "").text();
    const failed = 'data: {"error":{"code":503,"status":"UNAVAILABLE"}}\r\n\r\n';
    return new Response(
      new ReadableStream({
        async start(controller) {
          controller.enqueue(new TextEncoder().encode(await text + failed));
          controller.close();
        },
      }),
    );
  });
  assertEquals(await (await send(contract.translate.request)).text(), reply);
});

Deno.test("contract: Test Connection", async () => {
  const response = await server(() => gemini([])).send(contract.probe.request);
  assertEquals(response.status, 200);
  assertEquals(await response.json(), contract.probe.reply);
});

const failing: Record<string, () => Promise<Response>> = {
  "a guest": () => server(() => gemini([])).send(contract.translate.request, fakeJwt("anon")),
  "Supabase Auth is down": () =>
    server(() => gemini([]), { verifyUser: () => Promise.reject(new Error("down")) })
      .send(contract.translate.request),
  "the quota functions are missing": () =>
    server(() => gemini([]), {
      quota: { consume: () => Promise.reject(new Error("quota_404")), release: () => Promise.resolve() },
    }).send(contract.translate.request),
  "the server has no Gemini key": () =>
    server(() => gemini([]), { geminiApiKey: undefined }).send(contract.translate.request),
  "the user's day is used up": () =>
    server(() => gemini([]), {
      quota: {
        consume: () => Promise.resolve({ allowed: false, used: 1499, resetAt: "2026-12-13T00:00:00.000Z" }),
        release: () => Promise.resolve(),
      },
    }).send(contract.translate.request),
  "Gemini limits the server's key": () =>
    server(() => new Response("{}", { status: 429 })).send(contract.translate.request),
  "Gemini refuses the server's key": () =>
    server(() => new Response("{}", { status: 403 })).send(contract.translate.request),
  "Gemini is down": () => server(() => new Response("{}", { status: 500 })).send(contract.translate.request),
  "Gemini does not know the model": () =>
    server(() => new Response("{}", { status: 404 })).send(contract.translate.request),
};

Deno.test("contract: failures", async () => {
  const listed = (contract.failures as Failure[]).filter((failure) => failure.when !== "v2 is not deployed");
  assertEquals(listed.map((failure) => failure.when), Object.keys(failing));
  for (const { when, status, retryAfter, body } of listed) {
    const response = await failing[when]();
    assertEquals(response.status, status, when);
    assertEquals(response.headers.get("retry-after"), retryAfter ?? null, when);
    assertEquals(await response.json(), body, when);
  }
});

Deno.test("contract: v1 alone answers a v2 request like this", async () => {
  // A project where only the function from before v2 is deployed.
  const { handleV1 } = await import("./v1.ts");
  const { status, body } = (contract.failures as Failure[]).find((failure) => failure.when === "v2 is not deployed")!;
  const response = await handleV1(
    new Request("https://example.test/", { method: "POST", body: JSON.stringify(contract.translate.request) }),
    "server-key-placeholder",
  );
  assertEquals(response.status, status);
  assertEquals(await response.json(), body);
});
