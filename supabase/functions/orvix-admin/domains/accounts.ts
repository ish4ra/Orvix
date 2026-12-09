// Accounts and how they relate to installations.
//
// An account (Supabase Auth user) can be signed in on several installations
// (phone, TV, a reinstall), and an installation can see several accounts
// over time. So one account is not one person and not one device.
//
// The account <-> installation links come from orvix_cc_account_links: every
// pair seen in a session, plus each installation's current link. Names and
// emails come from Supabase Auth.

import { describeDevice } from "../core/devices.ts";
import { combine, type Issue, isUsable, type Section, unavailable } from "../core/section.ts";
import { parseTime } from "../core/time.ts";
import type { AuthUser } from "../data/store.ts";
import type { DbAccountLink, DbAccountLinks } from "../data/rpc_types.ts";

export type Person = { display_name: string | null; email: string | null };

export function displayName(user: AuthUser | undefined): string | null {
  if (!user) return null;
  const meta = user.user_metadata ?? {};
  for (const key of ["display_name", "full_name", "name"]) {
    const value = meta[key];
    if (typeof value === "string" && value.trim()) return value.trim();
  }
  return typeof user.email === "string" ? user.email.split("@")[0] : null;
}

/// id -> name/email; empty when the user list is unavailable.
export function directory(users: Section<{ users: AuthUser[] }>): Map<string, Person> {
  const map = new Map<string, Person>();
  if (!isUsable(users)) return map;
  for (const user of users.data.users) {
    map.set(user.id, { display_name: displayName(user), email: user.email ?? null });
  }
  return map;
}

export type AccountInstallation = {
  installation_id: string;
  platform: string | null;
  device: string;
  app_version: string | null;
  os_version: string | null;
  country: string | null;
  is_tv: boolean | null;
  signed_in_first_at: string;
  signed_in_last_at: string;
  installation_last_seen_at: string | null;
  sessions: number;
  sessions_30d: number;
  currently_linked: boolean;
};

export type AccountRow = {
  id: string;
  display_name: string | null;
  email: string | null;
  in_auth: boolean;
  created_at: string | null;
  last_sign_in_at: string | null;
  email_confirmed_at: string | null;
  /// Null when link data is unavailable (never shown as 0).
  installations_ever: number | null;
  installations_current: number | null;
  installations_active_30d: number | null;
  last_active_at: string | null;
  latest: AccountInstallation | null;
  installations: AccountInstallation[] | null;
};

export type Accounts = {
  registered: number | null;
  with_telemetry: number | null;
  active_30d: number | null;
  links_total: number | null;
  accounts: AccountRow[];
};

function toInstallation(link: DbAccountLink): AccountInstallation {
  return {
    installation_id: link.installation_id,
    platform: link.platform,
    device: describeDevice({
      platform: link.platform,
      manufacturer: link.device_manufacturer,
      model: link.device_model,
      device_type: link.device_type,
    }).label,
    app_version: link.app_version,
    os_version: link.os_version,
    country: link.country,
    is_tv: link.is_tv,
    signed_in_first_at: link.signed_in_first_at,
    signed_in_last_at: link.signed_in_last_at,
    installation_last_seen_at: link.installation_last_seen_at,
    sessions: link.sessions,
    sessions_30d: link.sessions_30d,
    currently_linked: link.currently_linked,
  };
}

export function buildAccounts(
  users: Section<{ users: AuthUser[]; truncated: boolean }>,
  links: Section<DbAccountLinks>,
  now: number,
): Section<Accounts> {
  if (!isUsable(users) && !isUsable(links)) {
    return unavailable([...users.sources, ...links.sources], [...users.issues, ...links.issues]);
  }
  const d30 = now - 30 * 86400000;
  const byUser = new Map<string, AccountInstallation[]>();
  if (isUsable(links)) {
    for (const link of links.data.links) {
      const list = byUser.get(link.user_id) ?? [];
      list.push(toInstallation(link));
      byUser.set(link.user_id, list);
    }
  }
  const authUsers = isUsable(users) ? users.data.users : [];
  const ids = new Set<string>([...authUsers.map((u) => u.id), ...byUser.keys()]);
  const userById = new Map(authUsers.map((u) => [u.id, u]));

  const accounts: AccountRow[] = [...ids].map((id) => {
    const user = userById.get(id);
    const installs = isUsable(links)
      ? (byUser.get(id) ?? []).sort((a, b) => b.signed_in_last_at.localeCompare(a.signed_in_last_at))
      : null;
    return {
      id,
      display_name: displayName(user),
      email: user?.email ?? null,
      in_auth: !!user,
      created_at: user?.created_at ?? null,
      last_sign_in_at: user?.last_sign_in_at ?? null,
      email_confirmed_at: user?.email_confirmed_at ?? null,
      installations_ever: installs ? installs.length : null,
      installations_current: installs ? installs.filter((i) => i.currently_linked).length : null,
      installations_active_30d: installs
        ? installs.filter((i) => (parseTime(i.signed_in_last_at) ?? 0) >= d30).length
        : null,
      last_active_at: installs?.[0]?.signed_in_last_at ?? null,
      latest: installs?.[0] ?? null,
      installations: installs,
    };
  }).sort((a, b) =>
    (b.last_active_at ?? "").localeCompare(a.last_active_at ?? "") ||
    (b.created_at ?? "").localeCompare(a.created_at ?? "") || a.id.localeCompare(b.id)
  );

  const extra: Issue[] = [];
  if (isUsable(users) && users.data.truncated) {
    extra.push({ code: "truncated", severity: "warning", message: "Only the first 10,000 accounts were read." });
  }
  if (isUsable(links) && links.data.truncated) {
    extra.push({ code: "truncated", severity: "warning", message: `Only the 5,000 most recent of ${links.data.total_links} account-installation links were read.` });
  }
  const orphaned = accounts.filter((a) => !a.in_auth).length;
  if (isUsable(users) && orphaned) {
    extra.push({ code: "unknown_accounts", severity: "info", message: `${orphaned} account id(s) in telemetry are not in Supabase Auth.` });
  }

  return combine({
    registered: isUsable(users) ? authUsers.length : null,
    with_telemetry: isUsable(links) ? byUser.size : null,
    active_30d: isUsable(links) ? accounts.filter((a) => (parseTime(a.last_active_at) ?? 0) >= d30).length : null,
    links_total: isUsable(links) ? links.data.total_links : null,
    accounts,
  }, [users, links], extra);
}
