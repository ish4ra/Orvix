# translate-subtitle-si

The AI Sinhala subtitle translation Edge Function. It serves two request
paths, chosen by the JSON body:

| Body | Path | Callers |
| --- | --- | --- |
| `v === 2` (the number) | Orvix Managed v2 (`v2.ts`) | AI Sinhala V2 engine, `OrvixManagedProvider` |
| anything else (`segments`, `text`) | v1 (`v1.ts`) | every client before V2, including v0.7.9 and v0.7.10-beta.4 |

`index.ts` only wires the environment into `handler.ts`, which routes the
request. v1 is the original function, moved to `v1.ts` without behaviour
changes (decision D2 in `docs/AI_SINHALA_V2_PLAN.md`). Do not change it.

## v1

Unchanged: the server's `GEMINI_API_KEY`, `segments` (up to 120 cues) or one
`text` cue, JSON replies. See `docs/AI_SINHALA_SUBTITLES.md`.

## Orvix Managed v2

The request and reply contract is the client's, documented in
`lib/ai_subtitles/translate/providers/orvix_managed_provider.dart` and the
plan.

- **Signed-in users only (D1).** The bearer token must be a user session
  JWT (`role: authenticated`) that Supabase Auth accepts, and the user must
  not be anonymous. Otherwise: `401 {"error":"auth_required"}`. The guest
  function token used by v1 clients is refused here.
- **Daily cue quota per user.** `ORVIX_AI_SI_V2_DAILY_CUE_LIMIT` (default
  1500) cues per UTC day. A batch is charged up front; a batch that delivers
  nothing is given back. Over the limit:
  `429 {"error":"daily_quota","resetAt":"<next UTC midnight>","limit":N}`.
- **Gemini.** `streamGenerateContent?alt=sse` (or `generateContent` for
  `protocol: "json"`), model `ORVIX_AI_SI_V2_MODEL` (default
  `gemini-3.1-flash-lite`), the server key only in the `x-goog-api-key`
  header, the four harm categories at `BLOCK_NONE`, `thinkingLevel: minimal`.
  The prompt is built on the server by `prompt.ts`, a port of the app's
  `PromptBuilder`.
- **Reply.** `text/event-stream`: one `data: <id>|<Sinhala>` event per item
  (only ids that were asked for, each once), `event: done` with
  `{"finishReason"}` when the model stopped for a reason other than `STOP`
  (for example `SAFETY`), then `data: [DONE]`. Failures: `event: error` with
  `{"error","status","retryAfterSeconds"?}` mid-stream, or a JSON error
  before it starts. A failure of the server's own key is reported as `503`,
  never as `401`, so the app does not ask the user to sign in again.
- **Probe.** `{"v":2,"probe":true}` checks the session and returns
  `{"ok":true,"limit","remaining","resetAt"}` without charging anything.
- **Logging.** Only fixed messages and status codes. Subtitle text, tokens
  and keys are never logged or echoed.

### Environment

| Name | Use |
| --- | --- |
| `GEMINI_API_KEY` | Orvix's Gemini key (v1 and v2) |
| `SUPABASE_URL`, `SUPABASE_ANON_KEY` | verifying the user with Supabase Auth |
| `SUPABASE_SERVICE_ROLE_KEY` | calling the quota functions |
| `ORVIX_AI_SI_V2_DAILY_CUE_LIMIT` | optional, default 1500 |
| `ORVIX_AI_SI_V2_MODEL` | optional, default `gemini-3.1-flash-lite` |

### Quota storage: needs the owner's approval before deployment

The quota is kept by two database functions that are **not** in
`supabase/migrations`: adding them changes the database schema, which needs
the owner's approval. Until they exist, every v2 translation fails closed
with `503 {"error":"quota_unavailable"}`; v1 is unaffected. Proposed
definition, to be reviewed and added as a migration when approved:

```sql
create table if not exists public.orvix_ai_si_v2_usage (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null,
  cues integer not null default 0 check (cues >= 0),
  primary key (user_id, day)
);
alter table public.orvix_ai_si_v2_usage enable row level security;
revoke all on public.orvix_ai_si_v2_usage from anon, authenticated;

create or replace function public.orvix_ai_si_v2_consume_quota(
  p_user_id uuid, p_day date, p_cues integer, p_limit integer)
returns table (allowed boolean, used integer)
language plpgsql security definer set search_path = public as $$
declare current_cues integer;
begin
  insert into orvix_ai_si_v2_usage (user_id, day) values (p_user_id, p_day)
    on conflict do nothing;
  select cues into current_cues from orvix_ai_si_v2_usage
    where user_id = p_user_id and day = p_day for update;
  if p_cues > 0 and current_cues + p_cues <= p_limit then
    update orvix_ai_si_v2_usage set cues = cues + p_cues
      where user_id = p_user_id and day = p_day;
    return query select true, current_cues + p_cues;
  else
    return query select p_cues = 0, current_cues;
  end if;
end $$;

create or replace function public.orvix_ai_si_v2_release_quota(
  p_user_id uuid, p_day date, p_cues integer)
returns void language sql security definer set search_path = public as $$
  update orvix_ai_si_v2_usage set cues = greatest(0, cues - p_cues)
    where user_id = p_user_id and day = p_day;
$$;

revoke all on function public.orvix_ai_si_v2_consume_quota(uuid, date, integer, integer) from public, anon, authenticated;
revoke all on function public.orvix_ai_si_v2_release_quota(uuid, date, integer) from public, anon, authenticated;
grant execute on function public.orvix_ai_si_v2_consume_quota(uuid, date, integer, integer) to service_role;
grant execute on function public.orvix_ai_si_v2_release_quota(uuid, date, integer) to service_role;
```

Account deletion (`delete_orvix_account_data`) would also need to remove the
user's rows, or rely on the `on delete cascade` above.

## Tests

```
deno test --allow-read --no-remote supabase/functions/translate-subtitle-si/
```

`v1_test.ts` locks the v1 requests and replies; `v2_test.ts` covers sign-in,
the quota, the Gemini request, the SSE reply as the app parses it, and that
nothing sensitive is logged. `contract_test.ts` checks the function against
`test/fixtures/ai_subtitles/orvix_managed_v2.json`, the requests and replies
that the app's own tests use, so the two cannot drift apart. They need no
network, environment or project.
Nothing here deploys the function.
