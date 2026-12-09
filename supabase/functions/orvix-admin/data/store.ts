// The data the Control Center reads, behind one small interface so every
// domain can be tested with fixtures instead of a Supabase project.
//
// * Database aggregates come from the orvix_cc_* functions
//   (supabase/migrations/20261203120000_control_center_v2_analytics.sql),
//   called with the service role. They are the authoritative source for
//   every telemetry metric.
// * Account names and emails come from Supabase Auth (admin API).

import { type Issue, ok, type Section, unavailable } from "../core/section.ts";

export type AuthUser = {
  id: string;
  email?: string | null;
  created_at?: string | null;
  last_sign_in_at?: string | null;
  email_confirmed_at?: string | null;
  user_metadata?: Record<string, unknown> | null;
};

export type StoreErrorKind = "migration_missing" | "invalid_argument" | "timeout" | "query_failed";

export class StoreError extends Error {
  constructor(readonly kind: StoreErrorKind, message: string) {
    super(message);
  }
}

export interface AnalyticsStore {
  /// Calls one orvix_cc_* database function. Throws StoreError.
  rpc(fn: string, args: Record<string, unknown>): Promise<unknown>;
  /// Every Supabase Auth user, up to a cap. Throws StoreError.
  listUsers(): Promise<{ users: AuthUser[]; truncated: boolean }>;
}

/// Minimal shape of the supabase-js client used here (keeps this module
/// free of remote imports so it is testable with `deno test --no-remote`).
export type SupabaseLike = {
  rpc(fn: string, args: Record<string, unknown>): PromiseLike<{ data: unknown; error: unknown }>;
  auth: {
    admin: {
      listUsers(options: { page: number; perPage: number }): PromiseLike<{
        data: { users?: AuthUser[] } | null;
        error: unknown;
      }>;
    };
  };
};

export const MIGRATION = "20261203120000_control_center_v2_analytics.sql";
export const RPC_TIMEOUT_MS = 15000;
const USERS_PER_PAGE = 1000;
const MAX_USER_PAGES = 10;

/// Maps a PostgREST/PostgreSQL error to a kind. The raw error is logged by
/// the caller, never returned to the page.
export function classifyDbError(error: unknown): StoreErrorKind {
  const code = String((error as { code?: unknown })?.code ?? "");
  // PGRST202: function not in the schema cache; 42883: undefined function.
  if (code === "PGRST202" || code === "42883") return "migration_missing";
  if (code === "22023" || code === "22P02") return "invalid_argument";
  if (code === "57014") return "timeout";
  return "query_failed";
}

function withTimeout<T>(promise: PromiseLike<T>, ms: number): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  return Promise.race([
    Promise.resolve(promise),
    new Promise<T>((_, reject) => {
      timer = setTimeout(() => reject(new StoreError("timeout", "timed out")), ms);
    }),
  ]).finally(() => clearTimeout(timer));
}

export class SupabaseStore implements AnalyticsStore {
  constructor(
    private readonly client: SupabaseLike,
    private readonly log: (message: string, error?: unknown) => void,
    private readonly timeoutMs = RPC_TIMEOUT_MS,
  ) {}

  async rpc(fn: string, args: Record<string, unknown>): Promise<unknown> {
    let result: { data: unknown; error: unknown };
    try {
      result = await withTimeout(this.client.rpc(fn, args), this.timeoutMs);
    } catch (error) {
      if (error instanceof StoreError) throw error;
      this.log(`orvix admin ${fn} failed`, error);
      throw new StoreError("query_failed", "request failed");
    }
    if (result.error) {
      this.log(`orvix admin ${fn} failed`, result.error);
      throw new StoreError(classifyDbError(result.error), "database error");
    }
    return result.data;
  }

  async listUsers(): Promise<{ users: AuthUser[]; truncated: boolean }> {
    const users: AuthUser[] = [];
    for (let page = 1; page <= MAX_USER_PAGES; page++) {
      let result;
      try {
        result = await withTimeout(this.client.auth.admin.listUsers({ page, perPage: USERS_PER_PAGE }), this.timeoutMs);
      } catch (error) {
        if (error instanceof StoreError) throw error;
        this.log("orvix admin user list failed", error);
        throw new StoreError("query_failed", "request failed");
      }
      if (result.error) {
        this.log("orvix admin user list failed", result.error);
        throw new StoreError("query_failed", "auth error");
      }
      const batch = result.data?.users ?? [];
      users.push(...batch);
      if (batch.length < USERS_PER_PAGE) return { users, truncated: false };
    }
    return { users, truncated: true };
  }
}

export function storeIssue(error: unknown, source: string): Issue {
  const kind = error instanceof StoreError ? error.kind : "query_failed";
  switch (kind) {
    case "migration_missing":
      return {
        code: "migration_missing",
        severity: "error",
        message: `The database function behind ${source} is missing. Apply migration ${MIGRATION}.`,
      };
    case "timeout":
      return { code: "timeout", severity: "error", message: `${source} did not answer in time.` };
    case "invalid_argument":
      return { code: "invalid_argument", severity: "error", message: `${source} rejected the request parameters.` };
    default:
      return { code: "query_failed", severity: "error", message: `${source} could not be read.` };
  }
}

export type Timing = { source: string; ms: number; status: "ok" | "failed"; issue: Issue | null };

/// Per-request access to the store: one clock, memoized calls (an overview
/// that needs the same aggregate twice reads it once), and timings for the
/// health view.
export class RequestContext {
  readonly nowIso: string;
  readonly timings: Timing[] = [];
  private readonly memo = new Map<string, Promise<Section<unknown>>>();

  constructor(
    readonly store: AnalyticsStore,
    readonly now: number,
    private readonly clock: () => number = Date.now,
  ) {
    this.nowIso = new Date(now).toISOString();
  }

  /// `p_now` is always this request's clock.
  /// With `allowNull`, a null answer is data ("not found"), not a failure.
  rpc<T>(fn: string, args: Record<string, unknown> = {}, allowNull = false): Promise<Section<T>> {
    const fullArgs = { p_now: this.nowIso, ...args };
    const key = `${fn}:${JSON.stringify(fullArgs)}`;
    if (!this.memo.has(key)) {
      this.memo.set(
        key,
        this.measure(`database:${fn}`, async () => (await this.store.rpc(fn, fullArgs)) as T, allowNull),
      );
    }
    return this.memo.get(key)! as Promise<Section<T>>;
  }

  users(): Promise<Section<{ users: AuthUser[]; truncated: boolean }>> {
    const key = "auth:users";
    if (!this.memo.has(key)) {
      this.memo.set(key, this.measure(key, () => this.store.listUsers()));
    }
    return this.memo.get(key)! as Promise<Section<{ users: AuthUser[]; truncated: boolean }>>;
  }

  private async measure<T>(source: string, work: () => Promise<T>, allowNull = false): Promise<Section<T>> {
    const started = this.clock();
    try {
      const data = await work();
      this.timings.push({ source, ms: this.clock() - started, status: "ok", issue: null });
      if ((data === null || data === undefined) && !allowNull) {
        const issue: Issue = { code: "empty_response", severity: "error", message: `${source} returned nothing.` };
        return unavailable([source], [issue]);
      }
      return ok(data as T, [source], this.nowIso);
    } catch (error) {
      const issue = storeIssue(error, source);
      this.timings.push({ source, ms: this.clock() - started, status: "failed", issue });
      return unavailable([source], [issue]);
    }
  }
}
