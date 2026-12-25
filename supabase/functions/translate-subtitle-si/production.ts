// Production services for Orvix Managed v2: Supabase Auth to verify the
// user, and a database function for the per-user daily cue quota.
//
// The quota functions come from the migration
// 20261223120000_ai_sinhala_v2_quota.sql, which is applied by hand. Until
// then every v2 translation fails closed with 503 `quota_unavailable`, so
// deploying this function cannot hand out unmetered translation. v1 is not
// affected.

import { nextUtcMidnight, parseDailyCueLimit, type QuotaStore, DEFAULT_MODEL, type V2Deps } from "./v2.ts";

const TIMEOUT_MS = 8000;

function timed(fetcher: typeof fetch, url: string, init: RequestInit): Promise<Response> {
  return fetcher(url, { ...init, signal: AbortSignal.timeout(TIMEOUT_MS) });
}

export function productionV2Deps(env: (name: string) => string | undefined, fetcher: typeof fetch = fetch): V2Deps {
  const url = (env("SUPABASE_URL") ?? "").replace(/\/+$/, "");
  const anonKey = env("SUPABASE_ANON_KEY") ?? "";
  const serviceKey = env("SUPABASE_SERVICE_ROLE_KEY") ?? "";

  const quota: QuotaStore = {
    async consume(userId, day, cues, limit) {
      if (!url || !serviceKey) throw new Error("not_configured");
      const response = await timed(fetcher, `${url}/rest/v1/rpc/orvix_ai_si_v2_consume_quota`, {
        method: "POST",
        headers: {
          apikey: serviceKey,
          authorization: `Bearer ${serviceKey}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({ p_user_id: userId, p_day: day, p_cues: cues, p_limit: limit }),
      });
      if (!response.ok) {
        await response.body?.cancel();
        throw new Error(`quota_${response.status}`);
      }
      const data = await response.json();
      const row = Array.isArray(data) ? data[0] : data;
      if (!row || typeof row.allowed !== "boolean" || typeof row.used !== "number") {
        throw new Error("quota_shape");
      }
      return {
        allowed: row.allowed,
        used: row.used,
        resetAt: nextUtcMidnight(new Date(`${day}T00:00:00Z`)),
      };
    },
    async release(userId, day, cues) {
      if (!url || !serviceKey) return;
      const response = await timed(fetcher, `${url}/rest/v1/rpc/orvix_ai_si_v2_release_quota`, {
        method: "POST",
        headers: {
          apikey: serviceKey,
          authorization: `Bearer ${serviceKey}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({ p_user_id: userId, p_day: day, p_cues: cues }),
      });
      await response.body?.cancel();
    },
  };

  return {
    geminiApiKey: env("GEMINI_API_KEY") || undefined,
    model: (env("ORVIX_AI_SI_V2_MODEL") ?? "").trim() || DEFAULT_MODEL,
    dailyCueLimit: parseDailyCueLimit(env("ORVIX_AI_SI_V2_DAILY_CUE_LIMIT")),
    async verifyUser(token) {
      if (!url || !anonKey) throw new Error("not_configured");
      const response = await timed(fetcher, `${url}/auth/v1/user`, {
        headers: { apikey: anonKey, authorization: `Bearer ${token}` },
      });
      if (response.status === 401 || response.status === 403) {
        await response.body?.cancel();
        return null;
      }
      if (!response.ok) {
        await response.body?.cancel();
        throw new Error(`auth_${response.status}`);
      }
      const user = await response.json();
      if (!user || typeof user.id !== "string" || user.is_anonymous === true) return null;
      if (user.role !== undefined && user.role !== "authenticated") return null;
      return { id: user.id };
    },
    quota,
    fetch: fetcher,
    now: () => new Date(),
    background(work) {
      const runtime = (globalThis as { EdgeRuntime?: { waitUntil?(work: Promise<void>): void } }).EdgeRuntime;
      runtime?.waitUntil?.(work);
    },
    log: (message) => console.error(message),
  };
}
