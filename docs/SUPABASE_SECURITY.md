# Supabase security model

How each part of the Orvix Supabase backend is meant to be reached, what the
repository enforces, and what lives only in the production project. Keep this
in step with `supabase/migrations/` and `supabase/functions/`.

Migrations and Edge Functions are **not** deployed by any workflow. Each one is
applied to the production project by hand.

## Tables

All public tables have row level security on. "RPC-only" and "service only"
tables have no policies on purpose: anon and authenticated have no direct
privileges, so the Supabase advisor's "RLS enabled, no policy" notice is
expected for them and must not be "fixed" with a policy.

| Table | Access model | anon | authenticated | Notes |
|---|---|---|---|---|
| `orvix_user_state` | Direct (Data API), own row | none | select/insert/update/delete, policies `auth.uid() = user_id` (with check on insert/update) | cascades from `auth.users` |
| `orvix_credential_sets` | RPC-only | none | none | one encrypted credential set per user; the key is the Vault secret `orvix_credential_key`; not deployed yet; cascades from `auth.users` |
| `orvix_user_credentials` | RPC-only | none | none | production-only, the store before `orvix_credential_sets`, see below |
| `orvix_tv_login_sessions` | RPC-only | none | none | cascades from `auth.users` |
| `orvix_tv_login_approval_attempts` | RPC-only | none | none | cascades from `auth.users` |
| `supporters` | Public contract `list_public_supporters()`; direct read kept for released apps | select (`is_public and is_active`), temporary | same | writes only from supporter webhooks (service role); see below |
| `orvix_admins` | Service only | none | none | currently unused; `orvix-admin` checks a fixed owner id |
| `orvix_analytics_*` | Service only (`orvix-telemetry`, `orvix-admin`) | none | none | `user_id` is set null when the account is deleted |
| `orvix_ai_si_v2_usage` | Service only, through the two quota functions (`translate-subtitle-si` `v: 2`) | none | none | not deployed yet; cascades from `auth.users` |
| `orvix_watch_rooms`, `orvix_watch_room_participants`, `orvix_watch_room_messages`, `orvix_watch_rate_limits` | RPC-only (`watch_party_*`) | none | none | Watch Party, see `docs/WATCH_PARTY.md`; not deployed yet; cascade from `auth.users` |

### Public supporters

The public contract for the supporters wall is `list_public_supporters()`
(`20261008130000_public_supporters_contract.sql`), not the `supporters`
table. The table also holds ingestion data the public must not get:
`provider_user_id` (the provider's id; for Ko-fi supporters with an email, a
SHA-256 of that email), the visibility and activity flags, and provider test
deliveries. A direct read returns any column the caller asks for, so the
table cannot be narrowed to display fields while it is the read path.

`list_public_supporters()` returns only `display_name`, `avatar_url`,
`profile_url`, `provider` (for the provider label), `support_type`, `tier`
and `supporter_since` (ordering and the "early supporter" badge). It applies
the rules on the server: only `is_public and is_active` rows, never the
provider test rows (Buy Me a Coffee sample supporter `2345`, Ko-fi test
sender "Jo Example"), oldest first, at most 250. It is SECURITY DEFINER with
an empty `search_path` and an explicit filter, so it keeps working after the
direct read is revoked; the Supabase advisor's notice that anon can execute a
SECURITY DEFINER function is expected for it, as for the pre-auth TV
functions. Private supporters are stored as "Private supporter"
without avatar or profile and are never returned. The app reads only this
function and has no local filtering.

The webhooks write with the service role and upsert on
`(provider, provider_user_id)`; that column stays, and only the service role
and the database owner use it.

Temporary compatibility: released apps read the table directly
(0.7.9-beta.26 and beta.27 select the display columns; beta.28 up to the
first version with the contract also select `provider_user_id` and hide the
test rows locally). The table's SELECT grant and the "Public can read visible
supporters" policy therefore stay, and `provider_user_id` remains readable
through that path until they are retired. Beta.26 and beta.27 also show any
provider test row that is public; the stored rows are not rewritten.

Deployment order: apply the migration to production before shipping an app
build that calls `list_public_supporters()`; without it that build shows
"Could not load supporters".

Cleanup, once no supported app version reads the table (a new migration;
the security test then needs its compatibility check removed and the
expected `supporters` privileges set to none):

```sql
revoke select on table public.supporters from anon, authenticated;
drop policy if exists "Public can read visible supporters" on public.supporters;
```

Do not drop `provider_user_id`: ingestion depends on it. The test rows can
then also be marked private if wanted; the function already hides them.

`supabase/tests/security/run.sh` checks this table (including TRUNCATE, which
row level security does not cover) on top of Supabase's default privileges.

## Functions

