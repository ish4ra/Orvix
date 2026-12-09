# Control Center V2 deploy runbook

This runbook takes production from Control Center V1 to V2. The project owner runs it by hand: no workflow deploys Supabase or the website. It complements:

- [`ARCHITECTURE.md`](ARCHITECTURE.md): design, API and metric definitions;
- [`PARITY.md`](PARITY.md): V1 to V2 feature parity;
- [`V1_BACKUP.md`](V1_BACKUP.md): the V1 backup this runbook rolls back to.

A deploy changes three things, in this order:

1. **Database:** `supabase/migrations/20261203120000_control_center_v2_analytics.sql` adds the `orvix_cc_*` functions. It changes no table, data, policy or table grant.
2. **Edge Function:** `orvix-admin` is replaced by the V2 per-view API (response contract 2).
3. **Website:** `orvix/console/` in `ish4ra/ish4ra.github.io` is replaced by `control-center/web/`.

V1 and V2 cannot talk to each other. After step 2, the V1 page gets `400 Unknown action` until the V2 page is live; a V2 page facing a V1 function reports the backend as out of date. Prepare step 3 in advance, and run steps 2 and 3 back to back.

## You need

- A clean checkout of the **`develop` commit you are deploying**. It must contain Control Center V2 (#100, `03e9004`), and its `Orvix CI` run must be green. Never deploy from a feature or historical branch.
- The Supabase CLI, logged in and linked to the production project (`supabase link --project-ref <project-ref>`), and `psql`.
- The production database connection string, used only in your shell (see [P3](#p3-read-only-database-checks)).
- A clone of `ish4ra/ish4ra.github.io` with push access, referred to below as `<site>`.
- The owner account for the console, and a private browser window.
- A quiet hour (see the index note in [P5](#p5-index-migration-20261021120000)).

## Pre-flight

Nothing in pre-flight changes production.

### P1. Repository checks

```bash
git status --short
```

Must print nothing.

```bash
supabase/tests/control_center/preflight_check.sh
```

Must end with `preflight: no check failed`. The script is read-only. It checks:

- the vendored supabase-js against its pinned npm tarball (`tools/vendor_supabase_js.sh --check`) and the page's SRI value;
- both Control Center migrations, including the V2 function list, grants and read-only contract;
- `fixtures/rpc.json`;
- the files the `orvix-admin` deploy bundles, including the owner gate before body parsing;
- the page's CSP, script origins and vendored file checksums.

`--offline` skips only the npm download.

### P2. Tests

`Orvix CI` already runs the Deno tests for the deployed commit. To run them yourself:

```bash
deno test --allow-read --no-remote supabase/functions/orvix-admin/ supabase/functions/orvix-telemetry/ control-center/
```

Run the SQL checks against a **scratch** PostgreSQL database, never a Supabase project:

```bash
supabase/tests/control_center/run.sh "postgresql://localhost:5432/scratch"
```

Optionally, run the browser end-to-end check:

```bash
node control-center/e2e/control_center_e2e.cjs
```

### P3. Read-only database checks

Enter the connection string without echoing it or saving it in shell history, then run the database checks:

```bash
read -rs DATABASE_URL && export DATABASE_URL
```

```bash
supabase/tests/control_center/preflight_check.sh
```

The script makes its session read-only, reads only catalog metadata, and never prints the connection string, function source, telemetry rows or credentials. Before the deploy, expect:

- `orvix_analytics_sessions_started_idx exists and is valid`. If not, see [P5](#p5-index-migration-20261021120000).
- `no orvix_cc_* function yet`. If the functions already exist from an earlier attempt, their grants and contract must pass; re-applying the migration is harmless.
- `orvix_user_credentials and load/save_orvix_credentials exist`: back them up in P4.

### P4. Back up the schema, including the production-only credential store

`public.orvix_user_credentials`, `load_orvix_credentials()` and `save_orvix_credentials(p_payload)` exist only in production. They are not in `supabase/migrations` ([credentials contract](../../supabase/tests/credentials_contract/README.md)). Back up their definitions, **without any data or keys**:

```bash
umask 077
BACKUP_DIR="$HOME/orvix-backups/control-center-v2-$(date -u +%Y%m%dT%H%MZ)"
mkdir -p "$BACKUP_DIR"
```

A schema-only dump. `supabase db dump` writes no table rows unless `--data-only` is given, so it contains no credential payloads or Vault secret values:

```bash
supabase db dump --linked -f "$BACKUP_DIR/schema.sql"
```

`supabase db dump` runs `pg_dump` in Docker. Without Docker, use a local `pg_dump` at least as new as the server: `pg_dump --schema-only "$DATABASE_URL" -f "$BACKUP_DIR/schema.sql"`.

The credential store's definitions, grants and row level security, read-only. It never selects payloads or Vault secrets:

```bash
psql "$DATABASE_URL" --no-psqlrc -f supabase/tests/credentials_contract/inspect_readonly.sql > "$BACKUP_DIR/credentials_inspect.txt"
```

Confirm the dump contains the three objects:

```bash
grep -c -E 'orvix_user_credentials|load_orvix_credentials|save_orvix_credentials' "$BACKUP_DIR/schema.sql"
```

- Keep `$BACKUP_DIR` private: outside the repository, never committed, never pasted.
- If the function source in either file contains a literal encryption key instead of reading it at run time, stop. That is a security finding; report it privately and do not share the files.

### P5. Index migration `20261021120000`

`20261021120000_analytics_dashboard_indexes.sql` must be applied before V2. P3 reports the index state.

- **Valid:** nothing to do.
- **Missing:** check the table size (P3 prints it), then follow "Index migration" in [`supabase/functions/orvix-admin/README.md`](../../supabase/functions/orvix-admin/README.md).
  - A small table can take the migration as is, at a quiet hour: step 1's `db push` applies it first.
  - For a large table, build the index first with `create index concurrently` in the SQL editor, and confirm it is valid.
- **Invalid:** drop it with `drop index concurrently`, rebuild it, and run P3 again.

### P6. Migration plan

Both commands are read-only:

```bash
supabase migration list --linked
```

```bash
supabase db push --linked --dry-run
```

The dry run must list only `20261203120000_control_center_v2_analytics.sql`, plus `20261021120000_analytics_dashboard_indexes.sql` if it is still pending. **If it lists anything else**, for example another feature's migrations, do not run `db push`. Apply only the V2 file in step 1 (fallback below).

### P7. Edge Function settings

- In the Supabase dashboard, **Edge Functions › orvix-admin** must have JWT verification **off**. That is the production setting the owner check inside the function was built for ([`SUPABASE_SECURITY.md`](../SUPABASE_SECURITY.md)). Keep it unchanged.
- Optionally, check whether `ORVIX_GITHUB_TOKEN` is set. Without it, GitHub download numbers use the shared unauthenticated rate limit. This command shows names and digests only, never values:

  ```bash
  supabase secrets list
  ```

### P8. Prepare the website pull request (do not merge yet)

Create a new branch in `<site>`. Then, from the Orvix checkout:

```bash
rm -f <site>/orvix/console/app.js
cp control-center/web/index.html control-center/web/styles.css <site>/orvix/console/
cp -R control-center/web/src <site>/orvix/console/
mkdir -p <site>/orvix/console/vendor/supabase-js/2.45.4
cp control-center/web/vendor/supabase-js/2.45.4/* <site>/orvix/console/vendor/supabase-js/2.45.4/
```

```bash
diff -r control-center/web <site>/orvix/console
```

Must print nothing. Delete any leftover V1 file it reports as only in `<site>`. Leave `orvix/admin/` (a 404 stub) untouched.

Open the pull request in `ish4ra/ish4ra.github.io`, and leave it unmerged until step 3.

### P9. Rollback references

Rollback uses these commits:

| Repository | V1 commit |
| --- | --- |
| `ish4ra/Orvix` | `8eb26ed95437026b34902ba97d146d342e6ca653` |
| `ish4ra/ish4ra.github.io` | `adf86ad03df3cc8eb4bd1cbc01240d40c5aead6e` |

As of 2026-12-07 the `control-center-v1-backup-2026-12-03` tag is **not on GitHub**: `git ls-remote --tags origin 'control-center-v1-backup*'` prints nothing. The rollback below uses the commit SHAs. Both commits are in the published history, and `8eb26ed` is an ancestor of `develop`.

## Deploy

### Step 1. Apply the database migration

```bash
supabase db push --linked
```

Run this only after the P6 dry run listed just the expected migrations.

**Fallback** if P6 listed other migrations. Apply only the V2 file, then record it in the migration history:

```bash
psql "$DATABASE_URL" --no-psqlrc --single-transaction -v ON_ERROR_STOP=1 -f supabase/migrations/20261203120000_control_center_v2_analytics.sql
```

```bash
supabase migration repair --status applied 20261203120000 --linked
```

Check: rerun `supabase/tests/control_center/preflight_check.sh` with `DATABASE_URL` still set. Expect:

- `all 16 orvix_cc_* functions exist`;
- the grant checks pass;
- `orvix_cc_health() reports database contract 1`;
- the index is valid;
- `preflight: no check failed`.

### Step 2. Deploy the Edge Function

From the root of the checkout:

```bash
supabase functions deploy orvix-admin --no-verify-jwt
```

Check right away. Neither request needs credentials.

```bash
curl -sS -w '\n%{http_code}\n' -X POST -H 'content-type: application/json' -d '{"action":"health"}' "https://<project-ref>.supabase.co/functions/v1/orvix-admin"
```

Expected: `{"error":"Not authorized for Orvix Control Center"}` and `403`. A `401` means the gateway is verifying JWTs: redeploy with `--no-verify-jwt`.

```bash
curl -sS -o /dev/null -w '%{http_code} %{redirect_url}\n' "https://<project-ref>.supabase.co/functions/v1/orvix-admin"
```

Expected: `302 https://isharalakshan.xyz/orvix/`.

### Step 3. Publish the page

Merge the P8 pull request in `ish4ra/ish4ra.github.io` immediately. Wait for the GitHub Pages deployment to finish, then hard-reload the console.

## Post-deploy checks

| # | Check | Expected |
| --- | --- | --- |
| 1 | Unauthenticated `POST` (the step 2 `curl`) | `403` |
| 2 | Private window: open `https://isharalakshan.xyz/orvix/console/` and sign in as the owner. In DevTools › Network, open the `orvix-admin` request. | `200`; the response JSON's top-level `contract` is `2` |
| 3 | Health view | Every data source OK; database contract 1 (expected 1); clock difference OK; telemetry fresh; GitHub OK, or rate limited without `ORVIX_GITHUB_TOKEN` |
| 4 | Each view: Overview, Live, Audience, Versions, Releases, Reliability, Installations, Accounts, Health | Data, or a labelled status with its reason; never a blank page or silent zeros |
| 5 | Reload, then sign out | Still signed in after the reload; sign-out returns to the sign-in form |
| 6 | DevTools › Console | No CSP or integrity (SRI) errors |
| 7 | Optional: sign in with a non-owner account | No data; `orvix-admin` answers `403` |
| 8 | Health "Newest telemetry" a few minutes later | Timestamps keep advancing (`orvix-telemetry` is unchanged by V2) |
| 9 | `https://isharalakshan.xyz/orvix/admin/` | Still the 404 stub |
| 10 | `supabase/tests/control_center/preflight_check.sh` with `DATABASE_URL` | `preflight: no check failed` |

When done, `unset DATABASE_URL`.

## Rollback to V1

Roll back when the owner check, the page or the Health view fails and cannot be fixed forward quickly. Restore the backend and the page together. This follows [`V1_BACKUP.md`](V1_BACKUP.md), using the commit SHAs from P9.

### Backend

Deploy V1 from a separate worktree, so V1 and V2 files are not mixed:

```bash
git worktree add ../orvix-v1 8eb26ed95437026b34902ba97d146d342e6ca653
```

```bash
cd ../orvix-v1 && supabase functions deploy orvix-admin --no-verify-jwt --project-ref <project-ref>
```

### Website

In `<site>`, as a pull request or directly on `main`. Removing the folder first drops V2-only files such as `src/` and `styles.css`; the checkout then restores V1 exactly.

```bash
git rm -r -q orvix/console
```

```bash
git checkout adf86ad03df3cc8eb4bd1cbc01240d40c5aead6e -- orvix/console
```

```bash
git commit -m "Restore Control Center V1"
```

```bash
git push origin main
```

### Database

Leave `20261203120000` in place. It only adds functions, and V1 does not call them. Dropping them is not part of a rollback; the migration header lists them if they must go later.

### Checks

- An unauthenticated `POST` is still `403`.
- Signed in as the owner, the V1 page loads its dashboard.

Then, from the main checkout, remove the worktree:

```bash
git worktree remove ../orvix-v1
```
