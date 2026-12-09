import { h } from "../dom.js";
import { country, dateTime, duration, num } from "../format.js";
import { href } from "../router.js";
import { decodeDevices, installationFilter, PLATFORMS, usable } from "../model.js";
import { callout, kpi, kv, panel, pill, select, table } from "../components/ui.js";
import { accountCell, countryCell, deviceCell, installationLink, seen, tvPill, versionCell } from "./common.js";

const PAGE = 50;

function filterBar(query, go) {
  const searchInput = h("input", { type: "search", value: query.search ?? "", placeholder: "Installation ID prefix", "aria-label": "Installation ID prefix", maxlength: "36", spellcheck: "false" });
  const versionInput = h("input", { type: "text", value: query.version ?? "", placeholder: "e.g. 0.7.9 or unknown", "aria-label": "Version", maxlength: "80", spellcheck: "false" });
  const countryInput = h("input", { type: "text", value: query.country ?? "", placeholder: "LK or unknown", "aria-label": "Country code", maxlength: "7", spellcheck: "false" });
  const submit = (e) => {
    e.preventDefault();
    go({
      search: searchInput.value.trim().toLowerCase() || undefined,
      version: versionInput.value.trim() || undefined,
      country: (countryInput.value.trim().length === 2 ? countryInput.value.trim().toUpperCase() : countryInput.value.trim().toLowerCase()) || undefined,
      page: undefined,
    });
  };
  return h("form", { class: "filters", onSubmit: submit },
    select({ label: "Platform", value: query.platform ?? "", options: [{ value: "", label: "All" }, ...PLATFORMS.map((p) => ({ value: p, label: p }))], onChange: (v) => go({ platform: v || undefined, page: undefined }) }),
    select({ label: "Active in", value: query.active_days ?? "", options: [{ value: "", label: "Any time" }, { value: "1", label: "24 hours" }, { value: "7", label: "7 days" }, { value: "30", label: "30 days" }, { value: "90", label: "90 days" }], onChange: (v) => go({ active_days: v || undefined, page: undefined }) }),
    select({ label: "Account", value: query.signed_in ?? "", options: [{ value: "", label: "Any" }, { value: "true", label: "Signed in" }, { value: "false", label: "Signed out" }], onChange: (v) => go({ signed_in: v || undefined, page: undefined }) }),
    select({ label: "Sort", value: query.sort ?? "last_seen", options: [{ value: "last_seen", label: "Last seen" }, { value: "first_seen", label: "First seen" }], onChange: (v) => go({ sort: v === "last_seen" ? undefined : v, page: undefined }) }),
    h("label", { class: "control" }, h("span", null, "Version"), versionInput),
    h("label", { class: "control" }, h("span", null, "Country"), countryInput),
    h("label", { class: "control grow" }, h("span", null, "Installation"), searchInput),
    h("button", { type: "submit", class: "btn" }, "Apply"),
  );
}

function activeFilters(query, go) {
  const chips = [];
  const add = (key, label) => chips.push(h("button", { type: "button", class: "chip", onClick: () => go({ [key]: undefined, ...(key === "devices" ? { dlabel: undefined } : {}), page: undefined }), "aria-label": `Remove filter ${label}` }, label, " ×"));
  if (query.devices) add("devices", `Device: ${query.dlabel ?? "selected"}`);
  if (query.account) add("account", `Account ${query.account.slice(0, 8)}`);
  if (query.country) add("country", `Country: ${query.country === "unknown" ? "Unknown" : country(query.country)}`);
  if (query.version) add("version", `Version: ${query.version}`);
  if (!chips.length) return null;
  return h("div", { class: "chips" }, chips, h("a", { href: href("installations"), class: "link" }, "Clear all"));
}

export const installations = {
  id: "installations",
  title: "Installations",
  request(route) {
    if (route.segments[0]) return { action: "installation", params: { id: route.segments[0] } };
    const q = route.query;
    const devices = q.devices ? decodeDevices(q.devices) : null;
    const page = Math.max(0, Math.min(1000, Number.parseInt(q.page ?? "0", 10) || 0));
    return {
      action: "installations",
      params: { filter: installationFilter(q, devices), sort: q.sort === "first_seen" ? "first_seen" : "last_seen", limit: PAGE, offset: page * PAGE },
    };
  },
  render(ctx) {
    return ctx.route.segments[0] ? detail(ctx) : list(ctx);
  },
};

function list({ sections: s, query, go, now, navigate }) {
  const section = s.installations;
  const page = Math.max(0, Number.parseInt(query.page ?? "0", 10) || 0);
  return [
    filterBar(query, go),
    activeFilters(query, go),
    query.devices && !decodeDevices(query.devices) ? callout("warning", "The device filter in this link is not valid and was ignored.") : null,
    panel({
      title: "Installations",
      help: "One row per installation (a random ID per app install). Attributes are the latest the installation reported.",
      section,
      wide: true,
      body: (data) => {
        const from = data.total ? data.offset + 1 : 0;
        const to = data.offset + data.rows.length;
        return [
          table({
            caption: "Installations",
            rows: data.rows,
            empty: "0 installations match these filters",
            onRow: (r) => navigate(href("installations", {}, [r.installation_id])),
            columns: [
              { label: "Installation", cell: (r) => installationLink(r.installation_id) },
              { label: "Last seen", cell: (r) => seen(r.last_seen_at, now) },
              { label: "First seen", cell: (r) => h("span", { title: r.first_seen_at }, dateTime(r.first_seen_at)) },
              { label: "Platform", cell: (r) => [r.platform, " ", tvPill(r.is_tv)] },
              { label: "Device", cell: (r) => deviceCell(r.device) },
              { label: "Version", cell: (r) => versionCell(r.app_version, r.build_number) },
              { label: "Country", cell: (r) => countryCell(r.country) },
              { label: "Locale", cell: (r) => r.locale ?? "—" },
              { label: "Account", cell: accountCell },
              { label: "Sessions", num: true, cell: (r) => num(r.sessions_total ?? null) },
            ],
          }),
          h("div", { class: "pager" },
            h("span", { class: "muted" }, `${num(from)}–${num(to)} of ${num(data.total)}`),
            h("button", { type: "button", class: "btn ghost", disabled: page === 0, onClick: () => go({ page: page - 1 || undefined }) }, "Previous"),
            h("button", { type: "button", class: "btn ghost", disabled: to >= data.total, onClick: () => go({ page: page + 1 }) }, "Next"),
          ),
        ];
      },
    }),
  ];
}

