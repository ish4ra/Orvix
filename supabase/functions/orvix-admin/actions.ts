// The Control Center API: one action per view. Each action loads only what
// its view needs, in parallel, and returns independent sections so one
// failing source never blanks the whole page or turns into zeros.
//
// Response (contract 2):
//   { contract, action, generated_at, telemetry: Freshness, sections: { id: Section } }

import { type Section } from "./core/section.ts";
import type { Freshness } from "./core/time.ts";
import type { CachedGithubResult } from "./data/github.ts";
import type {
  DbAccountLinks,
  DbActivity,
  DbErrorRow,
  DbErrors,
  DbEvents,
  DbHealth,
  DbInstallationDetail,
  DbInstallationPage,
  DbLive,
  DbPopulation,
  DbVersions,
} from "./data/rpc_types.ts";
import { RequestContext } from "./data/store.ts";
import { buildAccounts } from "./domains/accounts.ts";
import { buildActivity } from "./domains/activity.ts";
import { buildAdoption } from "./domains/adoption.ts";
import { buildAudience } from "./domains/audience.ts";
import { buildHealth } from "./domains/health.ts";
import { buildInstallationDetail, buildInstallationPage } from "./domains/installations.ts";
import { buildLive } from "./domains/live.ts";
import { buildDownloads, type Downloads } from "./domains/releases.ts";
import { buildReliability } from "./domains/reliability.ts";
import { applyFreshness, telemetryFreshness } from "./domains/telemetry.ts";
import { type ErrorFilter, type InstallationFilter, paramsObject, parse } from "./http/params.ts";

export const CONTRACT = 2;
const LIVE_LIMIT = 300;

export type ActionResponse = {
  contract: number;
  action: string;
  generated_at: string;
  telemetry: Freshness;
  sections: Record<string, Section<unknown>>;
};

/// Everything an action needs besides parameters.
export class Loaders {
  private githubPromise: Promise<{ raw: CachedGithubResult; section: Section<Downloads> }> | null = null;

  constructor(readonly ctx: RequestContext, private readonly loadGithub: () => Promise<CachedGithubResult>) {}

  health = () => this.ctx.rpc<DbHealth>("orvix_cc_health");
  activityRaw = () => this.ctx.rpc<DbActivity>("orvix_cc_activity");
  population = (days: number | null) => this.ctx.rpc<DbPopulation>("orvix_cc_population", { p_days: days });
  versions = () => this.ctx.rpc<DbVersions>("orvix_cc_versions");
  live = () => this.ctx.rpc<DbLive>("orvix_cc_live", { p_limit: LIVE_LIMIT });
  links = () => this.ctx.rpc<DbAccountLinks>("orvix_cc_account_links");
  events = (days: number) => this.ctx.rpc<DbEvents>("orvix_cc_events", { p_days: days });
  errors = (days: number, filter: ErrorFilter, limit: number) =>
    this.ctx.rpc<DbErrors>("orvix_cc_errors", { p_days: days, p_filter: filter, p_limit: limit });
  error = (id: number) => this.ctx.rpc<DbErrorRow | null>("orvix_cc_error", { p_id: id }, true);
  installations = (filter: InstallationFilter, sort: string, limit: number, offset: number) =>
    this.ctx.rpc<DbInstallationPage>("orvix_cc_installations", {
      p_filter: filter,
      p_sort: sort,
      p_limit: limit,
      p_offset: offset,
    });
  installation = (id: string) =>
    this.ctx.rpc<DbInstallationDetail | null>("orvix_cc_installation", { p_installation_id: id }, true);
  users = () => this.ctx.users();

  github() {
    this.githubPromise ??= (async () => {
      const started = Date.now();
      let raw: CachedGithubResult;
      try {
        raw = await this.loadGithub();
      } catch {
        raw = {
          ok: false,
          releases: [],
          fetched_at: this.ctx.nowIso,
          pages: 0,
          truncated: false,
          error: { code: "network", message: "GitHub could not be read", http_status: null, rate_limit_reset_at: null },
          source: "live",
          last_error: null,
        };
      }
      const section = buildDownloads(raw);
      this.ctx.timings.push({
        source: "github:releases",
        ms: Date.now() - started,
        status: section.status === "unavailable" ? "failed" : "ok",
        issue: section.issues[0] ?? null,
      });
      return { raw, section };
    })();
    return this.githubPromise;
  }
}

type Built = Record<string, Section<unknown>>;
type Json = Record<string, unknown>;
/// Parameters are validated before any data is read.
type Action<P> = { parse: (params: Json) => P; run: (l: Loaders, p: P, fresh: Freshness) => Promise<Built> };
const define = <P>(action: Action<P>) => action as unknown as Action<unknown>;

