// Shared building blocks. Every component that shows backend data takes
// the section it came from, so it can show "unavailable", "stale" or
// "partial" in place instead of a misleading number.

import { h } from "../dom.js";
import { DASH, num } from "../format.js";
import { FRESHNESS, metricState, SECTION_STATUS, usable, visibleIssues } from "../model.js";

const TONE_ICON = { good: "●", warning: "▲", critical: "■", neutral: "○", info: "i" };

export function pill(label, tone = "neutral", title = null) {
  return h("span", { class: `pill tone-${tone}`, title }, h("span", { class: "pill-icon", "aria-hidden": "true" }, TONE_ICON[tone] ?? "○"), label);
}

export function statusPill(status) {
  const s = SECTION_STATUS[status] ?? { label: status, tone: "neutral" };
  return pill(s.label, s.tone);
}

export function freshnessPill(telemetry, agoText) {
  const f = FRESHNESS[telemetry?.state] ?? FRESHNESS.unknown;
  return pill(agoText ? `${f.label} · ${agoText}` : f.label, f.tone, "Time since the newest telemetry message reached the backend");
}

export function info(text) {
  return h("span", { class: "info", tabindex: "0", role: "note", "aria-label": text, title: text }, "?");
}

function issueList(section) {
  const issues = visibleIssues(section);
  if (!issues.length) return null;
  return h("ul", { class: "issues" }, issues.map((i) => h("li", { class: `issue sev-${i.severity}` }, pill(i.severity === "error" ? "Error" : i.severity === "warning" ? "Warning" : "Note", i.severity === "error" ? "critical" : i.severity === "warning" ? "warning" : "neutral"), " ", i.message)));
}

/// A titled panel around one section. `body(data)` renders the content when
/// the section is usable; otherwise the reasons are shown instead.
export function panel({ title, subtitle = null, help = null, section, body, actions = null, wide = false, kind = null, id = null }) {
  const head = h("header", { class: "panel-head" },
    h("div", { class: "panel-title" }, h("h2", null, title), help ? info(help) : null, section && section.status !== "ok" ? statusPill(section.status) : null),
    actions ? h("div", { class: "panel-actions" }, actions) : null,
  );
  let content;
  if (section === undefined) content = h("div", { class: "skeleton", "aria-busy": "true" }, "Loading…");
  else if (!usable(section)) content = h("div", { class: "unavailable" }, h("strong", null, "Unavailable."), " This data could not be retrieved; nothing here is a zero.");
  else content = body(section.data);
  return h("section", { class: ["panel", wide && "wide", kind && `panel-${kind}`], id },
    head,
    subtitle ? h("p", { class: "panel-sub" }, subtitle) : null,
    section ? issueList(section) : null,
    content,
  );
}

/// One headline number.
/// `counts: false` for measurements (a clock difference), where 0 is not "0 observed".
export function kpi({ label, value, section, format = num, hint = null, help = null, href = null, emphasis = false, counts = true }) {
  let state = section === undefined ? { kind: "loading", note: "Loading…" } : metricState(section, value);
  if (!counts && state.kind === "zero") state = { kind: "value", note: null };
  const shown = state.kind === "unavailable" || state.kind === "loading" ? DASH : format(value);
  const tag = href ? "a" : "div";
  return h(tag, { class: ["kpi", `kpi-${state.kind}`, emphasis && "kpi-emphasis"], href },
    h("div", { class: "kpi-label" }, label, help ? info(help) : null),
    h("div", { class: "kpi-value" }, shown),
    state.note || hint ? h("div", { class: "kpi-note" }, state.note ?? hint) : null,
  );
}

/// Horizontal bars with counts and shares. Rows: { label, value, share?, href?, sub? }.
export function bars(rows, { limit = 12, moreHref = null, unit = "installations", emptyText = "0 observed" } = {}) {
  if (!rows.length) return h("p", { class: "empty" }, emptyText);
  const max = Math.max(1, ...rows.map((r) => r.value));
  const shown = rows.slice(0, limit);
  return h("div", { class: "bars" },
    shown.map((r) => {
      const label = h("span", { class: "bar-label", title: r.title ?? r.label }, r.label, r.sub ? h("span", { class: "bar-sub" }, r.sub) : null);
      const row = [
        r.href ? h("a", { href: r.href, class: "bar-link" }, label) : label,
        h("span", { class: "bar-track", "aria-hidden": "true" }, h("span", { class: "bar-fill", style: { width: Math.max(1.5, (r.value / max) * 100) + "%" } })),
        h("span", { class: "bar-value" }, num(r.value), r.share !== undefined ? h("span", { class: "bar-share" }, " " + Math.round(r.share * 100) + "%") : null),
      ];
      return h("div", { class: "bar-row", title: `${r.title ?? r.label}: ${num(r.value)} ${unit}` }, row);
    }),
    rows.length > limit
      ? h("p", { class: "more" }, moreHref ? h("a", { href: moreHref }, `+${rows.length - limit} more`) : `+${rows.length - limit} more`)
      : null,
  );
}

/// columns: [{ label, cell(row) -> node|string, num?, help? }]
export function table({ columns, rows, empty = "0 observed", rowKey = null, onRow = null, caption = null, dense = false }) {
  if (!rows.length) return h("p", { class: "empty" }, empty);
  return h("div", { class: "table-wrap", tabindex: "0", role: "region", "aria-label": caption ?? "table" },
    h("table", { class: dense ? "dense" : null },
      caption ? h("caption", { class: "sr-only" }, caption) : null,
      h("thead", null, h("tr", null, columns.map((c) => h("th", { class: c.num ? "num" : null, scope: "col" }, c.label, c.help ? info(c.help) : null)))),
      h("tbody", null, rows.map((row) =>
        h("tr", {
          class: onRow ? "clickable" : null,
          dataset: rowKey ? { key: rowKey(row) } : undefined,
          tabindex: onRow ? "0" : null,
          onClick: onRow ? (e) => { if (!e.target.closest("a,button,summary")) onRow(row); } : null,
          onKeydown: onRow ? (e) => { if (e.key === "Enter" && e.target === e.currentTarget) onRow(row); } : null,
        }, columns.map((c) => h("td", { class: c.num ? "num" : c.cls ?? null }, c.cell(row))))
      )),
    ),
  );
}

/// A row of choices bound to the route. options: [{ value, label }]
export function segmented({ label, options, value, onChange }) {
  return h("div", { class: "segmented", role: "group", "aria-label": label },
    options.map((o) => h("button", {
      type: "button",
      class: String(o.value) === String(value) ? "active" : null,
      "aria-pressed": String(String(o.value) === String(value)),
      onClick: () => onChange(o.value),
    }, o.label)));
}

export function select({ label, options, value, onChange, id = null }) {
  return h("label", { class: "control" }, h("span", null, label),
    h("select", { id, onChange: (e) => onChange(e.target.value) },
      options.map((o) => h("option", { value: o.value, selected: String(o.value) === String(value ?? "") }, o.label))));
}

export function kv(pairs) {
  return h("dl", { class: "kv" }, pairs.filter(Boolean).map(([k, v, help]) => [h("dt", null, k, help ? info(help) : null), h("dd", null, v)]));
}

export function callout(tone, ...children) {
  return h("div", { class: `callout tone-${tone}`, role: tone === "critical" ? "alert" : "status" }, children);
}
