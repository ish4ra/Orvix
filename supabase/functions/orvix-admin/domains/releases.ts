// GitHub release download statistics.
//
// What these numbers are: GitHub's per-asset `download_count`. Every manual
// download, re-download, in-app update download, CI/test download and
// browser retry counts. They are not installations, devices or people, and
// they cannot be turned into any of those after the fact.

import {
  type AssetKind,
  type AssetPlatform,
  classifyReleaseAsset,
  emptyPlatformCounts,
} from "../core/assets.ts";
import { compareVersions, versionKey } from "../core/versions.ts";
import { type Issue, ok, type Section, unavailable } from "../core/section.ts";
import type { CachedGithubResult } from "../data/github.ts";

// deno-lint-ignore no-explicit-any
type AnyRow = Record<string, any>;

export type ReleaseChannel = "stable" | "prerelease" | "draft";

export type AssetSummary = {
  name: string;
  downloads: number;
  size: number;
  asset_platform: AssetPlatform;
  variant: string;
  kind: AssetKind;
};

export type ReleaseSummary = {
  tag: string;
  name: string | null;
  version: string | null;
  published_at: string | null;
  created_at: string | null;
  prerelease: boolean;
  draft: boolean;
  channel: ReleaseChannel;
  /// "component" releases ship build helpers (the Windows stream server),
  /// not the app.
  release_kind: "app" | "component";
  /// App-asset downloads only; checksums and helper binaries are excluded.
  total_downloads: number;
  downloads_by_platform: Record<AssetPlatform, number>;
  assets: AssetSummary[];
};

export type VariantTotal = {
  platform: AssetPlatform;
  variant: string;
  downloads: number;
};

export type DownloadTotals = {
  /// Public (non-draft) app releases only.
  public_app_downloads: number;
  by_platform: Record<AssetPlatform, number>;
  by_variant: VariantTotal[];
  by_channel: { stable: number; prerelease: number };
  public_app_releases: number;
  stable_releases: number;
  prerelease_releases: number;
  draft: { releases: number; downloads: number };
  component_downloads: number;
  metadata_downloads: number;
};

function count(value: unknown): number {
  const n = Number(value ?? 0);
  return Number.isFinite(n) && n > 0 ? Math.floor(n) : 0;
}

export function summarizeRelease(release: AnyRow): ReleaseSummary {
  const tag = String(release.tag_name ?? "");
  const seenAssets = new Set<string>();
  const assets: AssetSummary[] = [];
  for (const asset of Array.isArray(release.assets) ? release.assets : []) {
    const key = String(asset?.id ?? asset?.name ?? "");
    if (!key || seenAssets.has(key)) continue;
    seenAssets.add(key);
    const classification = classifyReleaseAsset(asset.name);
    assets.push({
      name: String(asset.name ?? ""),
      downloads: count(asset.download_count),
      size: count(asset.size),
      asset_platform: classification.platform,
      variant: classification.variant,
      kind: classification.kind,
    });
  }

  const appAssets = assets.filter((asset) => asset.kind === "app");
  const releaseKind =
    tag.toLowerCase().startsWith("stream-server") || (assets.length > 0 && appAssets.length === 0)
      ? "component"
      : "app";

  const downloadsByPlatform = emptyPlatformCounts();
  if (releaseKind === "app") {
    for (const asset of appAssets) {
      downloadsByPlatform[asset.asset_platform] += asset.downloads;
    }
  }

  const draft = release.draft === true;
  const prerelease = release.prerelease === true;
  return {
    tag,
    name: typeof release.name === "string" ? release.name : null,
    version: releaseKind === "app" ? versionKey(tag) : null,
    published_at: typeof release.published_at === "string" ? release.published_at : null,
    created_at: typeof release.created_at === "string" ? release.created_at : null,
    prerelease,
    draft,
    channel: draft ? "draft" : prerelease ? "prerelease" : "stable",
    release_kind: releaseKind,
    total_downloads: releaseKind === "app"
      ? appAssets.reduce((sum, asset) => sum + asset.downloads, 0)
      : 0,
    downloads_by_platform: downloadsByPlatform,
    assets,
  };
}

/// Newest version first; component releases after app releases.
export function compareReleasesDescending(a: ReleaseSummary, b: ReleaseSummary): number {
  if (a.release_kind !== b.release_kind) return a.release_kind === "app" ? -1 : 1;
  const byVersion = compareVersions(b.tag, a.tag);
  if (byVersion !== 0) return byVersion;
  return String(b.published_at ?? b.created_at ?? "").localeCompare(
    String(a.published_at ?? a.created_at ?? ""),
  );
}

