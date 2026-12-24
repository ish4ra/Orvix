// Orvix Managed v2: the additive `v: 2` request path of translate-subtitle-si
// (decisions D1 and D2 in docs/AI_SINHALA_V2_PLAN.md).
//
// The client is lib/ai_subtitles/translate/providers/orvix_managed_provider.dart.
// Request: POST JSON
//   {v: 2, target, tone, sourceLanguage, protocol, metadata, glossary,
//    before: [{en, si}], after: [en], items: [{id, en}]}
// with `Authorization: Bearer <user JWT>`. `{v: 2, probe: true}` checks the
// credentials and the day's quota without translating.
// Reply: `text/event-stream`. Each `data:` is one `<id>|<Sinhala>` line (the
// Sinhala escaped as in PromptBuilder.escapeText); `event: error` carries
// `{error, status, retryAfterSeconds?}`; `event: done` carries
// `{finishReason}` when the model stopped for a reason other than STOP;
// `data: [DONE]` ends the stream.
//
// Rules:
// - Only a verified, signed-in (non-anonymous) user may call it: 401
//   `auth_required` otherwise.
// - Each user has a daily cue quota (`ORVIX_AI_SI_V2_DAILY_CUE_LIMIT`, default
//   1500 cues per UTC day): 429 `daily_quota` with `resetAt` when it is used up.
//   Only cues that were delivered count.
// - A model that says nothing for a while is given up on, so that the app can
//   ask again while there is still time before the lines are spoken.
// - The Gemini key goes only in the `x-goog-api-key` header.
// - Nothing about a request's content, the user's token or the server key is
//   ever logged: `log` receives fixed messages and numbers only.

import {
  buildSystem,
  buildUser,
  cap,
  type ContextPair,
  escapeText,
  JSON_RESPONSE_SCHEMA,
  type PromptItem,
  type Protocol,
  type TitleMetadata,
  type Tone,
} from "./prompt.ts";

export const DEFAULT_MODEL = "gemini-3.1-flash-lite";
export const DEFAULT_DAILY_CUE_LIMIT = 1500;
export const MAX_ITEMS = 120;
export const MAX_TOTAL_CHARS = 48000;
export const GEMINI_BASE = "https://generativelanguage.googleapis.com/v1beta";

/** How long the model may take to start its reply, and then for each piece of it. */
export const MODEL_PATIENCE_MS = 20_000;
/** The same for a reply that comes in one piece (`protocol: "json"`). */
export const WHOLE_REPLY_PATIENCE_MS = 45_000;

/** Relaxed so film dialogue (violence, insults, adult themes) is translated. */
export const HARM_CATEGORIES = [
  "HARM_CATEGORY_HARASSMENT",
  "HARM_CATEGORY_HATE_SPEECH",
  "HARM_CATEGORY_SEXUALLY_EXPLICIT",
  "HARM_CATEGORY_DANGEROUS_CONTENT",
];

export interface QuotaResult {
  /** False when the cues asked for do not fit in what is left today. */
  allowed: boolean;
  /** Cues used today, after this call when it was allowed. */
  used: number;
  /** When the day's quota starts again (ISO 8601, UTC). */
  resetAt: string;
}

export interface QuotaStore {
  /**
   * Adds `cues` to the user's count for `day` (YYYY-MM-DD, UTC) if the total
   * stays within `limit`; `cues` 0 only reads. Throws when the store fails.
   */
  consume(userId: string, day: string, cues: number, limit: number): Promise<QuotaResult>;
  /** Gives back cues that were charged and not delivered. Best effort. */
  release(userId: string, day: string, cues: number): Promise<void>;
}

export interface V2Deps {
  /** The server's Gemini key, or undefined when it is not configured. */
  geminiApiKey: string | undefined;
  model: string;
  dailyCueLimit: number;
  /** The signed-in user behind `token`, or null for anon, guest or invalid tokens. Throws on failure. */
  verifyUser(token: string): Promise<{ id: string } | null>;
  quota: QuotaStore;
  fetch: typeof fetch;
  now(): Date;
  /** Keeps the function running for `work` after its reply is over. */
  background?(work: Promise<void>): void;
  /** Replaces both limits on the model's silence; for tests. */
  modelPatienceMs?: number;
  /** Receives fixed messages and numbers only. */
  log(message: string): void;
}