| Function | Security | Identity | EXECUTE |
|---|---|---|---|
| `start_tv_login_session(uuid, text)` | definer, `search_path=public` | none (pre-auth) | anon, authenticated |
| `poll_tv_login_session(uuid, uuid)` | definer | device code + nonce | anon, authenticated |
| `cancel_tv_login_session(uuid, uuid)` | definer | device code + nonce | anon, authenticated |
| `approve_tv_login_session(text)` | definer | `auth.uid()` (required) | authenticated |
| `begin/complete/release_tv_login_exchange`, `claim_tv_login_session` | definer | device code + nonce / exchange token | service_role |
| `delete_orvix_account_data(uuid)` | invoker | user id from the verified JWT in `delete-account` | service_role |
| `orvix_ai_si_v2_consume_quota(uuid, date, integer, integer)`, `orvix_ai_si_v2_release_quota(uuid, date, integer)` | definer, `search_path=''` | user id from the verified JWT in `translate-subtitle-si` | service_role |
| `load_orvix_credentials()` | invoker, `search_path=public, extensions` | `auth.uid()` (required) | authenticated |
| `save_orvix_credentials(p_payload)` | definer, `search_path=''` | `auth.uid()` (required) | authenticated |
| `orvix_private.read_credential_set()` | definer, `search_path=''` | `auth.uid()` | authenticated (called by load; the schema is not served by the Data API) |
| `orvix_private.credential_passphrase(uuid)` | internal | — | none |
| `list_public_supporters()` | definer, `search_path=''` | none (public) | anon, authenticated, service_role |
| `watch_party_create`, `_join`, `_leave`, `_sync`, `_set_media`, `_set_playback`, `_send_message`, `_remove_participant`, `_transfer_host`, `_close` | definer, `search_path=''` | `auth.uid()` (required); host checked against the room | authenticated |
| `orvix_watch_party_can_listen(text)` | definer, `search_path=''` | `auth.uid()`; used by the Realtime policy | authenticated |
| `orvix_watch_party_cleanup(integer)` | definer, `search_path=''` | none | service_role |
| other `orvix_watch_*` helpers | internal | — | none |
| `set_orvix_user_state_updated_at()` | invoker trigger | — | not callable through the API |

Pre-auth TV functions are callable by anon by design. The device code and nonce
are random UUIDs that only the TV holds (the QR code carries only the six-letter
user code), so they grant only the status of that one login. Turning an
approval into a session needs the service-role `tv-login-exchange` function,
leases the login with a one-time exchange token and marks it consumed.

### Realtime

Watch Party is the only user of Realtime. Room events are sent by the
database (`realtime.send`) to a private Broadcast topic per room. The policy
"Watch party members receive room broadcasts" on `realtime.messages` allows
SELECT (listening) to active participants of the room that owns the topic.
There is deliberately no INSERT policy for these topics (clients cannot send
on them) and no presence policy. Removing a participant replaces the room's
topic. Details and deployment checks: `docs/WATCH_PARTY.md`.

## Edge Functions

| Function | Caller | `verify_jwt` | Authorization inside |
|---|---|---|---|
| `delete-account` | signed-in app | on | `auth.getUser`, `sub` must match, password `amr` less than 10 minutes old; body ignored |
| `tv-login-exchange` | signed-out TV | off | device code + nonce, two-phase lease |
| `tv-login-link` | browser | off | static page; approval goes through `approve_tv_login_session` |
| `orvix-telemetry` | app (any) | off | optional JWT links `user_id` (verified with `auth.getUser`); redacts error text |
| `orvix-admin` | owner dashboard | off | `auth.getUser` and a fixed owner id, checked before any read; responses `no-store`; returns aggregates plus the owner's existing account/installation tables, never IP addresses |
| `supporters-github-webhook` | GitHub | off | HMAC-SHA256 signature |
| `supporters-bmc-webhook` | Buy Me a Coffee | off | HMAC-SHA256 signature |
| `supporters-kofi-webhook` | Ko-fi | off | verification token |
| `translate-subtitle-si`, `transcribe-audio-si`, `subdl-transcript`, `opensubtitles-exact` | app | on (legacy anon JWT) | none beyond the public anon key |
| `translate-subtitle-si` with `v: 2` | signed-in app | on (user JWT) | the user is checked with `auth/v1/user`, guests are refused, and each user has a daily quota |

`verify_jwt` is a deployment setting; the values above are what the code and
its comments expect, not a reading of the production project.

## Production-only objects

| Object | Status |
|---|---|
| `orvix_user_credentials` and the first `load_orvix_credentials`/`save_orvix_credentials` with their encryption key | Created in production by hand for the five names the app had then; not in migrations. `20261224120000_credential_store_keeps_every_name.sql` replaces them and keeps the earlier functions in `orvix_private` for users who have not saved since. `load` runs with the caller's rights because the earlier function may rely on row level security. Contract, how to apply it and how to go back: `supabase/tests/credentials_contract/`. |
| Auth settings (email confirmation, secure password change, secure email change, OTP length, email templates) | Dashboard-managed. The app depends on: email confirmation with a six-digit code, recovery codes, "secure password change" (reauthentication nonce), password sign-in for the account-deletion proof. |
| Edge Function secrets (`GEMINI_API_KEY`, `OPENSUBTITLES_API_KEY`, `SUBDL_API_KEY`, webhook secrets, optional `ORVIX_GITHUB_TOKEN` for `orvix-admin`) | Function environment only. |

## Running the database checks

Against an empty scratch PostgreSQL database (they refuse a Supabase project
and roll back):

```sh
supabase/tests/security/run.sh         "postgresql://localhost:5432/scratch"
supabase/tests/tv_login/run.sh         "postgresql://localhost:5432/scratch"
supabase/tests/account_deletion/run.sh "postgresql://localhost:5432/scratch"
supabase/tests/ai_sinhala_quota/run.sh "postgresql://localhost:5432/scratch"
supabase/tests/credentials_contract/migration.sh "postgresql://localhost:5432/scratch"
supabase/tests/watch_party/run.sh      "postgresql://localhost:5432/scratch"
# Needs committed data, so it creates and drops its own database:
supabase/tests/watch_party/concurrency.sh "postgresql://localhost:5432/postgres"
deno test --allow-read supabase/functions/
```

CI runs the analytics function tests (`orvix-admin`, `orvix-telemetry`) with
`deno test --allow-read --no-remote`.
