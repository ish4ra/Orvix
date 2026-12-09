// Version adoption: what installations actually run, how far behind they
// are, and how that changes day by day.
//
// Sources:
// * current   orvix_cc_population(30): the latest version each installation
//             active in the last 30 days reported (one version per installation).
// * reach     orvix_cc_versions: distinct installations that opened at least
//             one session on each version, all time and in the last 30 days.
// * daily     orvix_cc_versions: distinct installations with a session on each
//             version per UTC day. An installation that updated during a day
//             counts under both versions that day, so a day's stack can exceed
//             that day's active installations.
// * channel and release dates come from GitHub releases. When GitHub is
//   unavailable the channel is inferred from the version string and marked
//   so (`channel_source: "version_string"`).

import { combine, type Issue, isUsable, type Section } from "../core/section.ts";
import { daysBetween } from "../core/time.ts";
import { compareVersions, isPrereleaseVersion } from "../core/versions.ts";
import type { DbPopulation, DbVersions } from "../data/rpc_types.ts";
import { type Downloads, releaseChannelIndex, type ReleaseSummary } from "./releases.ts";

export type Channel = "stable" | "prerelease" | "draft" | "not_published" | "unknown";
export type VersionStatus =
  | "latest_stable"
  | "latest_prerelease"
  | "behind_stable" //     older than the latest stable release
  | "behind_prerelease" // newer than latest stable, older than latest beta
  | "ahead" //             newer than every public release (draft or local build)
  | "unknown"; //          no version reported, or no release data

export type VersionInfo = {
  channel: Channel;
  channel_source: "github" | "version_string" | "none";
  published_at: string | null;
  release_age_days: number | null;
  status: VersionStatus;
  /// Public app releases newer than this version, or null without GitHub data.
  releases_behind: number | null;
};

export type CurrentVersion = VersionInfo & {
  version: string | null;
  installations: number;
  share: number;
  by_platform: Record<string, number>;
};

export type ReachVersion = VersionInfo & DbVersions["reach"][number] & { last_seen_days: number | null };

export type Adoption = {
  window_days: 30;
  installations: number | null;
  latest: { stable: ReleaseRef | null; prerelease: ReleaseRef | null };
  summary: Record<VersionStatus, number> | null;
  by_channel: Record<Channel, number> | null;
  platforms: string[];
  current: CurrentVersion[] | null;
  reach: ReachVersion[] | null;
  daily: { days: string[]; series: { version: string; points: number[] }[] } | null;
};

type ReleaseRef = { version: string; tag: string; published_at: string | null };

const DAILY_SERIES_LIMIT = 6;
export const OTHER_VERSIONS = "Other versions";

function publicAppReleases(releases: ReleaseSummary[]) {
  return releases.filter((r) => r.release_kind === "app" && !r.draft && r.version);
}

export function versionInfo(
  version: string | null,
  releases: ReleaseSummary[] | null,
  now: number,
): VersionInfo {
  if (!version) {
    return { channel: "unknown", channel_source: "none", published_at: null, release_age_days: null, status: "unknown", releases_behind: null };
  }
  if (!releases) {
    return {
      channel: isPrereleaseVersion(version) ? "prerelease" : "stable",
      channel_source: "version_string",
      published_at: null,
      release_age_days: null,
      status: "unknown",
      releases_behind: null,
    };
  }
  const index = releaseChannelIndex(releases);
  const release = releases.find((r) => r.release_kind === "app" && r.version === version && !r.draft) ??
    releases.find((r) => r.release_kind === "app" && r.version === version);
  const publicReleases = publicAppReleases(releases);
  const latestStable = publicReleases.find((r) => !r.prerelease)?.version ?? null;
  const latestPre = publicReleases.find((r) => r.prerelease)?.version ?? null;

  let status: VersionStatus;
  if (version === latestStable) status = "latest_stable";
  else if (version === latestPre) status = "latest_prerelease";
  else if (latestStable && compareVersions(version, latestStable) < 0) status = "behind_stable";
  else if (latestPre && compareVersions(version, latestPre) < 0) status = "behind_prerelease";
  else if (latestStable || latestPre) status = "ahead";
  else status = "unknown";

  return {
    channel: index.get(version) ?? "not_published",
    channel_source: "github",
    published_at: release?.published_at ?? null,
    release_age_days: daysBetween(release?.published_at ?? null, now),
    status,
    releases_behind: publicReleases.filter((r) => compareVersions(r.version, version) > 0).length,
  };
}