export function summarizeReleases(raw: AnyRow[]): {
  releases: ReleaseSummary[];
  totals: DownloadTotals;
} {
  const releases = raw.map(summarizeRelease).sort(compareReleasesDescending);
  const totals: DownloadTotals = {
    public_app_downloads: 0,
    by_platform: emptyPlatformCounts(),
    by_variant: [],
    by_channel: { stable: 0, prerelease: 0 },
    public_app_releases: 0,
    stable_releases: 0,
    prerelease_releases: 0,
    draft: { releases: 0, downloads: 0 },
    component_downloads: 0,
    metadata_downloads: 0,
  };
  const variants = new Map<string, VariantTotal>();

  for (const release of releases) {
    if (release.draft) {
      // Drafts are private test builds: listed for the owner, never in totals.
      totals.draft.releases++;
      totals.draft.downloads += release.total_downloads;
      continue;
    }
    for (const asset of release.assets) {
      if (asset.kind === "metadata") totals.metadata_downloads += asset.downloads;
      if (asset.kind === "component" || release.release_kind === "component") {
        if (asset.kind !== "metadata") totals.component_downloads += asset.downloads;
      }
    }
    if (release.release_kind !== "app") continue;

    totals.public_app_releases++;
    if (release.prerelease) totals.prerelease_releases++;
    else totals.stable_releases++;
    totals.public_app_downloads += release.total_downloads;
    if (release.prerelease) totals.by_channel.prerelease += release.total_downloads;
    else totals.by_channel.stable += release.total_downloads;

    for (const asset of release.assets) {
      if (asset.kind !== "app") continue;
      totals.by_platform[asset.asset_platform] += asset.downloads;
      const key = `${asset.asset_platform}\u0000${asset.variant}`;
      const entry = variants.get(key) ??
        { platform: asset.asset_platform, variant: asset.variant, downloads: 0 };
      entry.downloads += asset.downloads;
      variants.set(key, entry);
    }
  }

  totals.by_variant = [...variants.values()].sort((a, b) =>
    a.platform === b.platform ? b.downloads - a.downloads : a.platform.localeCompare(b.platform)
  );
  return { releases, totals };
}

/// Maps a reported app version to the channel of its GitHub release, so the
/// dashboard can tell a public beta from a private draft or a local build.
export function releaseChannelIndex(
  releases: ReleaseSummary[],
): Map<string, ReleaseChannel> {
  const index = new Map<string, ReleaseChannel>();
  for (const release of releases) {
    if (release.release_kind !== "app" || !release.version) continue;
    const existing = index.get(release.version);
    // A public release wins over a draft that reuses the same tag.
    if (!existing || existing === "draft") index.set(release.version, release.channel);
  }
  return index;
}

// ---------------------------------------------------------------------------
// Downloads section
// ---------------------------------------------------------------------------


export type LatestRelease = {
  tag: string;
  version: string | null;
  published_at: string | null;
  total_downloads: number;
  downloads_by_platform: Record<AssetPlatform, number>;
};

export type Downloads = {
  fetched_at: string;
  /// "live" fetched for this request, "cache" a fresh cached copy (10 min),
  /// "stale" GitHub failed and the last good copy is shown.
  source: CachedGithubResult["source"];
  totals: DownloadTotals;
  latest_stable: LatestRelease | null;
  latest_prerelease: LatestRelease | null;
  releases: ReleaseSummary[];
};

export function latestRelease(releases: ReleaseSummary[], channel: "stable" | "prerelease"): LatestRelease | null {
  const release = releases.find((r) => r.release_kind === "app" && r.channel === channel);
  if (!release) return null;
  return {
    tag: release.tag,
    version: release.version,
    published_at: release.published_at,
    total_downloads: release.total_downloads,
    downloads_by_platform: release.downloads_by_platform,
  };
}

function githubIssue(github: CachedGithubResult): Issue | null {
  const error = github.last_error ?? github.error;
  if (!error) return null;
  const reset = error.rate_limit_reset_at ? ` Resets at ${error.rate_limit_reset_at}.` : "";
  return { code: `github_${error.code}`, severity: "error", message: `${error.message}.${reset}` };
}

/// GitHub release download counts. Never presented as users or installs.
export function buildDownloads(github: CachedGithubResult): Section<Downloads> {
  const sources = ["github:releases"];
  const issue = githubIssue(github);
  const usable = github.ok || github.source === "stale";
  if (!usable) return unavailable(sources, issue ? [issue] : []);
  const summary = summarizeReleases(github.releases);
  const data: Downloads = {
    fetched_at: github.fetched_at,
    source: github.source,
    totals: summary.totals,
    latest_stable: latestRelease(summary.releases, "stable"),
    latest_prerelease: latestRelease(summary.releases, "prerelease"),
    releases: summary.releases,
  };
  const issues: Issue[] = [];
  if (github.truncated) {
    issues.push({ code: "truncated", severity: "warning", message: `Only the newest ${github.pages} pages of releases were read; older releases are missing from totals.` });
  }
  let section = ok(data, sources, github.fetched_at, issues);
  if (github.source === "stale") {
    section = {
      ...section,
      status: "stale",
      issues: [...section.issues, {
        code: "github_stale",
        severity: "warning",
        message: `The latest GitHub refresh failed${issue ? ` (${issue.message.replace(/\.$/, "")})` : ""}; showing data fetched at ${github.fetched_at}.`,
      }],
    };
  }
  return section;
}
