// deno test --no-remote supabase/functions/translate-subtitle-si/
//
// The original request path (D2): requests from v0.7.9 and v0.7.10-beta.4
// (`segments` batches and single `text` cues) must behave exactly as before
// v2 was added, whatever else is in their body.
import { handleTranslateSubtitle, type TranslateDeps } from "./handler.ts";
import type { V2Deps } from "./v2.ts";
import { assert, assertEquals, captureConsole, withFetch } from "./test_support.ts";

const SERVER_KEY = "server-gemini-key-placeholder";
const LEGACY_URL =
  `https://generativelanguage.googleapis.com/v1beta/models/gemini-3.1-flash-lite:generateContent?key=${SERVER_KEY}`;

/** `null` means the server has no Gemini key configured. */
function deps(key: string | null = SERVER_KEY): TranslateDeps & { v2Used: boolean } {
  const out = {
    v2Used: false,
    geminiApiKey: () => key ?? undefined,
    v2: (): V2Deps => {
      out.v2Used = true;
      throw new Error("v2 must not be used for v1 requests");
    },
  };
  return out;
}

function legacyRequest(body: unknown, method = "POST"): Request {
  return new Request("https://example.test/functions/v1/translate-subtitle-si", {
    method,
    headers: {
      authorization: "Bearer guest-function-jwt",
      apikey: "guest-function-jwt",
      "content-type": "application/json",
      "x-orvix-gemini-key": "user-key-the-server-ignores",
    },
    body: method === "POST" ? (typeof body === "string" ? body : JSON.stringify(body)) : undefined,
  });
}

function gemini(text: string): Response {
  return Response.json({ candidates: [{ content: { parts: [{ text }] } }] });
}

Deno.test("v1 segments batch: same Gemini call and reply as before", async () => {
  const d = deps();
  await withFetch(() => gemini(JSON.stringify([" ආයුබෝවන් ", "ස්තූතියි"])), async (calls) => {
    const response = await handleTranslateSubtitle(
      legacyRequest({ title: "Film", segments: ["Hello there, my friend", "Thank you very much"] }),
      d,
    );
    assertEquals(response.status, 200);
    assertEquals(response.headers.get("content-type"), "application/json; charset=utf-8");
    assertEquals(await response.json(), { translations: ["ආයුබෝවන්", "ස්තූතියි"] });
    assertEquals(calls.length, 1);
    // v1 keeps its original request: the key in the query, JSON batch schema.
    assertEquals(calls[0].url, LEGACY_URL);
    assertEquals(calls[0].headers, { "content-type": "application/json" });
    const sent = JSON.parse(calls[0].body);
    assertEquals(sent.generationConfig, {
      maxOutputTokens: 32768,
      thinkingConfig: { thinkingLevel: "minimal" },
      responseMimeType: "application/json",
      responseSchema: { type: "ARRAY", items: { type: "STRING" } },
    });
    assert(sent.safetySettings === undefined, "v1 sends no safety settings");
    const prompt: string = sent.contents[0].parts[0].text;
    assert(prompt.startsWith("You are the Sinhala subtitle translator for Orvix"), "v1 prompt");
    assert(prompt.endsWith(`TITLE: Film\nSUBTITLE CUES JSON:\n["Hello there, my friend","Thank you very much"]`), "v1 prompt tail");
  });
  assert(!d.v2Used, "v2 services untouched");
});

Deno.test("v1 single text cue: same Gemini call and reply as before", async () => {
  await withFetch(() => gemini("  ඔයාට කොහොමද?  "), async (calls) => {
    const response = await handleTranslateSubtitle(
      legacyRequest({ title: "Film", text: "How are you doing?", context: ["a", 3, " b "] }),
      deps(),
    );
    assertEquals(response.status, 200);
    assertEquals(await response.json(), { translation: "ඔයාට කොහොමද?" });
    assertEquals(calls[0].url, LEGACY_URL);
    const sent = JSON.parse(calls[0].body);
    assertEquals(sent.generationConfig, { maxOutputTokens: 512, thinkingConfig: { thinkingLevel: "minimal" } });
    const prompt: string = sent.contents[0].parts[0].text;
    assert(prompt.includes("PREVIOUS DIALOGUE FOR CONTEXT:\na\nb\n\nCURRENT SUBTITLE:\nHow are you doing?"), "context");
  });
});

Deno.test("v1 bodies with other v values stay on v1", async () => {
  for (const v of [1, "2", null, 2.5]) {
    const d = deps();
    await withFetch(() => gemini("ආයුබෝවන්"), async () => {
      const response = await handleTranslateSubtitle(legacyRequest({ v, text: "Hello" }), d);
      assertEquals(response.status, 200, `v=${v}`);
      assertEquals(await response.json(), { translation: "ආයුබෝවන්" });
    });
    assert(!d.v2Used, `v=${v} must not reach v2`);
  }
});

Deno.test("v1 errors are unchanged", async () => {
  const cases: [Request, TranslateDeps, number, Record<string, unknown>][] = [
    [legacyRequest(null, "GET"), deps(), 405, { error: "method_not_allowed" }],
    [legacyRequest({ text: "Hello" }), deps(null), 503, {
      error: "ai_not_configured",
      message: "Orvix AI subtitles are not configured yet.",
    }],
    [legacyRequest("{not json"), deps(), 400, { error: "invalid_json" }],
    [legacyRequest({ segments: [] }), deps(), 400, { error: "invalid_segments" }],
    [legacyRequest({ segments: ["ok", 3] }), deps(), 400, { error: "invalid_segments" }],
    [legacyRequest({ segments: ["x".repeat(1201)] }), deps(), 400, { error: "segment_too_large" }],
    [legacyRequest({ text: "" }), deps(), 400, { error: "invalid_text" }],
    [legacyRequest({ v: 2 }, "GET"), deps(), 405, { error: "method_not_allowed" }],
  ];
  await withFetch(() => {
    throw new Error("no Gemini call expected");
  }, async (calls) => {
    for (const [request, d, status, body] of cases) {
      const response = await handleTranslateSubtitle(request, d);
      assertEquals(response.status, status);
      assertEquals(await response.json(), body);
    }
    assertEquals(calls.length, 0);
  });
});

Deno.test("v1 Gemini failures map as before", async () => {
  await withFetch(() => new Response("bad request", { status: 400 }), async () => {
    const { result } = await captureConsole(() =>
      handleTranslateSubtitle(legacyRequest({ segments: ["Hello there friend"] }), deps())
    );
    assertEquals(result.status, 502);
    assertEquals(await result.json(), { error: "translation_failed" });
  });
  await withFetch(() => gemini(JSON.stringify(["Hello there my friend"])), async () => {
    const response = await handleTranslateSubtitle(legacyRequest({ segments: ["Hello there my friend"] }), deps());
    assertEquals(response.status, 502);
    assertEquals(await response.json(), { error: "non_sinhala_translation" });
  });
  await withFetch(() => gemini(JSON.stringify(["එක", "දෙක"])), async () => {
    const response = await handleTranslateSubtitle(legacyRequest({ segments: ["One"] }), deps());
    assertEquals(response.status, 502);
    assertEquals(await response.json(), { error: "translation_count_mismatch" });
  });
});
