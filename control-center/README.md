# Control Center page

The owner-only analytics page for Orvix. It is a static site (no build
step) published to `ish4ra/ish4ra.github.io` at `orvix/console/`
(`https://isharalakshan.xyz/orvix/console/`) and talks only to the
`orvix-admin` Edge Function, which answers only the owner account.

- Architecture, API and metric definitions:
  [`docs/control-center/ARCHITECTURE.md`](../docs/control-center/ARCHITECTURE.md)
- V1 → V2 parity: [`docs/control-center/PARITY.md`](../docs/control-center/PARITY.md)
- V1 backup and restore: [`docs/control-center/V1_BACKUP.md`](../docs/control-center/V1_BACKUP.md)

| Path | Contents |
|---|---|
| `web/` | The page: `index.html`, `styles.css`, `src/` (ES modules), `vendor/` (pinned supabase-js) |
| `web_test.ts` | Static checks: CSP, same-origin code, SRI, no HTML injection, no secrets |
| `logic_test.js` | Unit tests of the pure modules |
| `e2e/` | Chromium tests of the real page against responses from the real backend code |

```sh
deno test --allow-read --no-remote control-center/
node control-center/e2e/control_center_e2e.cjs
CC_SCREENSHOTS=/tmp/cc node control-center/e2e/control_center_e2e.cjs   # screenshots of every view
```

To try the page locally, serve `web/` over HTTP (ES modules do not load
from `file://`), for example `python3 -m http.server -d control-center/web`.
Signing in needs the owner account; any other account sees the sign-in
form only.

Updating supabase-js: `tools/vendor_supabase_js.sh` (see its header), then
update the `integrity` value it prints in `web/index.html`.
