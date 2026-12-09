import { h } from "../dom.js";
import { country, num, percent } from "../format.js";
import { href } from "../router.js";
import { pick, usable } from "../model.js";
import { bars, kpi, kv, panel, pill, segmented, table } from "../components/ui.js";
import { deviceHref, windowLabel } from "./common.js";

const WINDOWS = [1, 7, 30, 90, "all"];
const CONFIDENCE = {
  exact: ["Exact model", "good"],
  family: ["Device family", "neutral"],
  reported: ["As reported", "neutral"],
  platform: ["Platform only", "neutral"],
  unknown: ["Unknown", "warning"],
};

const windowOf = (query) => (query.days === "all" ? "all" : pick(query.days, WINDOWS.filter((w) => w !== "all"), 30));

export const audience = {
  id: "audience",
  title: "Audience",
  request: (route) => ({ action: "audience", params: { days: windowOf(route.query) } }),
  render({ sections: s, query, go }) {
    const days = windowOf(query);
    const section = s.audience;
    const d = usable(section) ? section.data : {};
    const active = days === "all" ? undefined : days;
    const instHref = (extra) => href("installations", { ...extra, active_days: active });
    return [
      h("div", { class: "toolbar" },
        segmented({
          label: "Window",
          value: days,
          options: WINDOWS.map((w) => ({ value: w, label: w === "all" ? "All time" : w === 1 ? "24 h" : `${w} days` })),
          onChange: (v) => go({ days: v === 30 ? undefined : v }),
        }),
        h("span", { class: "muted" }, `Installations active in the ${windowLabel(days)}, described by the latest attributes each one reported.`),
      ),
      h("div", { class: "kpis" },
        kpi({ label: "Installations", value: d.installations, section, href: instHref({}) }),
        kpi({ label: "Signed in", value: d.signed_in_installations, section, help: "Installations whose latest state has an account linked.", href: instHref({ signed_in: "true" }) }),
        kpi({ label: "Unknown platform", value: d.quality?.unknown_platform, section, help: "Installations whose platform label is not recognised." }),
        kpi({ label: "Unknown country", value: d.quality?.unknown_country, section }),
      ),
      h("div", { class: "grid g-3" },
        panel({
          title: "Platforms",
          section,
          help: "From the platform each installation reported. Android TV is the TV build, not a guess from the device.",
          body: (data) => bars(data.platforms.map((p) => ({
            label: p.platform, value: p.installations, share: p.share, href: instHref({ platform: p.platform }),
            sub: p.tv_flag && p.platform !== "Android TV" ? ` ${num(p.tv_flag)} report a TV` : null,
          }))),
        }),
        panel({
          title: "Form factors",
          section,
          help: "Device type reported by the app (Mobile, TV, Desktop). Not reported by older versions.",
          body: (data) => bars(data.form_factors.map((f) => ({ label: f.form_factor ?? "Not reported", value: f.installations, share: f.share }))),
        }),
        panel({
          title: "Manufacturers",
          section,
          help: "Android only; other platforms do not report a manufacturer.",
          body: (data) => bars(data.manufacturers.map((m) => ({ label: m.manufacturer ?? "Not reported", value: m.installations, share: m.share }))),
        }),
      ),
      panel({
        title: "Devices",
        wide: true,
        section,
        help: "Model codes are translated to marketing names only when known (e.g. SM-S928B → Galaxy S24 Ultra). Unknown codes are shown as reported.",
        body: (data) => table({
          caption: "Devices",
          rows: data.devices,
          columns: [
            { label: "Device", cell: (r) => h("a", { href: deviceHref(r, { active_days: active }) }, r.label) },
            { label: "Identification", cell: (r) => pill(...(CONFIDENCE[r.confidence] ?? CONFIDENCE.unknown)) },
            { label: "Form factor", cell: (r) => r.form_factor ?? "—" },
            { label: "Platforms", cell: (r) => Object.entries(r.platforms).map(([p, n]) => `${p} ${n}`).join(", ") },
            { label: "Reported as", cls: "clip", cell: (r) => h("span", { class: "mono muted" }, r.variants.map((v) => [v.manufacturer, v.model].filter(Boolean).join(" ") || "—").join(", ")) },
            { label: "Installations", num: true, cell: (r) => num(r.installations) },
            { label: "Share", num: true, cell: (r) => percent(r.share) },
          ],
        }),
      }),
      h("div", { class: "grid g-2" },
        panel({
          title: "Network countries",
          section,
          help: "Approximate country of the network; VPNs and proxies move it. Unknown is part of the total.",
          body: (data) => bars(data.countries.map((c) => ({ label: country(c.country), value: c.installations, share: c.share, href: instHref({ country: c.country ?? "unknown" }) })), { limit: 25 }),
        }),
        panel({
          title: "Languages",
          section,
          help: "Device locale reported by the app.",
          body: (data) => bars(data.locales.map((l) => ({ label: l.locale ?? "Not reported", value: l.installations, share: l.share })), { limit: 15 }),
        }),
      ),
      panel({
        title: "Data quality",
        section,
        help: "Counts of installations in this window with missing or inconsistent attributes. Nothing here is hidden from the totals.",
        body: (data) => kv([
          ["Unrecognised platform", [num(data.quality.unknown_platform), data.quality.unknown_platform_labels.length ? h("span", { class: "muted mono" }, ` (${data.quality.unknown_platform_labels.join(", ")})`) : null]],
          ["No country", num(data.quality.unknown_country)],
          ["No version", num(data.quality.missing_version)],
          ["Android without model", num(data.quality.android_without_model), "Android builds before device reporting, or a failed lookup."],
          ["Form factor disagrees with platform", num(data.quality.form_factor_mismatch)],
          ["TV flag disagrees with platform", num(data.quality.tv_flag_inconsistent)],
          ["Last seen in the future", num(data.quality.future_last_seen)],
        ]),
      }),
    ];
  },
};
