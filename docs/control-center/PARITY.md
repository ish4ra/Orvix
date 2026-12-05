# Control Center V1 → V2 parity checklist

Every piece of information the V1 page showed (tag
`control-center-v1-backup-2026-12-03`), and where V2 shows it. "Changed"
notes a corrected definition; see `ARCHITECTURE.md` for definitions.

Checked against the V1 page source (`supabase/functions/orvix-admin/web/`
at the backup tag) and the V2 browser tests
(`control-center/e2e/control_center_e2e.cjs`).

## Current activity

| V1 item | V2 location | Notes |
|---|---|---|
| Online now | Overview KPI, Live | Also shows foreground sessions. |
| Active 5 min | Live KPI "Active 5 min" | |
| Active 24 h / 7 days / 30 days | Overview KPIs | Active 30 days links to the installations explorer. |
| Installations (all time) | Overview "All installations" | Links to the explorer. |
| Signed-in accounts 30d | Overview KPI | Changed: now accounts with a signed-in session in 30 days (V1: accounts linked to active installations). |
| Registered accounts | Overview Accounts panel, Accounts view | |
| Errors 30 days | Overview KPI (with fatal count), Reliability | |
| — | Overview "New 7 days", Usage "New installations, 30 d" | New. |

## Live sessions

| V1 column | V2 (Live view) |
|---|---|
| User | Account (name or email; links to the account) |
| Network country | Country |
| Platform | Platform, with a TV badge |
| Device | Device (normalized label; raw values on hover) |
| Version | Version (with build number) |
| Session (duration) | Session |
| OS | OS |
| — | New: state (online / background / lost / ended), last heartbeat, installation link, state filter, 30-second refresh. |

## App usage over time

| V1 item | V2 location | Notes |
|---|---|---|
| Daily active installations (30 UTC days, hover: sessions started) | Overview chart; tooltip also shows new installations | Changed: sessions crossing midnight count on both days. |
| Sessions 30 days, All sessions | Usage KPIs | |
| Average session, Median session | Usage KPIs | Plus 90th percentile. |
| Top events (30 days) | Usage "Events" | Window 7 / 30 / 90 days; distinct installations per event. |
| — | Usage: sessions started per day, new installations per day | New. |

## Audience

| V1 item | V2 location |
|---|---|
| Platforms (active 30 days) | Overview Platforms, Audience Platforms (any window) |
| Network countries (Unknown included) | Overview, Audience |
| Device (column in tables) | Audience Devices table with identification confidence, form factors, manufacturers |
| Locale (Recent installations column) | Installations explorer column, Audience Languages, installation detail |

## Versions

| V1 item | V2 location | Notes |
|---|---|---|
| App versions: version, release channel (stable / beta / draft), installations | Versions "Versions in use now": version, channel, status, installations, share, platforms, release date and age, newer releases | Channel "not a public release" separated from draft. |
| All-time version reach: version, installations, last seen | Versions "Reach of every version": plus 30-day reach, sessions, first seen, platform split, channel and status | Changed wording: installations, not "unique devices". |
| Latest stable / Latest beta (version, downloads) | Overview, Versions, Releases | |
| Version aging | "Released" with age in days, "Newer releases", status (behind stable, older beta, …) | |
| — | Version status split, daily installations by version chart | New. |

## Downloads and releases

| V1 item | V2 location | Notes |
|---|---|---|
| All public downloads | Releases "App downloads, public releases", Overview | Labelled "file downloads, not users, installs or devices". |
| Stable / Beta release downloads | Releases KPIs | |
| Public app releases (count) | Releases KPI hints (stable and beta release counts) | |
| Latest stable / beta downloads by platform | Releases "Latest releases" table | |
| Downloads by file type (Universal, arm64-v8a, armeabi-v7a, x86_64, Compat APK; TV APK; Windows Installer, Portable ZIP; macOS ZIP, DMG, PKG; iOS Modern, Legacy, generic IPA) | Releases "Downloads by file variant", and per release in each release's file list | Same classifier (`core/assets.ts`). |
| Stream-server and checksum assets excluded | Same; component downloads shown separately as a KPI | |
| GitHub releases list | Releases "Public releases" (expandable, with every file and its size) | |
| Draft / Private kept separate | Releases "Draft / Private" panel and KPI, never in totals | |

## Accounts

| V1 "Registered users" column | V2 (Accounts view) |
|---|---|
| Name | Account name |
| Email | Email |
| Network country | Latest installation's country (summary), per installation (detail) |
| Installs | Installations current / ever / active in 30 days |
| Device | Latest installation's device; every installation's device |
| Last active | Last active |
| Version | Latest installation's version; every installation's version |
| — | New: created, last sign-in, email confirmed, every installation with sessions and dates, link to the explorer, search. |

## Recent installations

| V1 column | V2 (Installations explorer) |
|---|---|
| ID | Installation (links to the detail view) |
| Network country | Country |
| Platform | Platform |
| Device | Device |
| Version | Version (with build) |
| Locale | Locale |
| Last seen | Last seen |
| — | New: first seen, account, sessions, filters, sorting, paging, detail view. |

## Errors

| V1 item | V2 location |
|---|---|
| Recent errors: time, type, message, platform, version | Reliability "Recent errors", plus installation and stack flag; error detail with stack trace |
| — | New: issue grouping, new-issue badge, daily chart, window and platform / version / fatal filters. |

## Health and data quality

| V1 item | V2 location |
|---|---|
| Backend and telemetry health: section statuses | Health "Data sources" (every source, status, time, reason) |
| Latest telemetry | Header freshness badge on every view; Health "Newest telemetry" per table |
| Pipeline: GitHub status, cache, rate limit | Health "Backend" |
| Data quality: unknown platform labels, unknown country, missing version | Audience and Health "Data quality" |
| Data quality: single-message sessions, sessions considered | Usage "Session quality", Health |
| Stale / unavailable states | Every panel and KPI (status badge, reason, "—"), never 0 |
| — | New: database contract check, clock difference, future-dated rows, capped sessions, form-factor and TV-flag consistency, approximate table sizes. |

## Intentionally not carried over

- The V1 `{"action":"dashboard"}` request. V2 answers `400 Unknown action`;
  V1 and V2 must be deployed together (see `V1_BACKUP.md`).
- "Unique devices" wording. The same numbers are installation counts.
