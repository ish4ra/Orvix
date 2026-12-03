import { h } from "../dom.js";
import { duration, num } from "../format.js";
import { SESSION_STATES, pick, usable } from "../model.js";
import { info, kpi, panel, pill, segmented, table } from "../components/ui.js";
import { accountCell, countryCell, deviceCell, installationLink, seen, tvPill, versionCell } from "./common.js";

const STATES = ["all", "online", "background", "lost", "ended"];

export const live = {
  id: "live",
  title: "Live",
  request: () => ({ action: "live", params: {} }),
  render({ sections: s, query, go, now }) {
    const state = pick(query.state, STATES, "all");
    const section = s.live;
    const c = usable(section) ? section.data.counts : {};
    return [
      h("div", { class: "kpis" },
        kpi({ label: "Online", value: c.online, section, emphasis: true, help: SESSION_STATES.online.help }),
        kpi({ label: "Background", value: c.background, section, help: SESSION_STATES.background.help }),
        kpi({ label: "Lost", value: c.lost, section, help: SESSION_STATES.lost.help }),
        kpi({ label: "Ended", value: c.ended, section, help: SESSION_STATES.ended.help }),
        kpi({ label: "Active 5 min", value: usable(s.activity) ? s.activity.data.active.m5 : null, section: s.activity,
          help: "Installations with any session activity in the last 5 minutes, foreground or not." }),
      ),
      panel({
        title: "Sessions in the last 30 minutes",
        help: "Every session with a heartbeat in the last 30 minutes. Refreshes every 30 seconds.",
        section,
        wide: true,
        actions: segmented({
          label: "Session state",
          value: state,
          options: STATES.map((v) => ({ value: v, label: v === "all" ? "All" : SESSION_STATES[v].label })),
          onChange: (v) => go({ state: v === "all" ? undefined : v }),
        }),
        body: (data) => {
          const rows = data.sessions.filter((r) => state === "all" || r.state === state);
          return [
            data.truncated ? h("p", { class: "foot warn" }, "Showing the newest sessions only; the window holds more.") : null,
            table({
              caption: "Live sessions",
              rows,
              empty: state === "all" ? "0 sessions observed in the last 30 minutes" : `0 ${SESSION_STATES[state].label.toLowerCase()} sessions observed`,
              columns: [
                { label: "State", cell: (r) => pill(SESSION_STATES[r.state].label, SESSION_STATES[r.state].tone, SESSION_STATES[r.state].help) },
                { label: "Account", cell: accountCell },
                { label: "Platform", cell: (r) => [r.platform, " ", tvPill(r.is_tv)] },
                { label: "Device", cell: (r) => deviceCell(r.device) },
                { label: "Version", cell: (r) => versionCell(r.app_version, r.build_number) },
                { label: "Country", cell: (r) => countryCell(r.country) },
                { label: "OS", cell: (r) => r.os_version ?? "—" },
                { label: "Session", num: true, cell: (r) => h("span", { title: `Started ${r.started_at}` }, duration(r.duration_seconds)) },
                { label: "Last heartbeat", cell: (r) => seen(r.last_heartbeat_at, now) },
                { label: "Installation", cell: (r) => installationLink(r.installation_id) },
              ],
            }),
            h("p", { class: "foot" }, `${num(data.counts.total)} sessions since ${new Date(data.window_from).toISOString().slice(11, 16)} UTC. `,
              info("Online: foreground with a heartbeat in the last 3 minutes. Lost: no heartbeat for over 3 minutes and no end message.")),
          ];
        },
      }),
    ];
  },
};