function dailySeries(rows: DbVersions["daily"], firstDay: string) {
  const start = Date.parse(`${firstDay}T00:00:00Z`);
  const days = Array.from({ length: 30 }, (_, i) => new Date(start + i * 86400000).toISOString().slice(0, 10));
  const dayIndex = new Map(days.map((d, i) => [d, i]));
  const totals = new Map<string, number>();
  for (const row of rows) {
    const key = row.version ?? "Unknown";
    totals.set(key, (totals.get(key) ?? 0) + row.installations);
  }
  const top = [...totals.entries()]
    .sort((a, b) => b[1] - a[1] || compareVersions(b[0], a[0]))
    .slice(0, DAILY_SERIES_LIMIT)
    .map(([v]) => v);
  const series = new Map<string, number[]>(top.map((v) => [v, days.map(() => 0)]));
  let other: number[] | null = null;
  for (const row of rows) {
    const i = dayIndex.get(row.day);
    if (i === undefined) continue;
    const key = row.version ?? "Unknown";
    let points = series.get(key);
    if (!points) {
      other ??= days.map(() => 0);
      points = other;
    }
    points[i] += row.installations;
  }
  const ordered = [...series.entries()]
    .sort((a, b) => compareVersions(b[0], a[0]))
    .map(([version, points]) => ({ version, points }));
  if (other) ordered.push({ version: OTHER_VERSIONS, points: other });
  return { days, series: ordered };
}

export function buildAdoption(
  population: Section<DbPopulation>,
  versions: Section<DbVersions>,
  downloads: Section<Downloads>,
  now: number,
): Section<Adoption> {
  const releases = isUsable(downloads) ? downloads.data.releases : null;
  const extra: Issue[] = [];
  if (!releases) {
    extra.push({
      code: "channels_inferred",
      severity: "warning",
      message: "GitHub release data is unavailable: channels are inferred from version strings and release status is unknown.",
    });
  }
  const latestOf = (prerelease: boolean): ReleaseRef | null => {
    const r = releases && publicAppReleases(releases).find((x) => x.prerelease === prerelease);
    return r ? { version: r.version!, tag: r.tag, published_at: r.published_at } : null;
  };

  let current: CurrentVersion[] | null = null;
  let summary: Adoption["summary"] = null;
  let byChannel: Adoption["by_channel"] = null;
  const platforms = new Set<string>();
  let installations: number | null = null;
  if (isUsable(population)) {
    installations = population.data.installations;
    const byVersion = new Map<string | null, CurrentVersion>();
    for (const row of population.data.by_version_platform) {
      platforms.add(row.platform);
      let entry = byVersion.get(row.version);
      if (!entry) {
        entry = { version: row.version, installations: 0, share: 0, by_platform: {}, ...versionInfo(row.version, releases, now) };
        byVersion.set(row.version, entry);
      }
      entry.installations += row.installations;
      entry.by_platform[row.platform] = (entry.by_platform[row.platform] ?? 0) + row.installations;
    }
    current = [...byVersion.values()].sort((a, b) => compareVersions(b.version, a.version));
    summary = { latest_stable: 0, latest_prerelease: 0, behind_stable: 0, behind_prerelease: 0, ahead: 0, unknown: 0 };
    byChannel = { stable: 0, prerelease: 0, draft: 0, not_published: 0, unknown: 0 };
    for (const row of current) {
      row.share = installations > 0 ? row.installations / installations : 0;
      summary[row.status] += row.installations;
      byChannel[row.channel] += row.installations;
    }
  }

  let reach: ReachVersion[] | null = null;
  let daily: Adoption["daily"] = null;
  if (isUsable(versions)) {
    reach = versions.data.reach
      .map((row) => ({
        ...row,
        ...versionInfo(row.version, releases, now),
        last_seen_days: daysBetween(row.last_seen_at, now),
      }))
      .sort((a, b) => compareVersions(b.version, a.version));
    daily = dailySeries(versions.data.daily, versions.data.daily_first_day);
  }

  return combine<Adoption>({
    window_days: 30,
    installations,
    latest: { stable: latestOf(false), prerelease: latestOf(true) },
    summary,
    by_channel: byChannel,
    platforms: [...platforms].sort(),
    current,
    reach,
    daily,
  }, [population, versions], extra);
}
