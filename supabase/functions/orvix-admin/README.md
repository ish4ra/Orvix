# orvix-admin (Control Center backend)

Owner-only analytics API for the Orvix Control Center. Architecture, metric
definitions, security model and the API contract are in
[`docs/control-center/ARCHITECTURE.md`](../../../docs/control-center/ARCHITECTURE.md);
the page lives in [`control-center/`](../../../control-center/).

The function answers `POST {"action": "<view>", "params": {...}}` for the
single owner account (fixed user id in `index.ts`) and returns `403` to
everyone else before the body is read. `GET` redirects to the public Orvix
page. Every telemetry number comes from the `orvix_cc_*` database functions
(`supabase/migrations/20261203120000_control_center_v2_analytics.sql`),
called with the service role.

| Path | Role |
|---|---|
| `index.ts` | Wiring: Supabase client, owner id, GitHub cache |
| `actions.ts` | The actions (one per view), response contract 2 |
| `http/handler.ts` | HTTP rules: CORS, methods, owner gate, error mapping |
| `http/params.ts` | Whitelist validation of every action's parameters |
| `data/store.ts` | Database and Auth access, error classification, per-request clock |
| `data/github.ts` | GitHub release paging and 10-minute cache |
| `data/rpc_types.ts` | Shapes returned by the database functions |
| `core/` | Sections and statuses, time rules, device names, asset classification, version ordering |
| `domains/` | One module per view area: activity, audience, adoption, releases, accounts, live, installations, reliability, health, telemetry freshness |
| `fixtures/rpc.json` | Real database function output for the test fixture (generated) |
| `test_fixtures.ts`, `*_test.ts` | Tests (not deployed by any import from `index.ts`) |

## Tests

```sh
deno test --allow-read --no-remote supabase/functions/orvix-admin/ control-center/
supabase/tests/control_center/run.sh "postgresql://localhost:5432/scratch"
node control-center/e2e/control_center_e2e.cjs
```

CI runs the Deno tests. After changing a database function or
`supabase/tests/control_center/fixture.sql`, regenerate `fixtures/rpc.json` with
`supabase/tests/control_center/export_fixtures.sh <scratch database URL>`.

## Deploying (owner, manual)

Nothing in CI deploys Supabase or the website. In order:

1. Apply `supabase/migrations/20261203120000_control_center_v2_analytics.sql`.
   It only creates functions (granted to `service_role`); it changes no
   table, data, policy or table grant. If
   `20261021120000_analytics_dashboard_indexes.sql` is not applied yet,
   apply it first (see "Index migration").
2. Deploy: `supabase functions deploy orvix-admin --no-verify-jwt`. The
   function has run with `verify_jwt` off (`docs/SUPABASE_SECURITY.md`); the
   owner check inside the function protects the data. Confirm the
   production setting and keep it unchanged.
3. Optional: `supabase secrets set ORVIX_GITHUB_TOKEN=<fine-grained,
   read-only, Orvix repo, Contents: read>` avoids GitHub's shared
   unauthenticated rate limit and makes draft releases visible (listed as
   Draft / Private, never in totals).
4. Publish the page: copy `control-center/web/` (`index.html`,
   `styles.css`, `src/`, `vendor/supabase-js/2.45.4/`) to `orvix/console/`
   in `ish4ra/ish4ra.github.io`, replacing V1's `app.js`. Do this right
   after step 2: the V1 page cannot read the V2 function, and the V2 page
   reports a V1 function as out of date.
5. Check in a private window: sign in, open Health (every source OK,
   contract 1, telemetry fresh), reload (still signed in), sign out.

Rollback: `docs/control-center/V1_BACKUP.md`.

## Index migration

`20261021120000_analytics_dashboard_indexes.sql` adds one index,
`orvix_analytics_sessions_started_idx` on `orvix_analytics_sessions
(started_at desc)`, used by the dashboard's "sessions in the last 30 days"
count and daily activity read. It changes no data, column, policy or grant,
uses `if not exists` (applying it twice is harmless), and runs inside a
transaction, so it works with transactional runners (`supabase db push`,
the GitHub integration, and `supabase/tests/*/run.sh`, which pass with it on
PostgreSQL 16).

Lock impact: a plain `CREATE INDEX` holds a SHARE lock on
`orvix_analytics_sessions` while it builds. Reads (the dashboard) continue;
inserts and updates wait, and every telemetry message upserts a session row.
On a small table the build takes well under a second. Telemetry requests
that wait longer than the app's 10 second timeout are dropped silently; the
app is never blocked.

Production precautions:

1. Check the size first:
   `select count(*), pg_size_pretty(pg_total_relation_size('public.orvix_analytics_sessions')) from public.orvix_analytics_sessions;`
2. Small table: apply the migration as is, preferably at a quiet hour.
3. Large table, or to avoid blocking writes at all: build the index first in
   the SQL editor, outside a transaction:
   `create index concurrently if not exists orvix_analytics_sessions_started_idx on public.orvix_analytics_sessions (started_at desc);`
   then confirm it is valid:
   `select indisvalid from pg_index where indexrelid = 'public.orvix_analytics_sessions_started_idx'::regclass;`
   A failed concurrent build leaves an invalid index that `if not exists`
   would skip, so drop it (`drop index concurrently public.orvix_analytics_sessions_started_idx;`)
   and retry. Applying the migration afterwards is a no-op.
4. Rollback: `drop index concurrently if exists public.orvix_analytics_sessions_started_idx;`
