// Small pieces shared by several views.

import { h } from "../dom.js";
import { ago, country, DASH, shortId } from "../format.js";
import { href } from "../router.js";
import { encodeDevices } from "../model.js";
import { pill } from "../components/ui.js";

export function installationLink(id) {
  return id ? h("a", { href: href("installations", {}, [id]), class: "mono", title: id }, shortId(id)) : DASH;
}

export function accountCell(row) {
  if (!row.user_id) return h("span", { class: "muted" }, "Signed out");
  const name = row.display_name || row.email || shortId(row.user_id);
  return h("a", { href: href("accounts", { account: row.user_id }), title: row.email ?? row.user_id }, name);
}

const CONFIDENCE = {
  exact: "Model identified from its model code",
  family: "Device family identified; the exact model code is kept in brackets",
  reported: "Shown as reported by the device",
  platform: "No model is reported on this platform; the label is the platform",
  unknown: "Nothing about the device was reported",
};

/// A device label with the raw reported values on hover. Never invents a
/// model: the label comes from orvix-admin's normalization.
export function deviceCell(device) {
  if (!device) return DASH;
  const raw = device.raw ? [device.raw.manufacturer, device.raw.model].filter(Boolean).join(" ") : "";
  const title = `${CONFIDENCE[device.confidence] ?? ""}${raw ? `. Reported: ${raw}` : ""}${device.raw?.device_type ? ` (${device.raw.device_type})` : ""}`;
  return h("span", { title, class: device.confidence === "unknown" ? "muted" : null }, device.label);
}

export function versionCell(version, build = null) {
  if (!version) return h("span", { class: "muted", title: "The app did not report a version" }, "Unknown");
  return h("span", { class: "mono" }, version, build ? h("span", { class: "muted" }, ` (${build})`) : null);
}

export function countryCell(code) {
  return h("span", { title: code ? `${code}: approximate network country (VPNs and proxies move it)` : "Not reported" }, country(code));
}

export function seen(iso, now) {
  return h("span", { title: iso ?? "" }, ago(iso, now));
}

export function tvPill(isTv) {
  return isTv ? pill("TV", "neutral", "The app reported a TV (leanback) device") : null;
}

/// Link to the installations explorer showing one device group.
export function deviceHref(device, extra = {}) {
  const platforms = Object.keys(device.platforms ?? {});
  const query = { ...extra, dlabel: device.label };
  if (platforms.length === 1) query.platform = platforms[0];
  const variants = (device.variants ?? []).filter((v) => v.manufacturer || v.model);
  if (variants.length) query.devices = encodeDevices(variants);
  return href("installations", query);
}

export function windowLabel(days) {
  return days === "all" || days === null ? "all time" : days === 1 ? "last 24 hours" : `last ${days} days`;
}
