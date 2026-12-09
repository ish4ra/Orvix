# Control Center V1 backup manifest

Recorded on 2026-12-03, before any V2 change. Both commits below are the
exact pre-V2 state of the Control Center and are already part of the
published history of each repository's main line.

| Repository | Branch | Commit | Backup tag |
|---|---|---|---|
| `ish4ra/Orvix` | `develop` | `8eb26ed95437026b34902ba97d146d342e6ca653` | `control-center-v1-backup-2026-12-03` |
| `ish4ra/ish4ra.github.io` | `main` | `adf86ad03df3cc8eb4bd1cbc01240d40c5aead6e` | `control-center-v1-backup-2026-12-03` |

Both tags are annotated and carry this manifest's path list in their message.

**Tag status.** The tags were created and verified (each resolves to the
commit above) in the working clones used for V2, but pushing them to GitHub
was refused by the session's Git access (HTTP 403), so they may not exist on
GitHub. The backup does not depend on them: both commits are on the
published `develop` and `main` histories. To publish the tags, run in each
repository:

```sh
git tag -a control-center-v1-backup-2026-12-03 <commit from the table> \
  -m "Control Center V1 backup (pre-V2)"
git push origin refs/tags/control-center-v1-backup-2026-12-03
git rev-parse control-center-v1-backup-2026-12-03^{commit}   # must print the commit above
```

## V1 paths

`ish4ra/Orvix` at `8eb26ed`:

- `supabase/functions/orvix-admin/` — the `orvix-admin` Edge Function
  (`index.ts`, `handler.ts`, `dashboard.ts`, `activity.ts`, `releases.ts`,
  `platforms.ts`, `versions.ts`), its tests, fixtures and browser test, and
  `web/`, the source of the V1 page.
- `supabase/functions/orvix-telemetry/` — telemetry ingest (unchanged by V2's
  data model; V1 and V2 read the same tables).
- `supabase/migrations/20261007190000_create_orvix_analytics.sql`,
  `20261007193000_add_analytics_device_info.sql`,
  `20261008100000_harden_table_privileges.sql`,
  `20261021120000_analytics_dashboard_indexes.sql`.
- `tools/vendor_supabase_js.sh` — pinned supabase-js vendoring.
- `.github/workflows/ci.yml` — "Test analytics Edge Functions" step.

`ish4ra/ish4ra.github.io` at `adf86ad`:

- `orvix/console/index.html`, `orvix/console/app.js`,
  `orvix/console/vendor/supabase-js/2.45.4/` — the live V1 page. Byte-identical
  to `supabase/functions/orvix-admin/web/` at `8eb26ed`.

Where V2 lives: `supabase/functions/orvix-admin/` (rebuilt),
`supabase/migrations/20261203120000_control_center_v2_analytics.sql` (new),
`control-center/web/` (the page; V1's `orvix-admin/web/` moved here), and
`docs/control-center/ARCHITECTURE.md`.
- `orvix/admin/index.html` — a 404 stub; there is no public admin page.

## Restoring V1

Backend (Orvix):

```sh
git checkout control-center-v1-backup-2026-12-03 -- supabase/functions/orvix-admin
supabase functions deploy orvix-admin --no-verify-jwt
```

This restores the V1 function files next to the V2 ones (V1 had flat
modules, V2 has `core/`, `data/`, `domains/`, `http/`); `index.ts` decides
what is deployed, and the restored V1 `index.ts` imports only V1 modules.
For a clean tree, restore into a fresh checkout of the tag instead:
`git worktree add ../orvix-v1 control-center-v1-backup-2026-12-03` and deploy
from there. The V2 migration only adds functions and can stay.

Website:

```sh
git checkout control-center-v1-backup-2026-12-03 -- orvix/console
git commit -m "Restore Control Center V1" && git push origin main
```

If a tag is missing, use the commit SHA from the table instead of the tag
name; the commits are reachable from `develop` and `main`.

Restore both sides together. The V2 function no longer answers the V1
`{"action":"dashboard"}` request (it returns `400 Unknown action`), and a V2
page talking to the V1 function reports that the backend is out of date.
