// Validates request parameters before anything reaches the database. Only
// listed keys and values pass; anything else is a 400, so a typo never turns
// into a silently unfiltered (and misleading) result.

export class ParamError extends Error {}

type Json = Record<string, unknown>;

const PLATFORMS = ["Android Mobile", "Android TV", "Windows", "macOS", "iOS", "Linux", "Unknown"];
const uuidRe = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const versionRe = /^[0-9A-Za-z.+-]{1,80}$/;

function obj(value: unknown, name: string): Json {
  if (value === undefined || value === null) return {};
  if (typeof value !== "object" || Array.isArray(value)) throw new ParamError(`${name} must be an object`);
  return value as Json;
}

function only(value: Json, keys: string[], name: string) {
  for (const key of Object.keys(value)) {
    if (!keys.includes(key)) throw new ParamError(`unknown ${name} key: ${key}`);
  }
}

function oneOf<T>(value: unknown, allowed: readonly T[], fallback: T, name: string): T {
  if (value === undefined) return fallback;
  if (!allowed.includes(value as T)) throw new ParamError(`${name} must be one of ${allowed.join(", ")}`);
  return value as T;
}

function int(value: unknown, min: number, max: number, fallback: number, name: string): number {
  if (value === undefined) return fallback;
  if (!Number.isInteger(value) || (value as number) < min || (value as number) > max) {
    throw new ParamError(`${name} must be an integer from ${min} to ${max}`);
  }
  return value as number;
}

export type InstallationFilter = {
  platform?: string;
  version?: string;
  country?: string;
  active_days?: number;
  account?: string;
  signed_in?: boolean;
  devices?: [string | null, string | null][];
  search?: string;
};

export function installationFilter(value: unknown): InstallationFilter {
  const f = obj(value, "filter");
  only(f, ["platform", "version", "country", "active_days", "account", "signed_in", "devices", "search"], "filter");
  const out: InstallationFilter = {};
  if (f.platform !== undefined) out.platform = oneOf(f.platform, PLATFORMS, "", "filter.platform");
  if (f.version !== undefined) {
    if (typeof f.version !== "string" || !versionRe.test(f.version)) throw new ParamError("filter.version is invalid");
    out.version = f.version;
  }
  if (f.country !== undefined) {
    if (typeof f.country !== "string" || !/^([A-Z]{2}|unknown)$/.test(f.country)) throw new ParamError("filter.country is invalid");
    out.country = f.country;
  }
  if (f.active_days !== undefined) out.active_days = int(f.active_days, 1, 400, 30, "filter.active_days");
  if (f.account !== undefined) {
    if (typeof f.account !== "string" || !uuidRe.test(f.account)) throw new ParamError("filter.account must be a uuid");
    out.account = f.account;
  }
  if (f.signed_in !== undefined) {
    if (typeof f.signed_in !== "boolean") throw new ParamError("filter.signed_in must be a boolean");
    out.signed_in = f.signed_in;
  }
  if (f.devices !== undefined) {
    const valid = Array.isArray(f.devices) && f.devices.length >= 1 && f.devices.length <= 50 &&
      f.devices.every((pair) =>
        Array.isArray(pair) && pair.length === 2 &&
        pair.every((v) => v === null || (typeof v === "string" && v.length <= 120))
      );
    if (!valid) throw new ParamError("filter.devices must be 1 to 50 [manufacturer, model] pairs");
    out.devices = f.devices as [string | null, string | null][];
  }
  if (f.search !== undefined) {
    if (typeof f.search !== "string" || !/^[0-9a-f-]{0,36}$/i.test(f.search)) throw new ParamError("filter.search must be part of an installation id");
    if (f.search) out.search = f.search.toLowerCase();
  }
  return out;
}

export type ErrorFilter = { platform?: string; version?: string; fingerprint?: string; fatal?: boolean };

export function errorFilter(value: unknown): ErrorFilter {
  const f = obj(value, "filter");
  only(f, ["platform", "version", "fingerprint", "fatal"], "filter");
  const out: ErrorFilter = {};
  if (f.platform !== undefined) out.platform = oneOf(f.platform, PLATFORMS, "", "filter.platform");
  if (f.version !== undefined) {
    if (typeof f.version !== "string" || !versionRe.test(f.version)) throw new ParamError("filter.version is invalid");
    out.version = f.version;
  }
  if (f.fingerprint !== undefined) {
    if (typeof f.fingerprint !== "string" || !/^[0-9a-f]{12}$/.test(f.fingerprint)) throw new ParamError("filter.fingerprint is invalid");
    out.fingerprint = f.fingerprint;
  }
  if (f.fatal !== undefined) {
    if (typeof f.fatal !== "boolean") throw new ParamError("filter.fatal must be a boolean");
    out.fatal = f.fatal;
  }
  return out;
}

export const AUDIENCE_DAYS = [1, 7, 30, 90, "all"] as const;
export const EVENT_DAYS = [7, 30, 90] as const;
export const ERROR_DAYS = [1, 7, 30, 90] as const;

export const parse = {
  none(params: Json) {
    only(params, [], "params");
    return {};
  },
  audience(params: Json) {
    only(params, ["days"], "params");
    return { days: oneOf(params.days, AUDIENCE_DAYS, 30, "days") };
  },
  usage(params: Json) {
    only(params, ["days"], "params");
    return { days: oneOf(params.days, EVENT_DAYS, 30, "days") };
  },
  reliability(params: Json) {
    only(params, ["days", "filter"], "params");
    return { days: oneOf(params.days, ERROR_DAYS, 30, "days"), filter: errorFilter(params.filter) };
  },
  error(params: Json) {
    only(params, ["id"], "params");
    if (params.id === undefined) throw new ParamError("id is required");
    return { id: int(params.id, 1, Number.MAX_SAFE_INTEGER, 1, "id") };
  },
  installations(params: Json) {
    only(params, ["filter", "sort", "limit", "offset"], "params");
    return {
      filter: installationFilter(params.filter),
      sort: oneOf(params.sort, ["last_seen", "first_seen"] as const, "last_seen", "sort"),
      limit: int(params.limit, 1, 100, 50, "limit"),
      offset: int(params.offset, 0, 100000, 0, "offset"),
    };
  },
  installation(params: Json) {
    only(params, ["id"], "params");
    if (typeof params.id !== "string" || !uuidRe.test(params.id)) throw new ParamError("id must be an installation uuid");
    return { id: params.id.toLowerCase() };
  },
};

export function paramsObject(value: unknown): Json {
  return obj(value, "params");
}