function detail({ sections: s, now }) {
  const section = s.installation;
  if (usable(section) && section.data.found === false) {
    return [h("p", null, h("a", { href: href("installations"), class: "link" }, "← Installations")), callout("neutral", "No installation with this ID exists.")];
  }
  const d = usable(section) ? section.data : null;
  return [
    h("p", null, h("a", { href: href("installations"), class: "link" }, "← Installations")),
    d ? h("h2", { class: "page-sub mono" }, d.installation.installation_id) : null,
    h("div", { class: "grid g-2" },
      panel({
        title: "Installation",
        section,
        body: (data) => {
          const i = data.installation;
          return kv([
            ["Device", deviceCell(i.device)],
            ["Reported device", [i.device_manufacturer, i.device_model].filter(Boolean).join(" ") || "Not reported", "Exactly what the app reported (Android only)."],
            ["Form factor", i.device_type ?? "Not reported"],
            ["Platform", [i.platform, " ", tvPill(i.is_tv), i.platform_raw && i.platform_raw !== i.platform ? h("span", { class: "muted" }, ` (reported "${i.platform_raw}")`) : null]],
            ["Version", versionCell(i.app_version, i.build_number)],
            ["OS version", i.os_version ?? "Not reported"],
            ["Locale", i.locale ?? "Not reported"],
            ["Network country", countryCell(i.country)],
            ["First seen", dateTime(i.first_seen_at)],
            ["Last seen", [dateTime(i.last_seen_at), h("span", { class: "muted" }, ` (${seen(i.last_seen_at, now).textContent})`)]],
            ["Current account", accountCell(i)],
          ]);
        },
      }),
      panel({
        title: "Totals",
        section,
        body: (data) => [
          h("div", { class: "kpis small" },
            kpi({ label: "Sessions", value: data.totals.sessions, section }),
            kpi({ label: "Events", value: data.totals.events, section }),
            kpi({ label: "Errors", value: data.totals.errors, section }),
          ),
          h("h3", null, "Accounts on this installation"),
          table({
            caption: "Accounts",
            rows: data.accounts,
            empty: "No account has signed in here",
            columns: [
              { label: "Account", cell: accountCell },
              { label: "Last signed-in session", cell: (r) => seen(r.last_at, now) },
              { label: "", cell: (r) => (r.currently_linked ? pill("Current", "good") : null) },
            ],
          }),
          h("h3", null, "Versions used"),
          table({
            caption: "Versions",
            rows: data.versions,
            columns: [
              { label: "Version", cell: (r) => versionCell(r.version) },
              { label: "Sessions", num: true, cell: (r) => num(r.sessions) },
              { label: "First", cell: (r) => dateTime(r.first_seen_at) },
              { label: "Last", cell: (r) => dateTime(r.last_seen_at) },
            ],
          }),
        ],
      }),
    ),
    panel({
      title: "Recent sessions",
      section,
      wide: true,
      body: (data) => table({
        caption: "Sessions",
        rows: data.sessions,
        columns: [
          { label: "Started", cell: (r) => dateTime(r.started_at) },
          { label: "Duration", num: true, cell: (r) => h("span", { title: "Started to last heartbeat, capped at 24 hours" }, duration(r.duration_seconds)) },
          { label: "State", cell: (r) => (r.ended_at ? "Ended" : r.is_foreground ? "Foreground" : "Background") },
          { label: "Account", cell: accountCell },
          { label: "Version", cell: (r) => versionCell(r.app_version, r.build_number) },
          { label: "Country", cell: (r) => countryCell(r.country) },
          { label: "Last heartbeat", cell: (r) => seen(r.last_heartbeat_at, now) },
        ],
      }),
    }),
    h("div", { class: "grid g-2" },
      panel({
        title: "Recent events",
        section,
        body: (data) => table({
          caption: "Events",
          rows: data.events,
          dense: true,
          columns: [
            { label: "When", cell: (r) => dateTime(r.occurred_at) },
            { label: "Event", cell: (r) => h("span", { class: "mono" }, r.event_name) },
            { label: "Category", cell: (r) => r.event_category },
            { label: "Properties", cls: "clip", cell: (r) => h("span", { class: "mono muted", title: JSON.stringify(r.properties) }, Object.keys(r.properties ?? {}).length ? JSON.stringify(r.properties) : "—") },
          ],
        }),
      }),
      panel({
        title: "Recent errors",
        section,
        body: (data) => table({
          caption: "Errors",
          rows: data.errors,
          dense: true,
          empty: "0 errors observed",
          columns: [
            { label: "When", cell: (r) => h("a", { href: href("reliability", {}, [String(r.id)]) }, dateTime(r.occurred_at)) },
            { label: "Type", cell: (r) => [r.error_type, r.fatal ? [" ", pill("Fatal", "critical")] : null] },
            { label: "Message", cls: "clip", cell: (r) => h("span", { title: r.message }, r.message) },
            { label: "Version", cell: (r) => versionCell(r.app_version) },
          ],
        }),
      }),
    ),
  ];
}

