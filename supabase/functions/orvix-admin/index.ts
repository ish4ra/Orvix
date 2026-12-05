import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { Loaders, runAction } from "./actions.ts";
import { fetchGithubReleases, GithubReleaseCache } from "./data/github.ts";
import { RequestContext, type SupabaseLike, SupabaseStore } from "./data/store.ts";
import { handleAdminRequest } from "./http/handler.ts";

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
// Optional read-only token. Without it GitHub's shared unauthenticated limit
// (60 requests/hour per egress IP) applies and draft releases stay hidden.
const githubToken = Deno.env.get("ORVIX_GITHUB_TOKEN") ?? null;

const db = createClient(supabaseUrl, serviceRoleKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});

/// The single Control Center owner. Every other account gets 403.
const ownerUserId = "87ac8a23-e207-408c-ab7d-65412353fc72";

/// GitHub answers are cached per isolate for 10 minutes and served as stale
/// when a refresh fails.
const githubCache = new GithubReleaseCache(10 * 60 * 1000);

const log = (message: string, error?: unknown) => console.error(message, error);
const store = new SupabaseStore(db as unknown as SupabaseLike, log);

Deno.serve((req: Request) =>
  handleAdminRequest(req, {
    async isOwner(token) {
      const { data, error } = await db.auth.getUser(token);
      return !error && data.user?.id === ownerUserId;
    },
    runAction(action, params) {
      const ctx = new RequestContext(store, Date.now());
      const loaders = new Loaders(
        ctx,
        () => githubCache.get(() => fetchGithubReleases({ repo: "ish4ra/Orvix", token: githubToken })),
      );
      return runAction(action, params, loaders);
    },
    log,
  })
);