/** Reads `ORVIX_AI_SI_V2_DAILY_CUE_LIMIT`; anything but a positive integer is the default. */
export function parseDailyCueLimit(raw: string | undefined): number {
  const value = Number((raw ?? "").trim());
  return Number.isInteger(value) && value > 0 ? value : DEFAULT_DAILY_CUE_LIMIT;
}

const jsonHeaders = {
  "content-type": "application/json; charset=utf-8",
  "cache-control": "no-store",
};

function reply(status: number, body: Record<string, unknown>, headers: Record<string, string> = {}) {
  return new Response(JSON.stringify(body), { status, headers: { ...jsonHeaders, ...headers } });
}

export function utcDay(now: Date): string {
  return now.toISOString().slice(0, 10);
}

export function nextUtcMidnight(now: Date): string {
  const next = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() + 1));
  return next.toISOString();
}

/** The bearer token, or null when the header is missing or malformed. */
function bearer(req: Request): string | null {
  const header = req.headers.get("authorization") ?? "";
  const match = /^Bearer\s+(\S+)$/i.exec(header.trim());
  return match ? match[1] : null;
}

/**
 * The `role` claim of a JWT, read without verifying it. Only used to turn
 * away anon/service tokens before asking Auth; Auth does the verification.
 */
export function unverifiedRole(token: string): string | null {
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  try {
    const padded = parts[1].replace(/-/g, "+").replace(/_/g, "/");
    const json = JSON.parse(atob(padded + "=".repeat((4 - (padded.length % 4)) % 4)));
    return typeof json?.role === "string" ? json.role : null;
  } catch {
    return null;
  }
}

const ID = /^\d{1,6}[a-z]?$/;
const LANGUAGE = /^[A-Za-z]{2,3}(?:[-_][A-Za-z0-9]{2,8})?$/;

export interface V2Request {
  tone: Tone;
  protocol: Protocol;
  sourceLanguage: string;
  metadata: TitleMetadata;
  glossary: Record<string, string>;
  before: ContextPair[];
  after: string[];
  items: PromptItem[];
}

function shortText(value: unknown, max: number): string | undefined {
  if (typeof value !== "string") return undefined;
  const trimmed = value.trim();
  return trimmed && trimmed.length <= max ? trimmed : undefined;
}

function smallInt(value: unknown, max: number): number | undefined {
  return typeof value === "number" && Number.isInteger(value) && value >= 0 && value <= max
    ? value
    : undefined;
}

