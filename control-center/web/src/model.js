// Pure, testable helpers that interpret backend sections for display.
// No DOM here (control-center/web_test.ts runs these in Deno).

export const CHANNEL_LABELS = {
  stable: "Stable",
  prerelease: "Beta",
  draft: "Draft / Private",
  not_published: "Not a public release",
  unknown: "Unknown",
};

export const VERSION_STATUS = {
  latest_stable: { label: "Latest stable", tone: "good" },
  latest_prerelease: { label: "Latest beta", tone: "good" },
  behind_stable: { label: "Behind latest stable", tone: "warning" },
  behind_prerelease: { label: "Older beta", tone: "warning" },
  ahead: { label: "Newer than any public release", tone: "neutral" },
  unknown: { label: "Unknown", tone: "neutral" },
};

export const SESSION_STATES = {
  online: { label: "Online", tone: "good", help: "In the foreground with a heartbeat in the last 3 minutes." },
  background: { label: "Background", tone: "neutral", help: "Open but not on screen." },
  lost: { label: "Lost", tone: "warning", help: "Stopped sending heartbeats without ending (app killed, device asleep or offline)." },
  ended: { label: "Ended", tone: "neutral", help: "The app reported the session's end." },
};

export const SECTION_STATUS = {
  ok: { label: "OK", tone: "good" },
  partial: { label: "Partial", tone: "warning" },
  stale: { label: "Stale", tone: "warning" },
  unavailable: { label: "Unavailable", tone: "critical" },
};

export const FRESHNESS = {
  fresh: { label: "Telemetry live", tone: "good" },
  quiet: { label: "Telemetry quiet", tone: "neutral" },
  stale: { label: "Telemetry stale", tone: "warning" },
  none: { label: "No telemetry yet", tone: "warning" },
  unknown: { label: "Telemetry unknown", tone: "critical" },
};

export const PLATFORMS = ["Android Mobile", "Android TV", "Windows", "macOS", "iOS", "Linux", "Unknown"];

export function usable(section) {
  return !!section && section.status !== "unavailable" && section.data !== null && section.data !== undefined;
}

/// How one number from a section should be shown. A failed source is never
/// a zero, and a zero from a stale source says so.
export function metricState(section, value) {
  if (!usable(section) || value === null || value === undefined || !Number.isFinite(value)) {
    const reason = section?.issues?.find((i) => i.severity === "error")?.message;
    return { kind: "unavailable", note: reason || "Unavailable" };
  }
  if (section.status === "stale") return { kind: "stale", note: value === 0 ? "0 observed, telemetry stale" : "Telemetry stale" };
  if (value === 0) return { kind: "zero", note: "0 observed" };
  return { kind: "value", note: null };
}

/// Issues worth showing in a panel, most severe first.
export function visibleIssues(section) {
  const order = { error: 0, warning: 1, info: 2 };
  return [...(section?.issues ?? [])].sort((a, b) => order[a.severity] - order[b.severity]);
}

const INSTALLATION_KEYS = ["platform", "version", "country", "active_days", "account", "signed_in", "search", "device"];

/// Route query -> API filter. Only valid values pass, so a hand-edited URL
/// cannot send an invalid request.
export function installationFilter(query, deviceVariants = null) {
  const f = {};
  if (PLATFORMS.includes(query.platform)) f.platform = query.platform;
  if (/^[0-9A-Za-z.+-]{1,80}$/.test(query.version ?? "")) f.version = query.version;
  if (/^([A-Z]{2}|unknown)$/.test(query.country ?? "")) f.country = query.country;
  const days = Number(query.active_days);
  if (Number.isInteger(days) && days >= 1 && days <= 400) f.active_days = days;
  if (/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(query.account ?? "")) f.account = query.account;
  if (query.signed_in === "true" || query.signed_in === "false") f.signed_in = query.signed_in === "true";
  const search = String(query.search ?? "").trim().toLowerCase();
  if (/^[0-9a-f-]{1,36}$/.test(search)) f.search = search;
  if (deviceVariants && deviceVariants.length) f.devices = deviceVariants.slice(0, 50);
  return f;
}

export function hasInstallationFilter(query) {
  return INSTALLATION_KEYS.some((k) => query[k] !== undefined && query[k] !== "");
}

/// Encodes device variants ([[manufacturer, model], ...]) for a URL.
export function encodeDevices(variants) {
  return JSON.stringify(variants.map((v) => [v.manufacturer ?? null, v.model ?? null]));
}

export function decodeDevices(value) {
  try {
    const parsed = JSON.parse(value);
    if (
      Array.isArray(parsed) && parsed.length >= 1 && parsed.length <= 50 &&
      parsed.every((p) => Array.isArray(p) && p.length === 2 && p.every((x) => x === null || (typeof x === "string" && x.length <= 120)))
    ) return parsed;
  } catch {
    // fall through
  }
  return null;
}

export function errorFilter(query) {
  const f = {};
  if (PLATFORMS.includes(query.platform)) f.platform = query.platform;
  if (/^[0-9A-Za-z.+-]{1,80}$/.test(query.version ?? "")) f.version = query.version;
  if (/^[0-9a-f]{12}$/.test(query.issue ?? "")) f.fingerprint = query.issue;
  if (query.fatal === "true") f.fatal = true;
  return f;
}

export function pick(value, allowed, fallback) {
  const v = typeof fallback === "number" && /^\d+$/.test(String(value)) ? Number(value) : value;
  return allowed.includes(v) ? v : fallback;
}

/// Sum of a numeric field, or null when any part is unknown.
export function total(rows, field) {
  if (!Array.isArray(rows)) return null;
  return rows.reduce((sum, r) => sum + (Number(r[field]) || 0), 0);
}
