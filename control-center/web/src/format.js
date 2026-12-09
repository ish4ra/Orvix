// Formatting only. No business logic: every number arrives computed.
// Times are shown in the viewer's local time zone unless labelled UTC;
// daily series are UTC days and say so.

const numberFormat = new Intl.NumberFormat("en");
let regionNames = null;
try {
  regionNames = new Intl.DisplayNames(["en"], { type: "region" });
} catch {
  regionNames = null;
}

export const DASH = "—";

export function num(value) {
  return typeof value === "number" && Number.isFinite(value) ? numberFormat.format(value) : DASH;
}

export function percent(share) {
  if (typeof share !== "number" || !Number.isFinite(share)) return DASH;
  if (share > 0 && share < 0.01) return "<1%";
  return Math.round(share * 100) + "%";
}

export function duration(seconds) {
  if (typeof seconds !== "number" || !Number.isFinite(seconds)) return DASH;
  const s = Math.max(0, seconds);
  if (s < 60) return Math.round(s) + "s";
  if (s < 3600) return Math.round(s / 60) + "m";
  if (s < 86400) return (s / 3600).toFixed(1).replace(/\.0$/, "") + "h";
  return (s / 86400).toFixed(1).replace(/\.0$/, "") + "d";
}

/// "3m ago"; future times (clock differences) read "just now".
export function ago(iso, now) {
  const at = Date.parse(iso ?? "");
  if (!Number.isFinite(at)) return DASH;
  const seconds = Math.round((now - at) / 1000);
  if (seconds < 5) return "just now";
  if (seconds < 60) return seconds + "s ago";
  if (seconds < 3600) return Math.floor(seconds / 60) + "m ago";
  if (seconds < 86400) return Math.floor(seconds / 3600) + "h ago";
  return Math.floor(seconds / 86400) + "d ago";
}

export function dateTime(iso) {
  const at = Date.parse(iso ?? "");
  if (!Number.isFinite(at)) return DASH;
  return new Date(at).toLocaleString("en-GB", { day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit" });
}

export function date(iso) {
  const at = Date.parse(iso ?? "");
  if (!Number.isFinite(at)) return DASH;
  return new Date(at).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" });
}

/// "2026-10-21" (a UTC day) -> "21 Oct".
export function utcDay(day) {
  const at = Date.parse(day + "T00:00:00Z");
  if (!Number.isFinite(at)) return DASH;
  return new Date(at).toLocaleDateString("en-GB", { day: "numeric", month: "short", timeZone: "UTC" });
}

export function country(code) {
  if (!code) return "Unknown";
  try {
    const name = regionNames?.of(code);
    return name && name !== code ? `${name} (${code})` : code;
  } catch {
    return code;
  }
}

/// Short form of an installation id for lists; full ids live in the detail view.
export function shortId(id) {
  return typeof id === "string" && id ? id.slice(0, 8) : DASH;
}

export function plural(n, one, many = one + "s") {
  return `${num(n)} ${n === 1 ? one : many}`;
}

export function text(value) {
  return value === null || value === undefined || value === "" ? DASH : String(value);
}
