import { h } from "../dom.js";
import { duration, num } from "../format.js";
import { pick, usable } from "../model.js";
import { kpi, kv, panel, segmented, table } from "../components/ui.js";
import { dailyBars } from "../components/charts.js";

const DAYS = [7, 30, 90];

export const usage = {
  id: "usage",
  title: "Usage",
  request: (route) => ({ action: "usage", params: { days: pick(route.query.days, DAYS, 30) } }),
  render({ sections: s, query, go }) {
    const days = pick(query.days, DAYS, 30);
    const a = s.activity;
    const d = usable(a) ? a.data : {};
    return [
      h("div", { class: "kpis" },
        kpi({ label: "Sessions, 30 days", value: d.sessions?.d30, section: a }),
        kpi({ label: "Sessions, all time", value: d.sessions?.total, section: a }),
        kpi({ label: "Average session", value: d.sessions?.avg_seconds, section: a, format: duration, help: "Sessions started in the last 30 days, start to last heartbeat, each capped at 24 hours." }),
        kpi({ label: "Median session", value: d.sessions?.median_seconds, section: a, format: duration }),
        kpi({ label: "90th percentile", value: d.sessions?.p90_seconds, section: a, format: duration }),
        kpi({ label: "New installations, 30 d", value: d.new_installations?.d30, section: a }),
      ),
      h("div", { class: "grid g-2" },
        panel({
          title: "Sessions started per day",
          section: a,
          help: "Sessions started on each UTC day.",
          body: (data) => dailyBars(data.daily.map((p) => ({ ...p, value: p.sessions_started })), {
            label: "sessions started",
            describe: (p) => [`${num(p.sessions_started)} sessions started`, `${num(p.active_installations)} active installations`],
          }),
        }),
        panel({
          title: "New installations per day",
          section: a,
          help: "Installations first seen on each UTC day. Reinstalling or clearing app data creates a new installation.",
          body: (data) => dailyBars(data.daily.map((p) => ({ ...p, value: p.new_installations })), {
            label: "new installations",
            describe: (p) => [`${num(p.new_installations)} new installations`],
          }),
        }),
      ),
      h("div", { class: "grid g-2-1" },
        panel({
          title: "Events",
          section: s.events,
          help: "Product events the app sent. Installations counts distinct installations that sent each event.",
          actions: segmented({ label: "Window", value: days, options: DAYS.map((v) => ({ value: v, label: `${v} days` })), onChange: (v) => go({ days: v === 30 ? undefined : v }) }),
          body: (data) => [
            h("p", { class: "lead" }, h("strong", null, num(data.events)), ` events in the last ${data.window_days} days.`),
            table({
              caption: "Events by name",
              rows: data.by_name,
              empty: "0 events observed",
              columns: [
                { label: "Event", cell: (r) => h("span", { class: "mono" }, r.event_name) },
                { label: "Category", cell: (r) => r.category },
                { label: "Events", num: true, cell: (r) => num(r.events) },
                { label: "Installations", num: true, cell: (r) => num(r.installations) },
              ],
            }),
          ],
        }),
        panel({
          title: "Session quality, 30 days",
          section: a,
          help: "How sessions in the window ended. None of these are excluded from the counts above.",
          body: (data) => kv([
            ["Sessions considered", num(data.sessions.d30)],
            ["Ended by the app", num(data.sessions.ended_explicitly), "The app sent an end message; others stop at their last heartbeat."],
            ["Start message only", num(data.sessions.single_message), "No heartbeat arrived after the start (duration 0)."],
            ["Capped at 24 hours", num(data.sessions.capped)],
            ["Future timestamps", num(data.sessions.future_timestamps), "Capped at the request time."],
          ]),
        }),
      ),
    ];
  },
};
