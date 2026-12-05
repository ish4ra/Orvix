# Orvix Control Center — architecture (V2)

The Control Center is the owner-only analytics console for Orvix. It answers
"how many installations use Orvix, on what, running which version, and is it
working" from the app's own telemetry, and shows GitHub release downloads
next to it, clearly labelled as downloads, not users.

This document describes V2: what changed from V1 and why, how data flows,
what every number means, and how to test and extend it. The V1 → V2 parity
checklist is in [`PARITY.md`](PARITY.md); the V1 backup and restore
procedure is in [`V1_BACKUP.md`](V1_BACKUP.md).

## At a glance

```
 Orvix app (all platforms)
   │  POST telemetry (start, heartbeat every 60 s, end, events, errors)
   ▼
 orvix-telemetry Edge Function ── redacts, validates, stamps server time
   │  service role
   ▼
 orvix_analytics_{installations,sessions,events,errors}   (PostgreSQL)
   ▲
   │  orvix_cc_* read-only aggregate functions (service_role only)
   │
 orvix-admin Edge Function  ◄──── GitHub REST API (releases, cached 10 min)
   │  1. verify the caller's access token belongs to the owner (else 403)
   │  2. validate the action's parameters (else 400)
   │  3. load the action's sources in parallel; each becomes a section
   ▼
 POST {action, params} → {contract: 2, action, generated_at, telemetry, sections}
   ▲
   │  Bearer <owner access token> + publishable key
   │
 Control Center page (static, GitHub Pages: isharalakshan.xyz/orvix/console/)
   source: control-center/web/ in this repository
```

| Piece | Location |
|---|---|
| Aggregate SQL | `supabase/migrations/20261203120000_control_center_v2_analytics.sql` |
| SQL tests and fixture | `supabase/tests/control_center/` |
| Edge Function | `supabase/functions/orvix-admin/` |
| Page | `control-center/web/` (published to `ish4ra.github.io` at `orvix/console/`) |
| Page tests | `control-center/web_test.ts`, `control-center/logic_test.js`, `control-center/e2e/` |
| Telemetry ingest (unchanged) | `supabase/functions/orvix-telemetry/` |

## V1 and why it was replaced

V1 (`control-center-v1-backup-2026-12-03`, see `V1_BACKUP.md`) was one
action, `{"action":"dashboard"}`, returning one large payload that one
`render()` function drew onto one long page.

Problems that V2 fixes:

1. **Row caps and wrong counts.** V1 paged up to 20,000 installations and
   50,000 sessions into the Edge Function and counted them in TypeScript.
   Past the cap, numbers were truncated; it took dozens of sequential
   requests; every page load paid for every metric.
2. **Definitions spread across code.** Platform normalization, version
   parsing and windows lived in several TypeScript modules and the page.
   A metric's meaning had to be reverse-engineered.
3. **One failure blanked or zeroed a lot.** Partial failures were reported
   per field, but the page treated many as empty data.
4. **Not explorable.** No drill-down from a number to the installations
   behind it, no filters, no detail view, no error detail.
5. **Day boundaries.** Daily active counts missed sessions that started the
   day before and ran past midnight.
6. **"Devices".** Some labels called installations "devices" or "unique
   devices". An installation is a random ID per app install; one person can
   have several, and a reinstall creates a new one.

## V2 design decisions

| Decision | Why |
|---|---|
| Aggregate in PostgreSQL (`orvix_cc_*` functions) | Exact counts with no row caps; one query per source; definitions live in one place and are tested with SQL against a hand-computed fixture. |
| One request clock (`p_now`) passed to every function | Every section of one answer agrees on "now"; tests are deterministic. |
| Per-view actions instead of one payload | A view loads only what it shows. Overview reads 7 sources; the installation detail reads 2. |
| Sections with explicit status | Each source fails on its own. The page shows "Unavailable", "Partial" or "Stale" in place, never a zero. |
| Device names normalized in the Edge Function, raw values kept | Marketing names only where the model code is unambiguous; everything else is shown as reported. Raw values travel with the label. |
| Static page, same-origin ES modules, no build step | No toolchain to maintain, a strict CSP, nothing loaded from a CDN. |
| Hash routes hold all view state | Every filtered view is a link; Back works; the page has no hidden state. |
| Response contract number | A page and a function from different releases detect each other and say so instead of mis-rendering. |

