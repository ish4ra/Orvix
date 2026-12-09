// Reads GitHub releases for the Control Center: pages through the REST API
// and keeps the last good answer in memory. Interpreting the releases
// (channels, download totals) is domains/releases.ts.

// deno-lint-ignore no-explicit-any
type AnyRow = Record<string, any>;

export type GithubErrorCode =
  | "rate_limited"
  | "http_error"
  | "timeout"
  | "network"
  | "invalid_response";

export type GithubError = {
  code: GithubErrorCode;
  message: string;
  http_status: number | null;
  rate_limit_reset_at: string | null;
};

export type GithubFetchResult = {
  ok: boolean;
  releases: AnyRow[];
  fetched_at: string;
  pages: number;
  /// True when the page cap stopped the walk before GitHub ran out of pages.
  truncated: boolean;
  error: GithubError | null;
};

export type FetchLike = (input: string, init?: RequestInit) => Promise<Response>;

export type GithubFetchOptions = {
  repo: string;
  token?: string | null;
  perPage?: number;
  maxPages?: number;
  timeoutMs?: number;
  fetchImpl?: FetchLike;
  now?: () => number;
};

function rateLimitError(response: Response): GithubError | null {
  const remaining = response.headers.get("x-ratelimit-remaining");
  const isLimited = response.status === 429 ||
    (response.status === 403 && remaining === "0");
  if (!isLimited) return null;
  const reset = Number(response.headers.get("x-ratelimit-reset"));
  return {
    code: "rate_limited",
    message: "GitHub API rate limit reached",
    http_status: response.status,
    rate_limit_reset_at: Number.isFinite(reset) && reset > 0
      ? new Date(reset * 1000).toISOString()
      : null,
  };
}

/// Walks every release page (newest first) until GitHub returns a short page
/// or the page cap is reached. Releases seen twice (a release published
/// while paging shifts the pages) are kept once.
export async function fetchGithubReleases(
  options: GithubFetchOptions,
): Promise<GithubFetchResult> {
  const fetchImpl = options.fetchImpl ?? fetch;
  const perPage = options.perPage ?? 100;
  const maxPages = options.maxPages ?? 10;
  const timeoutMs = options.timeoutMs ?? 5000;
  const now = options.now ?? Date.now;

  const headers: Record<string, string> = {
    Accept: "application/vnd.github+json",
    "User-Agent": "Orvix-Control-Center",
    "X-GitHub-Api-Version": "2022-11-28",
  };
  if (options.token) headers.Authorization = `Bearer ${options.token}`;

  const seen = new Set<string>();
  const releases: AnyRow[] = [];
  let pages = 0;
  let truncated = false;

  const fail = (error: GithubError): GithubFetchResult => ({
    ok: false,
    releases: [],
    fetched_at: new Date(now()).toISOString(),
    pages,
    truncated: false,
    error,
  });

  for (let page = 1; page <= maxPages; page++) {
    let response: Response;
    try {
      response = await fetchImpl(
        `https://api.github.com/repos/${options.repo}/releases?per_page=${perPage}&page=${page}`,
        { headers, signal: AbortSignal.timeout(timeoutMs) },
      );
    } catch (error) {
      const name = (error as { name?: string })?.name ?? "";
      const timedOut = name === "TimeoutError" || name === "AbortError";
      return fail({
        code: timedOut ? "timeout" : "network",
        message: timedOut ? "GitHub did not answer in time" : "GitHub could not be reached",
        http_status: null,
        rate_limit_reset_at: null,
      });
    }

    if (!response.ok) {
      return fail(rateLimitError(response) ?? {
        code: "http_error",
        message: `GitHub answered HTTP ${response.status}`,
        http_status: response.status,
        rate_limit_reset_at: null,
      });
    }

    let body: unknown;
    try {
      body = await response.json();
    } catch {
      body = null;
    }
    if (!Array.isArray(body)) {
      return fail({
        code: "invalid_response",
        message: "GitHub returned an unexpected response",
        http_status: response.status,
        rate_limit_reset_at: null,
      });
    }

    pages = page;
    for (const release of body as AnyRow[]) {
      const key = String(release?.id ?? release?.tag_name ?? "");
      if (!key || seen.has(key)) continue;
      seen.add(key);
      releases.push(release);
    }

    const hasNext = (response.headers.get("link") ?? "").includes('rel="next"');
    if (body.length < perPage && !hasNext) break;
    if (page === maxPages) truncated = true;
  }

  return {
    ok: true,
    releases,
    fetched_at: new Date(now()).toISOString(),
    pages,
    truncated,
    error: null,
  };
}

export type CachedGithubResult = GithubFetchResult & {
  /// "live": fetched for this request. "cache": a fresh cached copy.
  /// "stale": GitHub failed and the last good copy is served instead.
  source: "live" | "cache" | "stale";
  /// The error of the latest attempt, even when stale data is served.
  last_error: GithubError | null;
};

/// Keeps the last good GitHub answer for `ttlMs` so dashboard refreshes do
/// not spend the shared unauthenticated rate limit, and serves it (marked
/// stale) when GitHub later fails.
export class GithubReleaseCache {
  private value: GithubFetchResult | null = null;
  private storedAt = 0;
  private inFlight: Promise<CachedGithubResult> | null = null;

  constructor(
    private readonly ttlMs: number,
    private readonly now: () => number = Date.now,
  ) {}

  get(loader: () => Promise<GithubFetchResult>): Promise<CachedGithubResult> {
    if (this.value && this.now() - this.storedAt < this.ttlMs) {
      return Promise.resolve({ ...this.value, source: "cache", last_error: null });
    }
    if (this.inFlight) return this.inFlight;
    this.inFlight = (async () => {
      try {
        const result = await loader();
        if (result.ok) {
          this.value = result;
          this.storedAt = this.now();
          return { ...result, source: "live" as const, last_error: null };
        }
        if (this.value) {
          return {
            ...this.value,
            source: "stale" as const,
            last_error: result.error,
          };
        }
        return { ...result, source: "live" as const, last_error: result.error };
      } finally {
        this.inFlight = null;
      }
    })();
    return this.inFlight;
  }
}
