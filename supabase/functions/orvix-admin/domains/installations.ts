// Installations explorer and the per-installation drill-down.
//
// Filters are applied in the database (orvix_cc_installations), so pages
// and totals are exact; nothing is filtered in the browser.

import { describeDevice, type Device } from "../core/devices.ts";
import { combine, isUsable, type Section } from "../core/section.ts";
import type { DbInstallation, DbInstallationDetail, DbInstallationPage } from "../data/rpc_types.ts";
import type { AuthUser } from "../data/store.ts";
import { directory } from "./accounts.ts";

export type InstallationRow = DbInstallation & { device: Device; display_name: string | null; email: string | null };

export type InstallationPage = Omit<DbInstallationPage, "rows"> & { rows: InstallationRow[] };

function decorate(row: DbInstallation, people: ReturnType<typeof directory>): InstallationRow {
  const person = row.user_id ? people.get(row.user_id) : undefined;
  return {
    ...row,
    device: describeDevice({ platform: row.platform, manufacturer: row.device_manufacturer, model: row.device_model, device_type: row.device_type }),
    display_name: person?.display_name ?? null,
    email: person?.email ?? null,
  };
}

export function buildInstallationPage(
  page: Section<DbInstallationPage>,
  users: Section<{ users: AuthUser[] }>,
): Section<InstallationPage> {
  if (!isUsable(page)) return page as unknown as Section<InstallationPage>;
  const people = directory(users);
  const rows = page.data.rows.map((row) => decorate(row, people));
  const parts: Section<unknown>[] = rows.some((r) => r.user_id) ? [page, users] : [page];
  return combine({ ...page.data, rows }, parts);
}

export type InstallationDetail =
  & Omit<DbInstallationDetail, "installation" | "accounts">
  & {
    installation: InstallationRow;
    accounts: (DbInstallationDetail["accounts"][number] & { display_name: string | null; email: string | null })[];
  };

export type InstallationLookup = { found: false } | ({ found: true } & InstallationDetail);

export function buildInstallationDetail(
  detail: Section<DbInstallationDetail | null>,
  users: Section<{ users: AuthUser[] }>,
): Section<InstallationLookup> {
  if (detail.status === "unavailable") return detail as unknown as Section<InstallationLookup>;
  if (!detail.data) return { ...detail, data: { found: false } };
  const people = directory(users);
  const d = detail.data;
  const lookup: InstallationLookup = {
    found: true,
    ...d,
    installation: decorate(d.installation, people),
    accounts: d.accounts.map((a) => ({
      ...a,
      display_name: people.get(a.user_id)?.display_name ?? null,
      email: people.get(a.user_id)?.email ?? null,
    })),
  };
  return combine(lookup, d.accounts.length ? [detail, users] : [detail]);
}