## Security model

The security boundary is the `orvix-admin` Edge Function, not the page.

- **Owner only.** `index.ts` fixes the owner's Supabase user id. The handler
  (`http/handler.ts`) extracts the bearer token and calls
  `auth.getUser(token)`; anything other than the owner gets `403` before the
  request body is parsed or any data is read. A missing, invalid or expired
  token is also `403`; the function never answers `401` itself.
- **No secret reaches the browser.** The page carries only the publishable
  key (the same public key the app ships), which lets it sign in. The
  function reads the database with the service role key from its own
  environment. `control-center/web_test.ts` fails if a service-role key,
  `sb_secret_` key or JWT appears in the page.
- **The database functions are not an API.** Every `orvix_cc_*` function is
  `security invoker`, `set search_path = ''`, revoked from `public`, `anon`
  and `authenticated`, and granted only to `service_role`
  (`supabase/tests/security` and `control_center_test.sql` check this). They
  are read-only: no table, policy, grant on a table, or data is changed.
- **No public analytics page.** The page holds no data. Without the owner's
  session it shows only the sign-in form, and `orvix/admin/` on the website
  remains a 404 stub. The page is `noindex`, sends no referrer, and every
  response is `Cache-Control: no-store`.
- **Strict page CSP.** `default-src 'none'; script-src 'self'; style-src
  'self'; connect-src` the Supabase project only; `base-uri` and
  `form-action` `'none'`. supabase-js is vendored and pinned with SRI. The
  page never parses HTML from strings (no `innerHTML`); a static test
  enforces it.
- **Parameter whitelisting.** `http/params.ts` accepts only listed keys and
  values for each action; anything else is `400 Invalid parameters`, never a
  silently unfiltered result. The page sanitizes route values the same way
  (`model.js`) so a hand-edited link cannot send an invalid request.
- **Errors do not leak.** Database errors are logged server-side and
  returned as fixed messages ("…could not be read", "Apply migration …").
- **No new identifiers.** V2 adds no columns and collects nothing new. It
  stores no IP addresses and no hardware identifiers. Telemetry redaction in
  `orvix-telemetry` is unchanged. Account emails are shown only to the
  owner, from Supabase Auth.

## API

`POST /functions/v1/orvix-admin` with `Authorization: Bearer <access token>`
and body `{"action": "<name>", "params": {…}}`.

| Action | Params | Sections |
|---|---|---|
| `overview` | none | `activity`, `audience`, `adoption`, `downloads`, `reliability` (7 days), `accounts` |
| `live` | none | `live`, `activity` |
| `audience` | `days`: 1, 7, 30, 90 or `"all"` (default 30) | `audience` |
| `versions` | none | `adoption` |
| `releases` | none | `downloads` |
| `usage` | `days`: 7, 30, 90 (default 30, for events) | `activity`, `events` |
| `reliability` | `days`: 1, 7, 30, 90; `filter`: `platform`, `version`, `fingerprint`, `fatal` | `reliability` |
| `error` | `id` (positive integer) | `error` (`found: false` if missing) |
| `installations` | `filter` (below), `sort`: `last_seen` or `first_seen`, `limit` ≤ 100, `offset` | `installations` |
| `installation` | `id` (uuid) | `installation` (`found: false` if missing) |
| `accounts` | none | `accounts` |
| `health` | none | `health` (every source queried, with timings) |

Installation filter keys: `platform`, `version` (`"unknown"` = none
reported), `country` (ISO code or `"unknown"`), `active_days` (1–400),
`account` (uuid; installations the account was ever signed in on),
`signed_in` (bool; currently linked), `devices` (1–50 exact raw
`[manufacturer, model]` pairs), `search` (installation id prefix).

