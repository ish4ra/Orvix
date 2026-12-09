import { h } from "../dom.js";
import { country, date, duration, num, percent, plural } from "../format.js";
import { href } from "../router.js";
import { usable } from "../model.js";
import { bars, callout, kpi, panel, pill } from "../components/ui.js";
import { dailyBars, splitBar } from "../components/charts.js";
import { statusParts } from "./versions.js";

export const overview = {
  id: "overview",
  title: "Overview",
  request: () => ({ action: "overview", params: {} }),
  render({ sections: s }) {
    const a = s.activity;
    const d = usable(a) ? a.data : {};
    const r = s.reliability;
    return [
      h("div", { class: "kpis" },
        kpi({ label: "Online now", value: d.online?.installations, section: a, emphasis: true, href: href("live"),
          help: "Installations with the app in the foreground and a heartbeat in the last 3 minutes.",
          hint: d.online ? `${num(d.online.sessions)} foreground sessions` : null }),
        kpi({ label: "Active 24 h", value: d.active?.h24, section: a, help: "Installations that sent any telemetry in the rolling last 24 hours (not the calendar day)." }),
        kpi({ label: "Active 7 days", value: d.active?.d7, section: a }),
        kpi({ label: "Active 30 days", value: d.active?.d30, section: a, href: href("installations", { active_days: 30 }) }),
        kpi({ label: "New 7 days", value: d.new_installations?.d7, section: a, help: "Installations first seen in the last 7 days. A reinstall or cleared app data counts as new." }),
        kpi({ label: "All installations", value: d.installations_total, section: a, href: href("installations"),
          help: "Every installation ever recorded. An installation is a random ID per app install, not a person or a device." }),
        kpi({ label: "Signed-in accounts 30 d", value: d.signed_in_accounts_30d, section: a, href: href("accounts"),
          help: "Distinct accounts with at least one signed-in session in the last 30 days." }),
        kpi({ label: "Errors 30 days", value: d.errors_30d?.total, section: a, href: href("reliability"),
          hint: d.errors_30d ? `${num(d.errors_30d.fatal)} fatal` : null }),
      ),
      h("div", { class: "grid g-2-1" },
        panel({
          title: "Daily active installations",
          help: "Distinct installations with a session on each UTC day. A session that crosses midnight counts on both days.",
          section: a,
          body: (data) => [
            dailyBars(data.daily.map((p) => ({ ...p, value: p.active_installations })), {
              label: "active installations",
              describe: (p) => [`${num(p.active_installations)} active installations`, `${num(p.sessions_started)} sessions started`, `${num(p.new_installations)} new installations`],
            }),
            h("p", { class: "foot" }, "Last 30 UTC days; the last bar is today so far. ",
              `Median session ${duration(data.sessions.median_seconds)}, ${num(data.sessions.d30)} sessions in 30 days. `,
              h("a", { href: href("usage") }, "Usage details")),
          ],
        }),
        panel({
          title: "Platforms",
          subtitle: "Installations active in the last 30 days, by the platform they last reported.",
          section: s.audience,
          body: (data) => bars(data.platforms.map((p) => ({
            label: p.platform, value: p.installations, share: p.share,
            href: href("installations", { platform: p.platform, active_days: 30 }),
          }))),
          actions: h("a", { href: href("audience"), class: "link" }, "Audience"),
        }),
      ),
      h("div", { class: "grid g-3" },
        panel({
          title: "Version adoption",
          subtitle: "Installations active in the last 30 days, by the version they run now.",
          section: s.adoption,
          actions: h("a", { href: href("versions"), class: "link" }, "Versions"),
          body: (data) => [
            data.summary ? splitBar(statusParts(data.summary), { total: data.installations }) : h("p", { class: "empty" }, "Unavailable"),
            h("dl", { class: "kv compact" },
              h("dt", null, "Latest stable"), h("dd", null, data.latest.stable ? `${data.latest.stable.version} · ${date(data.latest.stable.published_at)}` : "Unknown"),
              h("dt", null, "Latest beta"), h("dd", null, data.latest.prerelease ? `${data.latest.prerelease.version} · ${date(data.latest.prerelease.published_at)}` : "Unknown"),
            ),
          ],
        }),
        panel({
          title: "Network countries",
          help: "Approximate country of the network the app connected from. VPNs and proxies move it.",
          subtitle: "Installations active in the last 30 days.",
          section: s.audience,
          body: (data) => bars(data.countries.map((c) => ({
            label: country(c.country), value: c.installations, share: c.share,
            href: href("installations", { country: c.country ?? "unknown", active_days: 30 }),
          })), { limit: 8, moreHref: href("audience") }),
        }),
        panel({
          title: "Reliability, 7 days",
          section: r,
          actions: h("a", { href: href("reliability", { days: 7 }), class: "link" }, "Reliability"),
          body: (data) => [
            h("p", { class: "lead" }, h("strong", null, num(data.totals.errors)), ` errors (${num(data.totals.fatal)} fatal) on `, h("strong", null, num(data.totals.installations)), ` installations, ${num(data.totals.groups)} distinct issues.`),
            data.groups.length
              ? h("ul", { class: "list" }, data.groups.slice(0, 5).map((g) => h("li", null,
                h("a", { href: href("reliability", { days: 7, issue: g.fingerprint }) }, g.error_type),
                g.is_new ? pill("New", "warning", `First seen in the last ${data.new_issue_days} days`) : null,
                h("span", { class: "muted" }, ` ${num(g.errors)} · ${num(g.installations)} inst.`),
                h("div", { class: "clip muted" }, g.sample_message))))
              : h("p", { class: "empty" }, "0 errors observed"),
          ],
        }),
      ),
      h("div", { class: "grid g-2" },
        panel({
          title: "GitHub download activity",
          kind: "downloads",
          subtitle: "File downloads from GitHub releases. Not users, installs or devices.",
          section: s.downloads,
          actions: h("a", { href: href("releases"), class: "link" }, "Releases"),
          body: (data) => [
            h("div", { class: "kpis small" },
              kpi({ label: "All app downloads", value: data.totals.public_app_downloads, section: s.downloads }),
              kpi({ label: data.latest_stable ? `Stable ${data.latest_stable.version}` : "Latest stable", value: data.latest_stable?.total_downloads ?? null, section: s.downloads }),
              kpi({ label: data.latest_prerelease ? `Beta ${data.latest_prerelease.version}` : "Latest beta", value: data.latest_prerelease?.total_downloads ?? null, section: s.downloads }),
            ),
          ],
        }),
        panel({
          title: "Accounts",
          section: s.accounts,
          actions: h("a", { href: href("accounts"), class: "link" }, "Accounts"),
          body: (data) => h("div", { class: "kpis small" },
            kpi({ label: "Registered", value: data.registered, section: s.accounts, help: "Supabase Auth accounts." }),
            kpi({ label: "Seen in telemetry", value: data.with_telemetry, section: s.accounts, help: "Accounts that signed in on at least one installation." }),
            kpi({ label: "Active 30 days", value: data.active_30d, section: s.accounts }),
          ),
        }),
      ),
      d.sessions?.future_timestamps
        ? callout("warning", `${plural(d.sessions.future_timestamps, "session carries", "sessions carry")} timestamps in the future and ${d.sessions.future_timestamps === 1 ? "is" : "are"} capped at now. `, h("a", { href: href("health") }, "Health"))
        : null,
      usable(s.audience) && s.audience.data.quality.unknown_platform
        ? h("p", { class: "foot" }, `${plural(s.audience.data.quality.unknown_platform, "active installation")} reported an unrecognised platform (${percent(s.audience.data.quality.unknown_platform / Math.max(1, s.audience.data.installations))}).`)
        : null,
    ];
  },
};
