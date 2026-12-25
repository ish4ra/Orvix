# Provider credential store contract

The app keeps the provider connections and AI Sinhala keys of a signed-in user
in one credential set, through two functions
(`lib/services/supabase_orvix_account_backend.dart`):
`rpc('load_orvix_credentials')` and
`rpc('save_orvix_credentials', params: {'p_payload': <map>})`.

They were first created by hand in the production project on 30 September
2026, when the app stored five names (TorBox and PikPak), and their source was
never in this repository.
`supabase/migrations/20261224120000_credential_store_keeps_every_name.sql`
replaces them with a store that keeps every name. **It has to be applied to
production by hand** (see below). Until then a project may still have the
earlier functions.

## The contract the app relies on

| | Behaviour |
|---|---|
| A | `save_orvix_credentials(p)` stores `p` as the signed-in user's **complete** credential set. Keys left out are removed. It does not merge. |
| C | `save_orvix_credentials({})` is accepted and clears the set. Disconnecting the last provider sends exactly `{}`. |
| D | `load_orvix_credentials()` returns the stored set as a JSON object, or `{}`/`null` when there is none. |
| E, G | Both act only on `auth.uid()`. Neither takes a user id, and nothing in the payload can address another account. |
| F, I | `anon` cannot execute either RPC. `authenticated` can. The table has no direct `anon`/`authenticated` access, or is protected by row level security. |
| H | The payload is encrypted at rest. The key is not in the database row or in the function source. |
| J | Every name and value is stored as sent. The app has added entries since the first store was made: AI Sinhala keys (`orvix_ai_gemini_api_key_v1`, `orvix.ai_subtitles.v2.provider.*`) and the AI provider (`orvix.ai_subtitles.v2.provider_choice`, a value that is JSON text). |
| — | Unknown keys are the client's business: the app reads the whole set, keeps keys it does not know, and saves the whole set back. |

The app also defends itself (`_syncCredentials` in
`lib/services/orvix_account_service.dart`):

- After a save that drops keys, it reads the set back. If a dropped key is
  still there (a merging store), it reports the disconnect as not synced and
  keeps the removal pending, so the old credential is never restored on that
  device.
- After a save that adds or changes an AI Sinhala entry it reads the set back
  too. An entry the account did not keep is named to the user, with the phone
  QR as the way to get it onto a TV, and sent again by the next sync.
- If the account refuses the set because of an AI Sinhala entry, the set is
  saved without it, so the provider connections still sync.

## Applying the store to production

1. Optional: run `inspect_readonly.sql` in the Supabase SQL editor to keep a
   record of what is there. It runs in a read-only transaction and reads only
   catalog metadata. If a function's source contains a literal key, do not
   paste the output anywhere public.
2. Run the whole migration file in one transaction: paste it into the SQL
   editor, or
   ```sh
   psql "<production URL>" --single-transaction -v ON_ERROR_STOP=1 \
     -f supabase/migrations/20261224120000_credential_store_keeps_every_name.sql
   ```
   It checks for pgcrypto and Vault first and changes nothing when something
   is missing. Released app versions work with it as they are.
3. Open Orvix on the device that has the key (its launch sync sends the key),
   then press Sync now on the other one.

Users keep what they had: until a user's next save, load answers from the
earlier functions, which the migration moves to the schema `orvix_private`.

To go back, run
`supabase/rollback/20261224120000_credential_store_keeps_every_name.sql` the
same way. It writes what was saved in the meantime back through the earlier
functions.

Never delete the Vault secret `orvix_credential_key`: without it no stored set
can be read, and load reports an error instead of an empty set.

## Checks

All of these run against an empty scratch PostgreSQL database and roll back:

```sh
# The migration, on a project without a store and on every kind production
# could have, then the contract, then the way back.
supabase/tests/credentials_contract/migration.sh "postgresql://localhost:5432/scratch"
# The contract test itself: passes for a replacing store, fails for one that
# merges, one that drops names and one that refuses them.
supabase/tests/credentials_contract/selfcheck.sh "postgresql://localhost:5432/scratch"
```

The stores in `doubles/` are test doubles, not production code.

`contract_test.sql` creates two throwaway auth users, so it only runs against
a non-production copy, for example a local stack with a schema-only dump of
production:

```sh
supabase db dump --linked -f /tmp/orvix_schema.sql   # schema only (the default), no data
supabase start                                            # local stack
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -f /tmp/orvix_schema.sql
supabase/tests/credentials_contract/run.sh "postgresql://postgres:postgres@127.0.0.1:54322/postgres"
```

`run.sh` refuses the production project ref. Every check prints `PASS`/`FAIL`,
and the run fails when any check fails.