Responses:

```json
{
  "contract": 2,
  "action": "overview",
  "generated_at": "2026-10-21T12:00:00.000Z",
  "telemetry": { "state": "fresh", "latest_telemetry_at": "…", "age_seconds": 30 },
  "sections": {
    "activity": { "status": "ok", "data": { … }, "issues": [], "sources": ["database:orvix_cc_activity"], "as_of": "…" }
  }
}
```

| HTTP | When |
|---|---|
| 200 | Any answer, including sections that failed (their `status` says so). |
| 302 | `GET` (a browser opening the function URL) → the public Orvix page. |
| 400 | `Unknown action` (also V1's `dashboard`), or `Invalid parameters: …`. |
| 403 | No token, an invalid or expired token, or not the owner (`Not authorized for Orvix Control Center`). |
| 500 | `Control Center data unavailable` (unexpected failure; details only in the function log). |

### Section status

| `status` | Meaning | The page shows |
|---|---|---|
| `ok` | Every source answered. | The data. |
| `partial` | Some sources answered; `issues` say which did not. | The data that exists, a "Partial" badge and the reasons. Missing parts are "Unavailable" or "—". |
| `stale` | The source answered, but no telemetry has arrived for over 6 hours. | The data with a "Stale" badge; zeros read "0 observed, telemetry stale". |
| `unavailable` | The source failed (`data` is null). | "Unavailable" with the reason. Never 0. |

Issue codes include `migration_missing` (names the migration to apply),
`timeout`, `query_failed`, `invalid_argument`, `github_rate_limited`,
`channels_inferred`, `telemetry_stale`, `no_telemetry`, `clock_skew`.

## Time semantics

- Every stored timestamp is set by the server (`orvix-telemetry` or the
  database), never by the client, so a device's wrong clock cannot move
  data.
- One clock per request: the function picks `now` once and passes it to
  every database function as `p_now`.
- **Rolling windows**: "24 hours", "7 days", "30 days" are intervals ending
  at `now`. "Active 24 h" is not "today".
- **Daily series** are the 30 UTC calendar days ending today; today is
  partial and drawn lighter. Times in tables are shown in the viewer's local
  time zone; daily charts say "UTC".
- **Session length** is start to last message (`ended_at` or last
  heartbeat), never negative, capped at 24 hours, never past `now`.
- **Future-dated rows** (beyond `now + 2 min`) are counted separately
  (`future_rows`, "future timestamps") and excluded from session statistics
  and from telemetry freshness.
- **Telemetry freshness**: `fresh` ≤ 10 min since the newest row, `quiet`
  ≤ 6 h, `stale` beyond that, `none` if nothing was ever received, `unknown`
  if the health check failed. Freshness is computed on the server; the page
  shows the server's age, not its own clock's.

## Metric definitions

"Installation" always means one random ID created by one app install. It is
not a person, an account, or a hardware device. A reinstall or cleared app
data creates a new installation; a phone and a TV are two installations.

| Metric | Definition | Source |
|---|---|---|
| All installations | Every installation ever recorded. | `orvix_cc_activity` |
| Active 5 min / 24 h / 7 d / 30 d | Installations whose `last_seen_at` (any telemetry message) is within the rolling window. | `orvix_cc_activity` |
| New 24 h / 7 d / 30 d | Installations first seen within the window. | `orvix_cc_activity` |
| Online now | Foreground, not-ended sessions with a heartbeat in the last 3 minutes (and not more than 2 minutes in the future); counted as sessions and as distinct installations. Heartbeats are every 60 s while the app is on screen. It does not mean "watching". | `orvix_cc_activity`, `orvix_cc_live` |
| Live states (30 min) | `online` as above; `background` = app reported going to the background; `lost` = no heartbeat for 3 min and no end; `ended` = the app sent an end message. | `orvix_cc_live` |
| Signed-in accounts 30 d | Distinct accounts with at least one signed-in session started in 30 days (V1 counted accounts linked to active installations). | `orvix_cc_activity` |
| Sessions (all time / 30 d) | Session rows; 30 d = started in the window, excluding future-dated rows. | `orvix_cc_activity` |
| Average / median / p90 session | Over sessions started in the last 30 days, with the length rule above. | `orvix_cc_activity` |
| Daily active installations | Distinct installations with a session overlapping each UTC day. A session that crosses midnight counts on both days. | `orvix_cc_activity` |
| Sessions started / new installations per day | Per UTC day. | `orvix_cc_activity` |
| Platform, country, version, device, locale breakdowns | Installations active in the window, by the latest values each one reported (one value per installation, so shares add to 100%). | `orvix_cc_population` |
| Platform | The Orvix build that sent the message (`Android Mobile`, `Android TV`, `Windows`, `macOS`, `iOS`, `Linux`); case and punctuation tolerated; anything else is `Unknown` and listed in data quality. A phone running the TV build is Android TV by definition. | `orvix_cc_platform()` |
| Network country | ISO code from the edge network; `XX`/empty = Unknown, included in totals. VPNs and proxies move it. | `orvix_cc_country()` |
| Version | Reported version without a leading `v` and without `+BUILD`; empty = Unknown. | `orvix_cc_version_key()` |
| Version status | Compared with GitHub's latest public stable and beta: latest stable, latest beta, older beta, behind stable, newer than any public release (draft or local build), unknown. | `domains/adoption.ts` |
| Channel | From GitHub: stable, beta (prerelease), draft / private, not a public release. Without GitHub data it is inferred from the version string and marked with `*`. | `domains/adoption.ts` |
| Version reach | Distinct installations that opened at least one session on a version, all time and in 30 days, with platform split. | `orvix_cc_versions` |
| Daily installations by version | Distinct installations with a session on each version per UTC day; an installation that updated that day counts under both. Top 6 versions; the rest fold into "Other versions". | `orvix_cc_versions` |
| Errors | Error reports in the window; issues group errors whose type and message match after IDs, hex strings and numbers are removed (`orvix_cc_error_fingerprint`). "New" = first seen in the last 7 days. | `orvix_cc_errors` |
| Events | Count and distinct installations per event name. | `orvix_cc_events` |
| Registered accounts | Supabase Auth users (up to 10,000; beyond that the section says it is truncated). | Auth admin API |
| Account ↔ installation links | Every pair seen in a signed-in session, plus each installation's current account. An account that signed out still lists the installations it used. | `orvix_cc_account_links` |
| GitHub downloads | Sum of `download_count` of app assets in public releases. | GitHub REST API |

### GitHub downloads are not users

`download_count` counts file downloads. One person can download several
files or the same file twice; CI and tests download files; in-app updates
and sideloaded copies are not counted the same way. The page therefore
labels these numbers "GitHub download activity" and "file downloads, not
users, installs or devices", and never combines them with telemetry counts.

- App assets are classified by file name (`core/assets.ts`): Android Mobile
  (Universal, arm64-v8a, armeabi-v7a, x86_64, Compat APK), Android TV (TV
  APK), Windows (Installer, Portable ZIP), macOS (ZIP, DMG, PKG), iOS
  (Modern IPA iOS 15.5+, Legacy IPA iOS 12+, IPA).
- Checksums and metadata files are excluded. The `stream-server` component
  releases are listed as components and excluded from app totals.
- Drafts (visible only with `ORVIX_GITHUB_TOKEN`) are listed under "Draft /
  Private" and never added to any total.
- GitHub answers are cached for 10 minutes per function instance; on a
  failure the last good answer is served and marked stale, or the section is
  unavailable with the reason (for example the rate limit and its reset
  time).

### Devices

`core/devices.ts` turns raw `device_manufacturer` / `device_model` /
`device_type` (Android only; read from `Build.MANUFACTURER` and
`Build.MODEL`) into a label with a confidence:

| Confidence | Example | Rule |
|---|---|---|
| `exact` | `SM-S928B` → Samsung Galaxy S24 Ultra; `SHIELD Android TV` → NVIDIA SHIELD TV | Model code in a known table; Samsung region suffixes are tolerated. |
| `family` | `MIBOX4` → Xiaomi Mi Box (MIBOX4); `AFTMM` → Amazon Fire TV (AFTMM) | The family is certain, the exact model is not; the code stays in the label. |
| `reported` | `Google` / `Pixel 8 Pro` → Pixel 8 Pro; `motorola` / `moto g54` → Motorola moto g54 | Shown as reported, with the manufacturer's proper name; a manufacturer without a model reads "(model not reported)". |
| `platform` | Windows PC, Mac, iPhone / iPad, Linux PC | The platform reports no model. |
| `unknown` | Unknown device | Nothing reported. |

Raw values are kept next to every label (tooltip, "Reported as" column,
installation detail). Unknown codes are never guessed. Drill-down from a
device filters installations by the exact raw pairs.

## Page architecture (`control-center/web/`)

```
index.html             CSP, SRI-pinned supabase-js, styles.css, src/app.js
styles.css             dark theme, responsive layout (no inline styles)
vendor/supabase-js/    pinned browser build (tools/vendor_supabase_js.sh)
src/config.js          project URL, publishable key, contract, timings
src/app.js             sign-in, shell, routing, render loop, auto-refresh
src/auth.js            supabase-js session, sign-in, sign-out
src/api.js             the only network code; typed ApiError kinds
src/cache.js           per (action, params) cache; keeps last good answer
src/router.js          #/view/segment?query
src/model.js           pure interpretation: labels, metric state, filters
src/format.js          numbers, durations, dates, countries
src/dom.js             h()/svg() element builder (text only, never HTML)
src/components/        panels, KPIs, bars, tables, controls, SVG charts
src/views/             one module per view
```

Render loop: the route picks a view; the view turns the route into
`{action, params}`; the cache answers immediately if it has a fresh answer
(≤ 60 s) and otherwise loads; the view renders from `sections`. While
loading, panels show "Loading…". If a load fails and there is an earlier
answer, it stays on screen with a warning; if there is none, the failure is
shown instead of panels. Live refreshes every 30 s; overview and health
every 2 minutes, only while the tab is visible.

Failure handling on the page:

| Failure | Shown |
|---|---|
| No session, or a 401 from the Supabase gateway | Back to sign-in, "Your session has ended". |
| 403 | Signed out, "This account is not authorized". |
| 400 Unknown action or contract mismatch | "Backend out of date": deploy matching versions. |
| 400 Invalid parameters | The reason and a link that resets the filters. |
| 5xx, network, timeout | The message and Retry; earlier data kept if any. |
| Malformed answer | "The backend answered with data this page does not understand." |
| supabase-js missing | "The Supabase client did not load." |

Charts follow one system: one y-axis, thin bars with rounded data ends, a
recessive grid, a hover/focus tooltip on every bar, a legend whenever there
are several series, a fixed categorical order (validated for the dark
surface), gray for "Other versions", and status colors only for status,
always with a label. Every chart has the same numbers in a table nearby.

## Testing

| Layer | What | Command |
|---|---|---|
| SQL | Every `orvix_cc_*` function against `fixture.sql` with hand-computed expectations: windows and day boundaries, sessions crossing midnight, 24 h cap, future rows, duplicates, unknown platform/country/version, filters, pagination, grants. Re-applying the migration is checked to be harmless. | `supabase/tests/control_center/run.sh postgresql://…/scratch` |
| SQL → TS contract | `export_fixtures.sh` writes the real function outputs to `supabase/functions/orvix-admin/fixtures/rpc.json`; the TypeScript tests read them. | `supabase/tests/control_center/export_fixtures.sh postgresql://…/scratch` |
| Edge Function | Every action on the fixtures (numbers match the hand-computed values), parameter validation, owner check (403 without a valid owner token), unknown action, partial and total failures, migration missing, timeouts, GitHub failures and rate limits, stale telemetry, clock skew, device naming, asset classification, version ordering. | `deno test --allow-read --no-remote supabase/functions/orvix-admin/` |
| Page (static) | CSP, same-origin scripts and styles, SRI, relative module imports only, no HTML injection APIs, no secrets. | `deno test --allow-read --no-remote control-center/` |
| Page (logic) | Formatting, routing, filter sanitizing, metric state (failure is never zero), API error kinds, cache behaviour. | same |
| Page (browser) | The real page in Chromium against responses built by the real `runAction` on the fixtures: sign-in, wrong password, network failure, 401, 403, server error and retry, outdated backend, contract mismatch, malformed answer, partial and unavailable data, every view, filters, drill-down, detail views, phone width without horizontal scroll, missing vendor files; any request to another host fails the test. | `node control-center/e2e/control_center_e2e.cjs` |

CI (`.github/workflows/ci.yml`) runs the Deno tests. The SQL suite needs a
scratch PostgreSQL and the browser suite needs Chromium; both run locally.
`CC_SCREENSHOTS=<dir> node control-center/e2e/control_center_e2e.cjs` saves
a screenshot of every view at desktop and phone width.

## Deployment

Nothing deploys automatically. Order matters, because a V2 page cannot talk
to a V1 function and vice versa:

1. Apply `supabase/migrations/20261203120000_control_center_v2_analytics.sql`
   (functions only; no locks on telemetry tables beyond normal reads).
2. Deploy the function: `supabase functions deploy orvix-admin --no-verify-jwt`
   (keep the existing `verify_jwt` setting; the owner check is in the code).
3. Publish `control-center/web/` to `ish4ra.github.io` at `orvix/console/`
   (`index.html`, `styles.css`, `src/`, `vendor/supabase-js/2.45.4/`).
4. Open the page signed in, check Health: every source OK, contract 1,
   telemetry fresh.

If step 1 is missed, the page says which migration to apply. Between steps
2 and 3 the V1 page gets `400 Unknown action` and shows an error; publish
the page right after deploying the function.

Rollback: see `V1_BACKUP.md` (restore both the function and the page). The
migration only adds functions and can stay.

## Extending

Adding a metric:

1. Compute it in the relevant `orvix_cc_*` function (or a new one: follow
   the header contract, add it to the grant block, `p_now` first).
2. Add an expectation to `supabase/tests/control_center/control_center_test.sql`
   (extend `fixture.sql` with rows that exercise it), run the suite, then
   `export_fixtures.sh`.
3. Add the field to `data/rpc_types.ts` and shape it in the domain module;
   test it in `actions_test.ts`.
4. Show it in a view with `kpi()`/`panel()` passing the section, so failure
   states are handled. Add a browser assertion if it is user-visible.
5. Document it in the metric table above.

Adding a view: create `src/views/<name>.js` exporting
`{id, title, request(route), render(ctx)}`, add it to `src/views/index.js`,
and add an action in `actions.ts` (with a `parse` in `http/params.ts`) if it
needs new data. If the response shape changes incompatibly, bump `CONTRACT`
in both `actions.ts` and `src/config.js`.

Adding a device name: add the model code to the exact table in
`core/devices.ts` only when the code identifies one model; add a test in
`core/devices_test.ts`.

## Known limitations

- Unique people and hardware devices cannot be counted, by design.
  Installations from before telemetry existed (v0.7.9-beta.63) are not
  visible.
- Device models are reported only by Android builds.
- Country is the network's country.
- Accounts beyond 10,000 Auth users and account links beyond 5,000 are
  truncated, and the section says so.
- GitHub download counts include re-downloads and automated downloads.
- The browser and SQL suites are not in CI.