/** Validates a translation body; returns an error code instead when it is invalid. */
export function parseV2Body(body: Record<string, unknown>): V2Request | string {
  if (body.target !== undefined && body.target !== "si") return "unsupported_target";
  const tone: Tone = body.tone === "formal" ? "formal" : "spoken";
  const protocol: Protocol = body.protocol === "json" ? "json" : "lines";
  const sourceLanguage = typeof body.sourceLanguage === "string" && LANGUAGE.test(body.sourceLanguage)
    ? body.sourceLanguage
    : "en";

  const rawItems = body.items;
  if (!Array.isArray(rawItems) || rawItems.length === 0 || rawItems.length > MAX_ITEMS) {
    return "invalid_items";
  }
  const items: PromptItem[] = [];
  const seen = new Set<string>();
  let total = 0;
  for (const raw of rawItems) {
    if (!raw || typeof raw !== "object") return "invalid_items";
    const { id, en } = raw as Record<string, unknown>;
    if (typeof id !== "string" || !ID.test(id) || seen.has(id)) return "invalid_items";
    if (typeof en !== "string" || !en.trim()) return "invalid_items";
    // The client caps text at 1200 characters plus an ellipsis.
    if (en.length > 1201) return "segment_too_large";
    seen.add(id);
    total += en.length;
    items.push({ id, en });
  }
  if (total > MAX_TOTAL_CHARS) return "batch_too_large";

  const meta = body.metadata && typeof body.metadata === "object"
    ? body.metadata as Record<string, unknown>
    : {};
  const genres = Array.isArray(meta.genres)
    ? meta.genres.map((g) => shortText(g, 40)).filter((g): g is string => !!g).slice(0, 8)
    : [];
  const metadata: TitleMetadata = {
    title: shortText(meta.title, 200),
    year: smallInt(meta.year, 3000),
    kind: shortText(meta.kind, 20),
    genres,
    rating: shortText(meta.rating, 20),
    season: smallInt(meta.season, 10000),
    episode: smallInt(meta.episode, 100000),
  };
  for (const key of Object.keys(metadata) as (keyof TitleMetadata)[]) {
    if (metadata[key] === undefined) delete metadata[key];
  }

  const glossary: Record<string, string> = {};
  if (body.glossary && typeof body.glossary === "object" && !Array.isArray(body.glossary)) {
    for (const [name, value] of Object.entries(body.glossary as Record<string, unknown>).slice(0, 200)) {
      const si = shortText(value, 120);
      const en = shortText(name, 120);
      if (en && si) glossary[en] = si;
    }
  }
  const before: ContextPair[] = [];
  if (Array.isArray(body.before)) {
    for (const pair of body.before.slice(-6)) {
      if (!pair || typeof pair !== "object") continue;
      const { en, si } = pair as Record<string, unknown>;
      if (typeof en === "string" && typeof si === "string") before.push({ en: cap(en), si: cap(si) });
    }
  }
  const after = Array.isArray(body.after)
    ? body.after.filter((line): line is string => typeof line === "string").slice(0, 3).map(cap)
    : [];
  return { tone, protocol, sourceLanguage, metadata, glossary, before, after, items };
}

/** The Gemini request body for a validated request. */
export function geminiBody(request: V2Request): Record<string, unknown> {
  const json = request.protocol === "json";
  return {
    systemInstruction: {
      parts: [{ text: buildSystem(request.tone, request.sourceLanguage, request.protocol) }],
    },
    contents: [{
      role: "user",
      parts: [{
        text: buildUser(request.items, {
          metadata: request.metadata,
          glossary: request.glossary,
          before: request.before,
          after: request.after,
        }, request.sourceLanguage),
      }],
    }],
    safetySettings: HARM_CATEGORIES.map((category) => ({ category, threshold: "BLOCK_NONE" })),
    generationConfig: {
      temperature: 0.3,
      candidateCount: 1,
      maxOutputTokens: 8192,
      thinkingConfig: { thinkingLevel: "minimal" },
      ...(json ? { responseMimeType: "application/json", responseJsonSchema: JSON_RESPONSE_SCHEMA } : {}),
    },
  };
}

/** The Gemini URL for a validated request. Never carries the key. */
export function geminiUrl(model: string, protocol: Protocol): string {
  const name = encodeURIComponent(model);
  return protocol === "json"
    ? `${GEMINI_BASE}/models/${name}:generateContent`
    : `${GEMINI_BASE}/models/${name}:streamGenerateContent?alt=sse`;
}

// The same line pattern as the app's LineProtocolParser.
const ITEM_LINE = /^\s*(?:[-*•]\s*)?\[?(\d{1,6}[A-Za-z]?)\]?\.?\s*[|｜]\s?(.*)$/;

/** Turns model output lines into `<id>|<Sinhala>` lines for the requested ids, each id once. */
export class LineRelay {
  private partial = "";
  private readonly pending: Set<string>;
  private readonly total: number;

  constructor(ids: Iterable<string>) {
    this.pending = new Set(ids);
    this.total = this.pending.size;
  }

  /** How many items were passed on. */
  get emitted(): number {
    return this.total - this.pending.size;
  }

  add(chunk: string): string[] {
    this.partial += chunk;
    const lines = this.partial.split("\n");
    this.partial = lines.pop() ?? "";
    return lines.map((line) => this.take(line)).filter((line): line is string => line !== null);
  }

