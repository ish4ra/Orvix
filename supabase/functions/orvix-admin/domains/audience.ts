// Who is active: platforms, countries, devices and locales of installations
// active in a window, from orvix_cc_population. Platform is the Orvix build
// that reported (the TV APK reports "Android TV" whatever the hardware); a
// release existing for a platform says nothing about use, so only telemetry
// is used here.
//
// The database groups by raw values (each installation is in exactly one
// group), so merging groups that share a display label is an exact sum.

import { describeDevice, type DeviceConfidence, manufacturerName } from "../core/devices.ts";
import { type Section } from "../core/section.ts";
import type { Freshness } from "../core/time.ts";
import type { DbPopulation } from "../data/rpc_types.ts";
import { applyFreshness } from "./telemetry.ts";

export type Share = { installations: number; share: number };

export type DeviceGroup = Share & {
  label: string;
  confidence: DeviceConfidence;
  platforms: Record<string, number>;
  form_factor: string | null;
  /// Exact raw (manufacturer, model) pairs, usable as an installations filter.
  variants: { manufacturer: string | null; model: string | null; device_type: string | null; installations: number }[];
};

export type Audience = {
  window_days: number | null;
  from: string | null;
  installations: number;
  signed_in_installations: number;
  platforms: (Share & { platform: string; tv_flag: number })[];
  countries: (Share & { country: string | null })[];
  devices: DeviceGroup[];
  manufacturers: (Share & { manufacturer: string | null })[];
  form_factors: (Share & { form_factor: string | null })[];
  locales: (Share & { locale: string | null })[];
  quality: DbPopulation["quality"];
};

const share = (n: number, total: number) => (total > 0 ? n / total : 0);

function sortShares<T extends Share>(rows: T[], key: (row: T) => string): T[] {
  return rows.sort((a, b) => b.installations - a.installations || key(a).localeCompare(key(b)));
}

export function groupDevices(rows: DbPopulation["by_device"], total: number): DeviceGroup[] {
  const groups = new Map<string, DeviceGroup>();
  for (const row of rows) {
    const device = describeDevice({
      platform: row.platform,
      manufacturer: row.manufacturer,
      model: row.model,
      device_type: row.device_type,
    });
    let group = groups.get(device.label);
    if (!group) {
      group = {
        label: device.label,
        confidence: device.confidence,
        installations: 0,
        share: 0,
        platforms: {},
        form_factor: device.form_factor,
        variants: [],
      };
      groups.set(device.label, group);
    }
    group.installations += row.installations;
    group.platforms[row.platform] = (group.platforms[row.platform] ?? 0) + row.installations;
    if (group.form_factor !== device.form_factor) group.form_factor = group.form_factor ?? device.form_factor;
    group.variants.push({
      manufacturer: row.manufacturer,
      model: row.model,
      device_type: row.device_type,
      installations: row.installations,
    });
  }
  for (const group of groups.values()) group.share = share(group.installations, total);
  return sortShares([...groups.values()], (g) => g.label);
}

function tally<K extends string | null>(
  rows: { installations: number }[],
  key: (row: never) => K,
  total: number,
): { key: K; installations: number; share: number }[] {
  const counts = new Map<K, number>();
  for (const row of rows) counts.set(key(row as never), (counts.get(key(row as never)) ?? 0) + row.installations);
  return [...counts.entries()]
    .map(([k, n]) => ({ key: k, installations: n, share: share(n, total) }))
    .sort((a, b) => b.installations - a.installations || String(a.key ?? "~").localeCompare(String(b.key ?? "~")));
}

export function buildAudience(source: Section<DbPopulation>, fresh: Freshness): Section<Audience> {
  if (source.status === "unavailable" || !source.data) return source as unknown as Section<Audience>;
  const p = source.data;
  const total = p.installations;
  const data: Audience = {
    window_days: p.window_days,
    from: p.from,
    installations: total,
    signed_in_installations: p.signed_in_installations,
    platforms: sortShares(
      p.by_platform.map((r) => ({ platform: r.platform, tv_flag: r.tv_flag, installations: r.installations, share: share(r.installations, total) })),
      (r) => r.platform,
    ),
    countries: p.by_country.map((r) => ({ country: r.country, installations: r.installations, share: share(r.installations, total) })),
    devices: groupDevices(p.by_device, total),
    manufacturers: tally(p.by_device, (r: DbPopulation["by_device"][number]) => manufacturerName(r.manufacturer), total)
      .map(({ key, ...rest }) => ({ manufacturer: key, ...rest })),
    form_factors: tally(p.by_device, (r: DbPopulation["by_device"][number]) => describeDevice({ device_type: r.device_type }).form_factor, total)
      .map(({ key, ...rest }) => ({ form_factor: key, ...rest })),
    locales: p.by_locale.map((r) => ({ locale: r.locale, installations: r.installations, share: share(r.installations, total) })),
    quality: p.quality,
  };
  return p.window_days === null ? { ...source, data } : applyFreshness({ ...source, data }, fresh);
}