const ACTIONS: Record<string, Action<unknown>> = {
  overview: define({
    parse: parse.none,
    async run(l, _p, fresh) {
      const [activity, population, versions, github, errors, users, links] = await Promise.all([
        l.activityRaw(), l.population(30), l.versions(), l.github(), l.errors(7, {}, 10), l.users(), l.links(),
      ]);
      const now = l.ctx.now;
      return {
        activity: buildActivity(activity, fresh),
        audience: buildAudience(population, fresh),
        adoption: applyFreshness(buildAdoption(population, versions, github.section, now), fresh),
        downloads: github.section,
        reliability: buildReliability(errors, now),
        accounts: buildAccounts(users, links, now),
      };
    },
  }),

  live: define({
    parse: parse.none,
    async run(l, _p, fresh) {
      const [live, users, activity] = await Promise.all([l.live(), l.users(), l.activityRaw()]);
      return { live: buildLive(live, users, fresh, l.ctx.now), activity: buildActivity(activity, fresh) };
    },
  }),

  audience: define({
    parse: parse.audience,
    async run(l, { days }, fresh) {
      const population = await l.population(days === "all" ? null : days);
      return { audience: buildAudience(population, fresh) };
    },
  }),

  versions: define({
    parse: parse.none,
    async run(l, _p, fresh) {
      const [population, versions, github] = await Promise.all([l.population(30), l.versions(), l.github()]);
      return { adoption: applyFreshness(buildAdoption(population, versions, github.section, l.ctx.now), fresh) };
    },
  }),

  releases: define({
    parse: parse.none,
    async run(l, _p) {
      return { downloads: (await l.github()).section };
    },
  }),

  usage: define({
    parse: parse.usage,
    async run(l, { days }, fresh) {
      const [activity, events] = await Promise.all([l.activityRaw(), l.events(days)]);
      return { activity: buildActivity(activity, fresh), events: applyFreshness(events, fresh) };
    },
  }),

  reliability: define({
    parse: parse.reliability,
    async run(l, { days, filter }) {
      return { reliability: buildReliability(await l.errors(days, filter, 200), l.ctx.now) };
    },
  }),

  error: define({
    parse: parse.error,
    async run(l, { id }) {
      const error = await l.error(id);
      if (error.status === "unavailable") return { error };
      return { error: { ...error, data: error.data ? { found: true, ...error.data } : { found: false } } };
    },
  }),

  installations: define({
    parse: parse.installations,
    async run(l, p) {
      const [page, users] = await Promise.all([l.installations(p.filter, p.sort, p.limit, p.offset), l.users()]);
      return { installations: buildInstallationPage(page, users) };
    },
  }),

  installation: define({
    parse: parse.installation,
    async run(l, { id }) {
      const [detail, users] = await Promise.all([l.installation(id), l.users()]);
      return { installation: buildInstallationDetail(detail, users) };
    },
  }),

  accounts: define({
    parse: parse.none,
    async run(l, _p) {
      const [users, links] = await Promise.all([l.users(), l.links()]);
      return { accounts: buildAccounts(users, links, l.ctx.now) };
    },
  }),

  /// Runs every source once so each check reports its own status and time.
  health: define({
    parse: parse.none,
    async run(l, _p, fresh) {
      const now = l.ctx.now;
      const [activity, population, versions, live, events, errors, links, users, page, github] = await Promise.all([
        l.activityRaw(), l.population(30), l.versions(), l.live(), l.events(30), l.errors(30, {}, 1),
        l.links(), l.users(), l.installations({}, "last_seen", 1, 0), l.github(),
      ]);
      const health = await l.health();
      const activitySection = buildActivity(activity, fresh);
      const checks = [
        { id: "health", label: "Telemetry freshness and schema", section: health },
        { id: "activity", label: "Activity counts and daily series", section: activity },
        { id: "population", label: "Active installations (30 days)", section: population },
        { id: "versions", label: "Version sessions and adoption", section: versions },
        { id: "live", label: "Live sessions", section: live },
        { id: "installations", label: "Installations explorer", section: page },
        { id: "events", label: "Events (30 days)", section: events },
        { id: "errors", label: "Errors (30 days)", section: errors },
        { id: "account_links", label: "Account links", section: links },
        { id: "users", label: "Supabase Auth accounts", section: users },
        { id: "github", label: "GitHub releases", section: github.section, source: "github:releases" },
      ];
      return {
        health: buildHealth({
          now,
          health,
          telemetry: fresh,
          timings: l.ctx.timings,
          sections: checks,
          github: github.raw,
          githubStatus: github.section.status,
          population,
          activity: activitySection,
        }),
      };
    },
  }),
};

export const ACTION_NAMES = Object.keys(ACTIONS);

export class UnknownActionError extends Error {}

export async function runAction(
  action: string,
  rawParams: unknown,
  loaders: Loaders,
): Promise<ActionResponse> {
  const handler = Object.hasOwn(ACTIONS, action) ? ACTIONS[action] : undefined;
  if (!handler) throw new UnknownActionError(action);
  const params = handler.parse(paramsObject(rawParams));
  const fresh = telemetryFreshness(await loaders.health(), loaders.ctx.now);
  const sections = await handler.run(loaders, params, fresh);
  return {
    contract: CONTRACT,
    action,
    generated_at: loaders.ctx.nowIso,
    telemetry: fresh,
    sections,
  };
}
