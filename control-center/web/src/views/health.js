import { h } from "../dom.js";
import { ago, dateTime, num } from "../format.js";
import { FRESHNESS, usable } from "../model.js";
import { kpi, kv, panel, pill, statusPill, table } from "../components/ui.js";

export const health = {
  id: "health",
  title: "Health",
  request: () => ({ action: "health", params: {} }),
  render({ sections: s, now }) {
    const section = s.health;
    const d = usable(section) ? section.data : null;
    const fresh = d ? FRESHNESS[d.telemetry.state] ?? FRESHNESS.unknown : null;
    return [
      h("div", { class: "kpis" },
        h("div", { class: "kpi" }, h("div", { class: "kpi-label" }, "Telemetry"), h("div", { class: "kpi-value small" }, fresh ? pill(fresh.label, fresh.tone) : "—"),
          h("div", { class: "kpi-note" }, d?.telemetry.latest_telemetry_at ? `newest ${ago(d.telemetry.latest_telemetry_at, now)}` : "nothing received")),
        h("div", { class: "kpi" }, h("div", { class: "kpi-label" }, "Overall"), h("div", { class: "kpi-value small" }, section ? statusPill(section.status) : "—")),
        kpi({ label: "Failing sources", value: d ? d.checks.filter((c) => c.status === "unavailable").length : null, section, counts: false }),
        kpi({ label: "Clock difference", value: d?.clock.skew_seconds ?? null, section, counts: false, format: (v) => `${num(v)} s`, help: "Database clock minus Edge Function clock." }),
      ),
      panel({
        title: "Data sources",
        wide: true,
        section,
        help: "Every source the Control Center reads, queried now. A failing source shows as unavailable in its views; it never turns into zeros.",
        body: (data) => table({
          caption: "Data sources",
          rows: data.checks,
          columns: [
            { label: "Source", cell: (c) => c.label },
            { label: "Status", cell: (c) => statusPill(c.status) },
            { label: "Time", num: true, cell: (c) => (c.ms === null || c.ms === undefined ? "—" : `${num(c.ms)} ms`) },
            { label: "Details", cls: "wrap", cell: (c) => (c.issues.length ? c.issues.map((i) => h("div", null, i.message)) : h("span", { class: "muted" }, "OK")) },
          ],
        }),
      }),
      h("div", { class: "grid g-2" },
        panel({
          title: "Newest telemetry",
          section,
          help: "Newest row in each table, ignoring future-dated rows.",
          body: (data) => kv([
            ["Installation seen", `${dateTime(data.latest.installation_seen_at)} (${ago(data.latest.installation_seen_at, now)})`],
            ["Session heartbeat", `${dateTime(data.latest.session_heartbeat_at)} (${ago(data.latest.session_heartbeat_at, now)})`],
            ["Event", `${dateTime(data.latest.event_at)} (${ago(data.latest.event_at, now)})`],
            ["Error", `${dateTime(data.latest.error_at)} (${ago(data.latest.error_at, now)})`],
            ["Future-dated installations", num(data.future_rows.installations)],
            ["Future-dated sessions", num(data.future_rows.sessions)],
          ]),
        }),
        panel({
          title: "Backend",
          section,
          body: (data) => kv([
            ["Database functions", data.contract.ok ? pill(`Contract ${data.contract.actual}`, "good") : pill(`Contract ${data.contract.actual ?? "missing"}, expected ${data.contract.expected}`, "critical")],
            ["Database clock", dateTime(data.clock.db_now)],
            ["Edge Function clock", dateTime(data.clock.edge_now)],
            ["GitHub releases", [statusPill(data.github.status), " ", data.github.fetched_at ? `fetched ${ago(data.github.fetched_at, now)} (${data.github.source})` : ""]],
            data.github.error ? ["GitHub error", data.github.error.message] : null,
            data.github.rate_limit_reset_at ? ["GitHub rate limit resets", dateTime(data.github.rate_limit_reset_at)] : null,
            ...(data.approx_rows ? Object.entries(data.approx_rows).map(([k, v]) => [`≈ rows in ${k.replace("orvix_analytics_", "")}`, num(v), "Planner estimate, not an exact count."]) : []),
          ]),
        }),
      ),
      panel({
        title: "Data quality, 30 days",
        section,
        help: "Records with missing or inconsistent fields. They stay in every total.",
        body: (data) => {
          const p = data.data_quality.population;
          const q = data.data_quality.sessions;
          return p || q ? kv([
            p && ["Installations considered", num(data.data_quality.installations_considered)],
            p && ["Unrecognised platform", `${num(p.unknown_platform)}${p.unknown_platform_labels?.length ? ` (${p.unknown_platform_labels.join(", ")})` : ""}`],
            p && ["No country", num(p.unknown_country)],
            p && ["No version", num(p.missing_version)],
            p && ["Android without model", num(p.android_without_model)],
            p && ["Form factor disagrees with platform", num(p.form_factor_mismatch)],
            p && ["TV flag disagrees with platform", num(p.tv_flag_inconsistent)],
            q && ["Sessions considered", num(q.sessions_30d)],
            q && ["Start message only", num(q.single_message)],
            q && ["Capped at 24 hours", num(q.capped)],
            q && ["Future timestamps", num(q.future_timestamps)],
          ]) : h("p", { class: "empty" }, "Unavailable");
        },
      }),
    ];
  },
};