  close(): string[] {
    const rest = this.partial;
    this.partial = "";
    const line = rest ? this.take(rest) : null;
    return line === null ? [] : [line];
  }

  /** A translation from a JSON reply. */
  takeJson(id: string, si: string): string | null {
    const key = id.trim().toLowerCase();
    if (!this.pending.has(key) || !si.trim()) return null;
    this.pending.delete(key);
    return `${key}|${escapeText(si.trim())}`;
  }

  private take(raw: string): string | null {
    const line = raw.endsWith("\r") ? raw.slice(0, -1) : raw;
    const match = ITEM_LINE.exec(line);
    if (!match) return null;
    const id = match[1].toLowerCase();
    const text = match[2].trim();
    if (!this.pending.has(id) || !text) return null;
    this.pending.delete(id);
    return `${id}|${text}`;
  }
}

/** Reads text and the finish or block reason out of one Gemini response object. */
function absorb(decoded: unknown): { text: string; finishReason?: string; blockReason?: string } {
  const out: { text: string; finishReason?: string; blockReason?: string } = { text: "" };
  if (!decoded || typeof decoded !== "object") return out;
  const value = decoded as Record<string, unknown>;
  const feedback = value.promptFeedback as Record<string, unknown> | undefined;
  if (feedback && typeof feedback.blockReason === "string") out.blockReason = feedback.blockReason;
  const candidates = Array.isArray(value.candidates) ? value.candidates : [];
  const first = candidates[0] as Record<string, unknown> | undefined;
  if (first) {
    if (typeof first.finishReason === "string") out.finishReason = first.finishReason;
    const content = first.content as Record<string, unknown> | undefined;
    const parts = Array.isArray(content?.parts) ? content!.parts as Record<string, unknown>[] : [];
    for (const part of parts) {
      // Thought summaries are not translation output.
      if (typeof part?.text === "string" && part.thought !== true) out.text += part.text;
    }
  }
  return out;
}

/** The text of a reply as it comes in. Throws once `signal` fires, and lets go of the reply when left early. */
async function* textOf(
  body: ReadableStream<Uint8Array>,
  signal: AbortSignal,
  onPiece: () => void,
): AsyncGenerator<string> {
  const decoder = new TextDecoder();
  const reader = body.getReader();
  const letGo = () => void reader.cancel().catch(() => {});
  signal.addEventListener("abort", letGo);
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (signal.aborted) throw new Error("gave_up");
      if (done) break;
      onPiece();
      yield decoder.decode(value, { stream: true });
    }
    yield decoder.decode();
  } finally {
    signal.removeEventListener("abort", letGo);
    letGo();
  }
}

/** Splits SSE text into the `data` of each event. */
async function* sseData(text: AsyncIterable<string>): AsyncGenerator<string> {
  let buffer = "";
  let data: string[] = [];
  for await (const piece of text) {
    buffer += piece;
    let newline: number;
    while ((newline = buffer.indexOf("\n")) >= 0) {
      let line = buffer.slice(0, newline);
      buffer = buffer.slice(newline + 1);
      if (line.endsWith("\r")) line = line.slice(0, -1);
      if (line === "") {
        if (data.length) yield data.join("\n");
        data = [];
      } else if (line.startsWith("data:")) {
        data.push(line.slice(5).replace(/^ /, ""));
      }
    }
  }
  if (buffer.startsWith("data:")) data.push(buffer.slice(5).replace(/^ /, ""));
  if (data.length) yield data.join("\n");
}

function sse(event: string | null, data: string): string {
  return `${event ? `event: ${event}\n` : ""}data: ${data}\n\n`;
}

/** Google says how long to wait in the body (`RetryInfo`), not in a header. */
const RETRY_DELAY = /"retryDelay"\s*:\s*"(\d+(?:\.\d+)?)s"/;

