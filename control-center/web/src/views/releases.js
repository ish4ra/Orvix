import { h } from "../dom.js";
import { date, dateTime, num } from "../format.js";
import { usable } from "../model.js";
import { bars, callout, kpi, panel, pill, table } from "../components/ui.js";

const PLATFORM_ORDER = ["Android Mobile", "Android TV", "Windows", "macOS", "iOS", "Other"];

function size(bytes) {
  if (typeof bytes !== "number") return "—";
  if (bytes >= 1e9) return (bytes / 1e9).toFixed(1) + " GB";
  return Math.round(bytes / 1e6) + " MB";
}

function releaseCard(r) {
  const channel = r.draft ? pill("Draft / Private", "warning") : r.prerelease ? pill("Beta", "neutral") : pill("Stable", "good");
  return h("details", { class: "release" },
    h("summary", null,
      h("strong", { class: "mono" }, r.tag), " ", channel,
      r.release_kind !== "app" ? [" ", pill("Component", "neutral", "Not an app release; not counted as app downloads")] : null,
      h("span", { class: "muted" }, ` ${r.draft ? "created " + date(r.created_at) : date(r.published_at)}`),
      h("span", { class: "release-total" }, `${num(r.total_downloads)} downloads`),
    ),
    table({
      caption: `Assets of ${r.tag}`,
      rows: r.assets,
      dense: true,
      empty: "No assets",
      columns: [
        { label: "File", cls: "clip", cell: (a) => h("span", { class: "mono", title: a.name }, a.name) },
        { label: "Platform", cell: (a) => a.asset_platform },
        { label: "Variant", cell: (a) => a.variant },
        { label: "Size", num: true, cell: (a) => size(a.size) },
        { label: "Downloads", num: true, cell: (a) => num(a.downloads) },
      ],
    }),
  );
}

export const releases = {
  id: "releases",
  title: "Releases",
  request: () => ({ action: "releases", params: {} }),
  render({ sections: s }) {
    const section = s.downloads;
    const d = usable(section) ? section.data : null;
    const t = d?.totals;
    const pub = d ? d.releases.filter((r) => !r.draft) : [];
    const drafts = d ? d.releases.filter((r) => r.draft) : [];
    return [
      callout("info", h("strong", null, "GitHub download counts are file downloads, not users, installs or devices. "),
        "One person can download several files or the same file twice; updates installed in the app and sideloaded copies are not counted. Checksums and the stream-server component are excluded from app totals."),
      h("div", { class: "kpis" },
        kpi({ label: "App downloads, public releases", value: t?.public_app_downloads, section, emphasis: true }),
        kpi({ label: "Stable releases", value: t?.by_channel.stable, section, hint: t ? `${num(t.stable_releases)} releases` : null }),
        kpi({ label: "Beta releases", value: t?.by_channel.prerelease, section, hint: t ? `${num(t.prerelease_releases)} releases` : null }),
        kpi({ label: "Draft / Private", value: t?.draft.downloads, section, hint: t ? `${num(t.draft.releases)} releases, not in totals` : null }),
        kpi({ label: "Component downloads", value: t?.component_downloads, section, help: "Stream-server component releases. Not app downloads." }),
      ),
      d ? h("p", { class: "foot" }, `GitHub data fetched ${dateTime(d.fetched_at)}${d.source === "cache" ? " (cached for up to 10 minutes)" : ""}.`) : null,
      h("div", { class: "grid g-2" },
        panel({
          title: "Downloads by platform",
          section,
          help: "Public app releases, by the platform each file is built for.",
          body: (data) => bars(PLATFORM_ORDER.filter((p) => data.totals.by_platform[p] !== undefined).map((p) => ({ label: p, value: data.totals.by_platform[p] })), { unit: "downloads" }),
        }),
        panel({
          title: "Latest releases",
          section,
          body: (data) => table({
            caption: "Latest releases",
            rows: [data.latest_stable && { ...data.latest_stable, kind: "Stable" }, data.latest_prerelease && { ...data.latest_prerelease, kind: "Beta" }].filter(Boolean),
            empty: "No public release",
            columns: [
              { label: "", cell: (r) => r.kind },
              { label: "Version", cell: (r) => h("span", { class: "mono" }, r.version) },
              { label: "Published", cell: (r) => date(r.published_at) },
              { label: "Downloads", num: true, cell: (r) => num(r.total_downloads) },
              ...PLATFORM_ORDER.slice(0, 5).map((p) => ({ label: p, num: true, cell: (r) => num(r.downloads_by_platform[p] ?? 0) })),
            ],
          }),
        }),
      ),
      panel({
        title: "Downloads by file variant",
        wide: true,
        section,
        help: "Every public app release combined, per platform and package type.",
        body: (data) => table({
          caption: "Downloads by variant",
          rows: data.totals.by_variant,
          dense: true,
          columns: [
            { label: "Platform", cell: (r) => r.platform },
            { label: "Variant", cell: (r) => r.variant },
            { label: "Downloads", num: true, cell: (r) => num(r.downloads) },
          ],
        }),
      }),
      panel({
        title: "Public releases",
        wide: true,
        section,
        subtitle: d ? `${num(pub.length)} releases, newest first. Open one for its files.` : null,
        body: () => h("div", { class: "releases" }, pub.map(releaseCard)),
      }),
      panel({
        title: "Draft / Private",
        wide: true,
        section,
        subtitle: "Unpublished releases. Their downloads are not part of any total above.",
        body: () => (drafts.length ? h("div", { class: "releases" }, drafts.map(releaseCard)) : h("p", { class: "empty" }, "No draft or private releases")),
      }),
    ];
  },
};
