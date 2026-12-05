import { h } from "../dom.js";
import { country, dateTime, num } from "../format.js";
import { href } from "../router.js";
import { usable } from "../model.js";
import { callout, kpi, panel, pill, table } from "../components/ui.js";
import { installationLink, seen, tvPill, versionCell } from "./common.js";

const uuidRe = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const accounts = {
  id: "accounts",
  title: "Accounts",
  request: () => ({ action: "accounts", params: {} }),
  render({ sections: s, query, go, now }) {
    const section = s.accounts;
    const d = usable(section) ? section.data : {};
    const focus = uuidRe.test(query.account ?? "") ? query.account.toLowerCase() : null;
    const search = String(query.q ?? "").trim().toLowerCase();
    const searchInput = h("input", { type: "search", value: query.q ?? "", placeholder: "Name or email", "aria-label": "Search accounts", maxlength: "120" });
    return [
      h("div", { class: "kpis" },
        kpi({ label: "Registered accounts", value: d.registered, section, help: "Supabase Auth accounts. An account is a login, not a person or a device." }),
        kpi({ label: "Seen in telemetry", value: d.with_telemetry, section, help: "Accounts that had a signed-in session on at least one installation." }),
        kpi({ label: "Active 30 days", value: d.active_30d, section, help: "Accounts with a signed-in session in the last 30 days." }),
        kpi({ label: "Account–installation links", value: d.links_total, section }),
      ),
      h("form", { class: "filters", onSubmit: (e) => { e.preventDefault(); go({ q: searchInput.value.trim() || undefined, account: undefined }); } },
        h("label", { class: "control grow" }, h("span", null, "Search"), searchInput),
        h("button", { type: "submit", class: "btn" }, "Search"),
        focus || search ? h("a", { href: href("accounts"), class: "link" }, "Show all") : null,
      ),
      panel({
        title: "Accounts",
        wide: true,
        section,
        help: "Installations come from signed-in sessions plus each installation's current account, so an account that signed out still lists the installations it used.",
        body: (data) => {
          let rows = data.accounts;
          if (focus) rows = rows.filter((a) => a.id.toLowerCase() === focus);
          else if (search) rows = rows.filter((a) => `${a.display_name ?? ""} ${a.email ?? ""}`.toLowerCase().includes(search));
          if (focus && !rows.length) return callout("neutral", "No account with this ID is registered or seen in telemetry.");
          return h("div", { class: "accounts" }, rows.length ? rows.map((a) => accountCard(a, now, !!focus)) : h("p", { class: "empty" }, "No accounts match"));
        },
      }),
    ];
  },
};

function accountCard(a, now, open) {
  const latest = a.latest;
  return h("details", { class: "account", open: open || null },
    h("summary", null,
      h("span", { class: "account-name" }, a.display_name ?? a.email ?? a.id, a.in_auth ? null : [" ", pill("Not in Auth", "warning", "Seen in telemetry but not a current Supabase Auth account (deleted?)")]),
      h("span", { class: "muted account-email" }, a.email ?? ""),
      h("span", { class: "account-stats" },
        h("span", { title: "Installations currently signed in to this account" }, `${num(a.installations_current)} current`),
        h("span", { title: "Installations this account ever signed in on" }, `${num(a.installations_ever)} ever`),
        h("span", { title: "Installations with a signed-in session in 30 days" }, `${num(a.installations_active_30d)} active`),
        h("span", { class: "muted" }, a.last_active_at ? `last active ${seen(a.last_active_at, now).textContent}` : "never active"),
      ),
      latest ? h("span", { class: "muted account-latest" }, `${latest.platform ?? "Unknown"} · ${latest.device ?? "Unknown device"} · ${latest.app_version ?? "unknown version"} · ${country(latest.country)}`) : null,
    ),
    h("div", { class: "account-body" },
      h("dl", { class: "kv compact" },
        h("dt", null, "Account ID"), h("dd", { class: "mono" }, a.id),
        h("dt", null, "Created"), h("dd", null, dateTime(a.created_at)),
        h("dt", null, "Last sign-in (Auth)"), h("dd", null, dateTime(a.last_sign_in_at)),
        h("dt", null, "Email confirmed"), h("dd", null, a.email_confirmed_at ? dateTime(a.email_confirmed_at) : "No"),
      ),
      table({
        caption: "Installations",
        rows: a.installations,
        empty: "No installation has signed in to this account",
        dense: true,
        columns: [
          { label: "Installation", cell: (r) => installationLink(r.installation_id) },
          { label: "Platform", cell: (r) => [r.platform ?? "—", " ", tvPill(r.is_tv)] },
          { label: "Device", cell: (r) => r.device ?? "—" },
          { label: "Version", cell: (r) => versionCell(r.app_version) },
          { label: "OS", cell: (r) => r.os_version ?? "—" },
          { label: "Country", cell: (r) => country(r.country) },
          { label: "Signed-in sessions", num: true, cell: (r) => num(r.sessions) },
          { label: "Last signed in", cell: (r) => seen(r.signed_in_last_at, now) },
          { label: "Installation last seen", cell: (r) => seen(r.installation_last_seen_at, now) },
          { label: "", cell: (r) => (r.currently_linked ? pill("Current", "good") : pill("Past", "neutral")) },
        ],
      }),
      h("p", { class: "foot" }, h("a", { href: href("installations", { account: a.id }) }, "Open in the installations explorer")),
    ),
  );
}