/** How a failed Gemini call is reported to the app. Never "auth": that would ask the user to sign in. */
function upstreamFailure(status: number, text: string, retryAfter: string | null = null): {
  status: number;
  body: Record<string, unknown>;
} {
  if (status === 429) {
    const seconds = Number(retryAfter) || Number(RETRY_DELAY.exec(text)?.[1]);
    return {
      status: 429,
      body: {
        error: "rate_limited",
        status: 429,
        retryAfterSeconds: Number.isFinite(seconds) && seconds > 0 ? Math.ceil(seconds) : 20,
      },
    };
  }
  if (status === 401 || status === 403) {
    return { status: 503, body: { error: "ai_not_configured", status: 503 } };
  }
  if (status >= 500 || status === 408) {
    return { status: 503, body: { error: "translation_unavailable", status: 503 } };
  }
  return { status: 502, body: { error: "translation_failed", status: 502 } };
}

export async function handleV2(body: Record<string, unknown>, req: Request, deps: V2Deps): Promise<Response> {
  const token = bearer(req);
  const role = token ? unverifiedRole(token) : null;
  if (!token || role !== "authenticated") return reply(401, { error: "auth_required" });

  let user: { id: string } | null;
  try {
    user = await deps.verifyUser(token);
  } catch {
    deps.log("translate-subtitle-si v2: could not verify the user");
    return reply(503, { error: "auth_unavailable" });
  }
  if (!user) return reply(401, { error: "auth_required" });

  const now = deps.now();
  const day = utcDay(now);
  const limit = deps.dailyCueLimit;

  if (body.probe === true) {
    let state: QuotaResult;
    try {
      state = await deps.quota.consume(user.id, day, 0, limit);
    } catch {
      deps.log("translate-subtitle-si v2: quota store unavailable");
      return reply(503, { error: "quota_unavailable" });
    }
    if (!deps.geminiApiKey) return reply(503, { error: "ai_not_configured" });
    if (state.used >= limit) {
      return reply(429, { error: "daily_quota", resetAt: state.resetAt, limit });
    }
    return reply(200, { ok: true, limit, remaining: Math.max(0, limit - state.used), resetAt: state.resetAt });
  }

  if (!deps.geminiApiKey) return reply(503, { error: "ai_not_configured" });
  const request = parseV2Body(body);
  if (typeof request === "string") return reply(400, { error: request });

  const cues = request.items.length;
  let quota: QuotaResult;
  try {
    quota = await deps.quota.consume(user.id, day, cues, limit);
  } catch {
    deps.log("translate-subtitle-si v2: quota store unavailable");
    return reply(503, { error: "quota_unavailable" });
  }
  if (!quota.allowed) {
    return reply(429, { error: "daily_quota", resetAt: quota.resetAt || nextUtcMidnight(now), limit });
  }

  const relay = new LineRelay(request.items.map((item) => item.id));
  const abort = new AbortController();
  const patience = deps.modelPatienceMs ??
    (request.protocol === "json" ? WHOLE_REPLY_PATIENCE_MS : MODEL_PATIENCE_MS);
  let timer: ReturnType<typeof setTimeout> | undefined;
  const heard = () => {
    clearTimeout(timer);
    timer = setTimeout(() => abort.abort(), patience);
  };

  /** Ends the request: gives back, once, the cues that were not delivered. */
  let settled: Promise<void> | undefined;
  const settle = () => {
    clearTimeout(timer);
    return settled ??= (async () => {
      const undelivered = cues - relay.emitted;
      if (undelivered === 0) return;
      try {
        await deps.quota.release(user!.id, day, undelivered);
      } catch {
        deps.log("translate-subtitle-si v2: quota refund failed");
      }
    })();
  };

  const key = deps.geminiApiKey;
  const ask = () => {
    heard();
    return deps.fetch(geminiUrl(deps.model, request.protocol), {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-goog-api-key": key,
      },
      body: JSON.stringify(geminiBody(request)),
      signal: abort.signal,
    });
  };
  let upstream: Response | undefined;
  // The model is often too busy for a moment only, so it is asked twice.
  for (let attempt = 0; attempt < 2 && !abort.signal.aborted; attempt++) {
    await upstream?.body?.cancel().catch(() => {});
    try {
      upstream = await ask();
    } catch {
      upstream = undefined;
    }
    if (upstream && upstream.status < 500) break;
  }
  if (!upstream) {
    deps.log("translate-subtitle-si v2: model request failed (network)");
    await settle();
    return reply(503, { error: "translation_unavailable", status: 503 });
  }
  if (!upstream.ok || !upstream.body) {
    let text = "";
    try {
      for await (const piece of upstream.body ? textOf(upstream.body, abort.signal, heard) : []) {
        text += piece;
        if (text.length > 16 * 1024) break;
      }
    } catch { /* the status says enough */ }
    const failure = upstreamFailure(upstream.status, text, upstream.headers.get("retry-after"));
    deps.log(`translate-subtitle-si v2: model returned ${upstream.status}`);
    await settle();
    const headers: Record<string, string> = {};
    if (typeof failure.body.retryAfterSeconds === "number") {
      headers["retry-after"] = String(failure.body.retryAfterSeconds);
    }
    return reply(failure.status, failure.body, headers);
  }

  const source = textOf(upstream.body, abort.signal, heard);
  const encoder = new TextEncoder();
  let calledOff = false;
  const stream = new ReadableStream<Uint8Array>({
    async start(controller) {
      const send = (text: string) => {
        if (!calledOff) controller.enqueue(encoder.encode(text));
      };
      let finishReason: string | undefined;
      let failed = false;
      try {
        if (request.protocol === "json") {
          let text = "";
          for await (const piece of source) {
            text += piece;
            if (text.length > 4 * 1024 * 1024) throw new Error("too_large");
          }
          const parsed = absorb(JSON.parse(text));
          finishReason = parsed.blockReason ?? parsed.finishReason;
          let items: unknown = [];
          try {
            const decoded = JSON.parse(parsed.text);
            items = Array.isArray(decoded) ? decoded : decoded?.items;
          } catch {
            items = [];
          }
          for (const item of Array.isArray(items) ? items : []) {
            if (!item || typeof item !== "object") continue;
            const { id, si } = item as Record<string, unknown>;
            if (typeof id !== "string" || typeof si !== "string") continue;
            const line = relay.takeJson(id, si);
            if (line) send(sse(null, line));
          }
        } else {
          for await (const data of sseData(source)) {
            const trimmed = data.trim();
            if (!trimmed || trimmed === "[DONE]") continue;
            let decoded: unknown;
            try {
              decoded = JSON.parse(trimmed);
            } catch {
              continue;
            }
            const error = (decoded as Record<string, unknown>)?.error as Record<string, unknown> | undefined;
            if (error && typeof error === "object") {
              const code = typeof error.code === "number" ? error.code : 500;
              const failure = upstreamFailure(code, trimmed);
              deps.log(`translate-subtitle-si v2: model stream error ${code}`);
              send(sse("error", JSON.stringify(failure.body)));
              failed = true;
              break;
            }
            const parsed = absorb(decoded);
            if (parsed.blockReason) finishReason = parsed.blockReason;
            else if (parsed.finishReason) finishReason = parsed.finishReason;
            for (const line of relay.add(parsed.text)) send(sse(null, line));
          }
          if (!failed) for (const line of relay.close()) send(sse(null, line));
        }
        if (!failed) {
          if (finishReason && finishReason !== "STOP") {
            send(sse("done", JSON.stringify({ finishReason })));
          }
          send("data: [DONE]\n\n");
        }
      } catch {
        if (!calledOff) deps.log("translate-subtitle-si v2: model stream failed");
        send(sse("error", JSON.stringify({ error: "translation_unavailable", status: 503 })));
      } finally {
        await settle();
        if (!calledOff) controller.close();
      }
    },
    cancel() {
      // Nobody reads the rest: the viewer jumped ahead or left the film.
      calledOff = true;
      abort.abort();
      const refund = settle();
      deps.background?.(refund);
      return refund;
    },
  });
  return new Response(stream, {
    status: 200,
    headers: {
      "content-type": "text/event-stream; charset=utf-8",
      "cache-control": "no-store",
      "x-orvix-ai-quota-remaining": String(Math.max(0, limit - quota.used)),
    },
  });
}
