import { h } from "../dom.js";
import { dateTime, num } from "../format.js";
import { href } from "../router.js";
import { errorFilter, pick, PLATFORMS, usable } from "../model.js";
import { callout, kpi, kv, panel, pill, segmented, select, table } from "../components/ui.js";
import { dailyBars } from "../components/charts.js";
import { installationLink, versionCell } from "./common.js";

const DAYS = [1, 7, 30, 90];

export const reliability = {
  id: "reliability",
  title: "Reliability",
  request(route) {
    if (route.segments[0]) {
      const id = Number.parseInt(route.segments[0], 10);
      return { action: "error", params: { id: Number.isInteger(id) && id > 0 ? id : 0 } };
    }
    return { action: "reliability", params: { days: pick(route.query.days, DAYS, 30), filter: errorFilter(route.query) } };
  },
  render(ctx) {
    return ctx.route.segments[0] ? detail(ctx) : list(ctx);
  },
};

function list({ sections: s, query, go, navigate }) {
  const days = pick(query.days, DAYS, 30);
  const section = s.reliability;
  const d = usable(section) ? section.data : {};
  return [
    h("div", { class: "toolbar" },
      segmented({ label: "Window", value: days, options: DAYS.map((v) => ({ value: v, label: v === 1 ? "24 h" : `${v} days` })), onChange: (v) => go({ days: v === 30 ? undefined : v }) }),
      select({ label: "Platform", value: query.platform ?? "", options: [{ value: "", label: "All" }, ...PLATFORMS.map((p) => ({ value: p, label: p }))], onChange: (v) => go({ platform: v || undefined }) }),
      select({ label: "Severity", value: query.fatal ?? "", options: [{ value: "", label: "All errors" }, { value: "true", label: "Fatal only" }], onChange: (v) => go({ fatal: v || undefined }) }),
      query.version ? h("button", { type: "button", class: "chip", onClick: () => go({ version: undefined }) }, `Version: ${query.version} ×`) : null,
      query.issue ? h("button", { type: "button", class: "chip", onClick: () => go({ issue: undefined }) }, `Issue ${query.issue} ×`) : null,
    ),
    h("div", { class: "kpis" },
      kpi({ label: "Errors", value: d.totals?.errors, section }),
      kpi({ label: "Fatal", value: d.totals?.fatal, section }),
      kpi({ label: "Installations affected", value: d.totals?.installations, section }),
      kpi({ label: "Distinct issues", value: d.totals?.groups, section, help: "Errors grouped by type and message with IDs and numbers removed." }),
    ),
    panel({
      title: "Errors per day",
      section,
      help: "Errors reported on each UTC day, for the filters above.",
      body: (data) => dailyBars(data.daily.map((p) => ({ ...p, value: p.errors })), {
        label: "errors",
        width: 1200,
        describe: (p) => [`${num(p.errors)} errors`, `${num(p.fatal)} fatal`],
      }),
    }),
    panel({
      title: "Issues",
      wide: true,
      section,
      body: (data) => [
        data.groups_truncated ? h("p", { class: "foot warn" }, "Only the 100 largest issues are listed; totals include all.") : null,
        table({
          caption: "Issues",
          rows: data.groups,
          empty: "0 errors observed",
          onRow: (g) => go({ issue: g.fingerprint }),
          columns: [
            { label: "Type", cell: (g) => [h("strong", null, g.error_type), g.is_new ? [" ", pill("New", "warning", `First seen in the last ${data.new_issue_days} days`)] : null] },
            { label: "Message", cls: "clip", cell: (g) => h("span", { title: g.sample_message }, g.sample_message) },
            { label: "Errors", num: true, cell: (g) => num(g.errors) },
            { label: "Fatal", num: true, cell: (g) => num(g.fatal) },
            { label: "Installations", num: true, cell: (g) => num(g.installations) },
            { label: "Platforms", cell: (g) => g.platforms.join(", ") },
            { label: "Versions", cell: (g) => g.versions.map((v) => h("button", { type: "button", class: "chip small", onClick: () => go({ version: v }) }, v)) },
            { label: "Last seen", cell: (g) => dateTime(g.last_seen_at) },
            { label: "All time", num: true, cell: (g) => num(g.errors_all_time) },
          ],
        }),
      ],
    }),
    panel({
      title: "Recent errors",
      wide: true,
      section,
      body: (data) => table({
        caption: "Recent errors",
        rows: data.recent,
        empty: "0 errors observed",
        onRow: (r) => navigate(href("reliability", {}, [String(r.id)])),
        columns: [
          { label: "When", cell: (r) => h("a", { href: href("reliability", {}, [String(r.id)]) }, dateTime(r.occurred_at)) },
          { label: "Type", cell: (r) => [r.error_type, r.fatal ? [" ", pill("Fatal", "critical")] : null] },
          { label: "Message", cls: "clip", cell: (r) => h("span", { title: r.message }, r.message) },
          { label: "Platform", cell: (r) => r.platform },
          { label: "Version", cell: (r) => versionCell(r.app_version) },
          { label: "Installation", cell: (r) => installationLink(r.installation_id) },
          { label: "Stack", cell: (r) => (r.has_stack ? "Yes" : "—") },
        ],
      }),
    }),
  ];
}

function detail({ sections: s }) {
  const section = s.error;
  const back = h("p", null, h("a", { href: href("reliability"), class: "link" }, "← Reliability"));
  if (usable(section) && section.data.found === false) return [back, callout("neutral", "No error with this ID exists.")];
  return [
    back,
    panel({
      title: "Error",
      wide: true,
      section,
      body: (e) => [
        kv([
          ["Type", [e.error_type, e.fatal ? [" ", pill("Fatal", "critical")] : null]],
          ["Message", h("span", { class: "pre-line" }, e.message)],
          ["When", dateTime(e.occurred_at)],
          ["Platform", e.platform],
          ["Version", versionCell(e.app_version)],
          ["Installation", installationLink(e.installation_id)],
          ["Session", e.session_id ? h("span", { class: "mono" }, e.session_id) : "—"],
          ["Issue", h("a", { href: href("reliability", { issue: e.fingerprint }) }, e.fingerprint)],
        ]),
        h("h3", null, "Stack trace"),
        e.stack ? h("pre", { class: "stack" }, e.stack) : h("p", { class: "empty" }, "No stack trace was reported."),
      ],
    }),
  ];
}
