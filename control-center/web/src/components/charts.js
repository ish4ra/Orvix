// Small SVG charts. One y-axis each, thin bars with rounded data ends, a
// recessive grid, a hover tooltip on every bar and (for several series) a
// legend, so identity is never carried by color alone. Every chart has a
// table view next to it in its view.

import { h, svg } from "../dom.js";
import { num, utcDay } from "../format.js";

/// Categorical order validated for the dark surface (fixed; never cycled).
export const SERIES = ["#338ced", "#e76624", "#00a888", "#d28e05", "#e24d8b", "#0aac23"];
export const OTHER = "#5d6b61";
export const ACCENT = "#B9FF45";

const H = 200;
const PAD = { top: 12, right: 8, bottom: 26, left: 40 };

function niceMax(value) {
  if (value <= 4) return Math.max(1, Math.ceil(value));
  const pow = 10 ** Math.floor(Math.log10(value));
  for (const step of [1, 2, 2.5, 5, 10]) {
    if (step * pow >= value) return step * pow;
  }
  return 10 * pow;
}

/// Rounded top corners only (the data end), flat on the baseline.
function barPath(x, y, w, hgt, r = 4) {
  if (hgt <= 0) return "";
  const rr = Math.min(r, w / 2, hgt);
  return `M${x},${y + hgt}V${y + rr}Q${x},${y} ${x + rr},${y}H${x + w - rr}Q${x + w},${y} ${x + w},${y + rr}V${y + hgt}Z`;
}

function frame(max, days, W) {
  const innerW = W - PAD.left - PAD.right;
  const innerH = H - PAD.top - PAD.bottom;
  const step = innerW / days.length;
  const barW = Math.max(2, step - 2);
  const y = (v) => PAD.top + innerH - (v / max) * innerH;
  const nodes = [];
  for (const t of [0, max / 2, max]) {
    nodes.push(svg("line", { x1: PAD.left, x2: W - PAD.right, y1: y(t), y2: y(t), class: t === 0 ? "axis" : "gridline" }));
    nodes.push(svg("text", { x: PAD.left - 6, y: y(t) + 4, class: "tick", "text-anchor": "end" }, num(Math.round(t * 10) / 10)));
  }
  const labelAt = [0, Math.floor((days.length - 1) / 2), days.length - 1];
  for (const i of new Set(labelAt)) {
    nodes.push(svg("text", {
      x: PAD.left + i * step + step / 2, y: H - 8, class: "tick",
      "text-anchor": i === 0 ? "start" : i === days.length - 1 ? "end" : "middle",
    }, utcDay(days[i])));
  }
  return { nodes, step, barW, y, innerH };
}

function attachTooltip(host, tip, hits) {
  const hide = () => tip.classList.add("hidden");
  for (const { rect, html } of hits) {
    const show = () => {
      tip.replaceChildren(...html());
      tip.classList.remove("hidden");
      const box = host.getBoundingClientRect();
      const r = rect.getBoundingClientRect();
      const left = Math.min(Math.max(r.left - box.left + r.width / 2, 70), box.width - 70);
      tip.style.setProperty("left", left + "px");
      tip.style.setProperty("top", Math.max(r.top - box.top, 30) + "px");
    };
    rect.addEventListener("mouseenter", show);
    rect.addEventListener("focus", show);
    rect.addEventListener("mouseleave", hide);
    rect.addEventListener("blur", hide);
  }
}

/// Single-series daily bars. points: [{ day, value, ...}]; `describe(p)`
/// returns tooltip lines. The newest UTC day is partial and drawn as such.
export function dailyBars(points, { label, describe, partialLast = true, width = 720 }) {
  const W = width;
  if (!points.length) return h("p", { class: "empty" }, "0 observed");
  const max = niceMax(Math.max(...points.map((p) => p.value)));
  const days = points.map((p) => p.day);
  const f = frame(max, days, W);
  const tip = h("div", { class: "tip hidden", role: "status" });
  const hits = [];
  const marks = points.map((p, i) => {
    const x = PAD.left + i * f.step + 1;
    const top = f.y(p.value);
    const partial = partialLast && i === points.length - 1;
    const hit = svg("rect", {
      x: PAD.left + i * f.step, y: PAD.top, width: f.step, height: f.innerH, class: "hit", tabindex: "0",
      "aria-label": `${utcDay(p.day)}: ${num(p.value)} ${label}`,
    });
    hits.push({ rect: hit, html: () => [h("strong", null, utcDay(p.day) + (partial ? " (today so far, UTC)" : " (UTC)")), ...describe(p).map((l) => h("div", null, l))] });
    return [svg("path", { d: barPath(x, top, f.barW, f.y(0) - top), class: partial ? "bar partial" : "bar" }), hit];
  });
  const host = h("div", { class: "chart" },
    svg("svg", { viewBox: `0 0 ${W} ${H}`, role: "img", "aria-label": `${label}, last ${points.length} UTC days` }, f.nodes, marks),
    tip,
  );
  attachTooltip(host, tip, hits);
  return host;
}

