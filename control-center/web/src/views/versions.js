import { h } from "../dom.js";
import { date, num, percent } from "../format.js";
import { href } from "../router.js";
import { CHANNEL_LABELS, usable, VERSION_STATUS } from "../model.js";
import { info, kpi, kv, panel, pill, table } from "../components/ui.js";
import { splitBar, stackedDaily } from "../components/charts.js";
import { versionCell } from "./common.js";

/// Status split in a fixed order, reserved status tones.
export function statusParts(summary) {
  return [
    { label: "Latest stable", value: summary.latest_stable, tone: "good" },
    { label: "Latest beta", value: summary.latest_prerelease, tone: "good-alt" },
    { label: "Older beta", value: summary.behind_prerelease, tone: "warning" },
    { label: "Behind stable", value: summary.behind_stable, tone: "serious" },
    { label: "Newer than public releases", value: summary.ahead, tone: "neutral" },
    { label: "Unknown", value: summary.unknown, tone: "muted" },
  ];
}

function channelCell(r) {
  const label = CHANNEL_LABELS[r.channel] ?? r.channel;
  return h("span", { title: r.channel_source === "version_string" ? "Inferred from the version string; GitHub release data is unavailable" : null },
    label, r.channel_source === "version_string" ? "*" : null);
}

function statusCell(r) {
  const s = VERSION_STATUS[r.status] ?? VERSION_STATUS.unknown;
  return pill(s.label, s.tone);
}

export const versions = {
  id: "versions",
  title: "Versions",
  request: () => ({ action: "versions", params: {} }),
  render({ sections: s }) {
    const section = s.adoption;
    const d = usable(section) ? section.data : {};
    return [
      h("div", { class: "kpis" },
        kpi({ label: "Active installations, 30 d", value: d.installations, section }),
        kpi({ label: "On latest stable", value: d.summary?.latest_stable ?? null, section, hint: d.latest?.stable?.version }),
        kpi({ label: "On latest beta", value: d.summary?.latest_prerelease ?? null, section, hint: d.latest?.prerelease?.version }),
        kpi({ label: "Behind", value: d.summary ? d.summary.behind_stable + d.summary.behind_prerelease : null, section, help: "On a version older than the latest release of its kind." }),
        kpi({ label: "Unknown version", value: d.summary?.unknown ?? null, section }),
      ),
      h("div", { class: "grid g-2-1" },
        panel({
          title: "Status",
          section,
          help: "Each installation active in the last 30 days, by the version it reported most recently, compared with the latest public GitHub releases.",
          body: (data) => [
            data.summary ? splitBar(statusParts(data.summary), { total: data.installations }) : h("p", { class: "empty" }, "Unavailable without population data"),
            data.by_channel ? kv(Object.entries(data.by_channel).map(([k, v]) => [CHANNEL_LABELS[k] ?? k, num(v)])) : null,
          ],
        }),
        panel({
          title: "Latest releases",
          section,
          body: (data) => kv([
            ["Stable", data.latest.stable ? `${data.latest.stable.version} · ${date(data.latest.stable.published_at)}` : "Unknown"],
            ["Beta", data.latest.prerelease ? `${data.latest.prerelease.version} · ${date(data.latest.prerelease.published_at)}` : "Unknown"],
          ]),
        }),
      ),
      panel({
        title: "Daily installations by version",
        wide: true,
        section,
        help: "Distinct installations with a session on each version per UTC day. An installation that updated during a day counts under both versions, so a day can exceed its active installations.",
        body: (data) => data.daily
          ? stackedDaily(data.daily.days, data.daily.series.map((x) => ({ name: x.version, points: x.points })), { label: "Installations by version", otherName: "Other versions", width: 1200 })
          : h("p", { class: "empty" }, "Unavailable"),
      }),
      panel({
        title: "Versions in use now",
        wide: true,
        section,
        help: "Installations active in the last 30 days, by current version.",
        body: (data) => data.current
          ? table({
            caption: "Current versions",
            rows: data.current,
            columns: [
              { label: "Version", cell: (r) => h("a", { href: href("installations", { version: r.version ?? "unknown", active_days: 30 }) }, versionCell(r.version)) },
              { label: "Channel", cell: channelCell },
              { label: "Status", cell: statusCell },
              { label: "Installations", num: true, cell: (r) => num(r.installations) },
              { label: "Share", num: true, cell: (r) => percent(r.share) },
              { label: "Platforms", cell: (r) => Object.entries(r.by_platform).map(([p, n]) => `${p} ${n}`).join(", ") },
              { label: "Released", cell: (r) => (r.published_at ? `${date(r.published_at)} (${r.release_age_days}d)` : "—") },
              { label: "Newer releases", num: true, cell: (r) => num(r.releases_behind) },
            ],
          })
          : h("p", { class: "empty" }, "Unavailable"),
      }),
      panel({
        title: "Reach of every version",
        wide: true,
        section,
        help: "Distinct installations that opened at least one session on each version, all time and in the last 30 days.",
        body: (data) => data.reach
          ? table({
            caption: "Version reach",
            rows: data.reach,
            columns: [
              { label: "Version", cell: (r) => versionCell(r.version) },
              { label: "Channel", cell: channelCell },
              { label: "Status", cell: statusCell },
              { label: "Installations ever", num: true, cell: (r) => num(r.installations_ever) },
              { label: "Installations 30 d", num: true, cell: (r) => num(r.installations_30d) },
              { label: "Sessions", num: true, cell: (r) => num(r.sessions_total) },
              { label: "First seen", cell: (r) => date(r.first_seen_at) },
              { label: "Last seen", cell: (r) => (r.last_seen_days === null ? "—" : r.last_seen_days === 0 ? "Today" : `${r.last_seen_days}d ago`) },
              { label: "Platforms (ever)", cell: (r) => r.by_platform.map((p) => `${p.platform} ${p.installations_ever}`).join(", ") },
            ],
          })
          : h("p", { class: "empty" }, "Unavailable"),
      }),
      d.reach?.some((r) => r.channel_source === "version_string") ? h("p", { class: "foot" }, "* Channel inferred from the version string. ", info("GitHub release data is unavailable, so draft, private and unpublished builds cannot be told apart.")) : null,
    ];
  },
};