/// Stacked daily bars, one series per entity. series: [{ name, points[] }]
/// in fixed order; `other` (if named) is drawn gray and listed last.
export function stackedDaily(days, series, { label, otherName = null, width = 720 }) {
  const W = width;
  if (!days.length || !series.length) return h("p", { class: "empty" }, "0 observed");
  const colorOf = new Map(series.map((s, i) => [s.name, s.name === otherName ? OTHER : SERIES[i % SERIES.length]]));
  const totals = days.map((_, i) => series.reduce((sum, s) => sum + (s.points[i] || 0), 0));
  const max = niceMax(Math.max(1, ...totals));
  const f = frame(max, days, W);
  const tip = h("div", { class: "tip hidden", role: "status" });
  const hits = [];
  const marks = days.map((day, i) => {
    const x = PAD.left + i * f.step + 1;
    let base = 0;
    const segs = [];
    const present = series.filter((s) => s.points[i] > 0);
    present.forEach((s, j) => {
      const v = s.points[i];
      const y0 = f.y(base);
      const y1 = f.y(base + v);
      // 2px surface gap between stacked segments; only the top segment is rounded.
      const height = Math.max(0, y0 - y1 - (j > 0 ? 2 : 0));
      const isTop = j === present.length - 1;
      segs.push(svg("path", {
        d: isTop ? barPath(x, y1, f.barW, height) : `M${x},${y1}h${f.barW}v${height}h${-f.barW}Z`,
        class: "seg", style: { fill: colorOf.get(s.name) },
      }));
      base += v;
    });
    const hit = svg("rect", {
      x: PAD.left + i * f.step, y: PAD.top, width: f.step, height: f.innerH, class: "hit", tabindex: "0",
      "aria-label": `${utcDay(day)}: ${present.map((s) => `${s.name} ${s.points[i]}`).join(", ") || "0 observed"}`,
    });
    hits.push({
      rect: hit,
      html: () => [
        h("strong", null, utcDay(day) + (i === days.length - 1 ? " (today so far, UTC)" : " (UTC)")),
        ...(present.length
          ? [...present].reverse().map((s) => h("div", { class: "tip-row" }, h("span", { class: "swatch", style: { background: colorOf.get(s.name) } }), `${s.name}: ${num(s.points[i])}`))
          : [h("div", null, "0 observed")]),
      ],
    });
    return [segs, hit];
  });
  const host = h("div", { class: "chart" },
    svg("svg", { viewBox: `0 0 ${W} ${H}`, role: "img", "aria-label": `${label}, last ${days.length} UTC days` }, f.nodes, marks),
    tip,
  );
  attachTooltip(host, tip, hits);
  return h("div", null,
    h("ul", { class: "legend", "aria-label": "Legend" }, series.map((s) => h("li", null, h("span", { class: "swatch", style: { background: colorOf.get(s.name) } }), s.name))),
    host,
  );
}

/// One proportional bar split into parts (e.g. version status). parts:
/// [{ label, value, tone }]; tones map to the reserved status colors and
/// each part is labelled, never color-only.
export function splitBar(parts, { total }) {
  const shown = parts.filter((p) => p.value > 0);
  if (!total || !shown.length) return h("p", { class: "empty" }, "0 observed");
  return h("div", { class: "split" },
    h("div", { class: "split-track", role: "img", "aria-label": shown.map((p) => `${p.label} ${p.value}`).join(", ") },
      shown.map((p) => h("span", { class: `split-part tone-${p.tone}`, style: { width: (p.value / total) * 100 + "%" }, title: `${p.label}: ${num(p.value)}` }))),
    h("ul", { class: "split-legend" }, shown.map((p) =>
      h("li", null, h("span", { class: `swatch tone-${p.tone}` }), p.label, h("span", { class: "muted" }, ` ${num(p.value)} · ${Math.round((p.value / total) * 100)}%`)))),
  );
}
