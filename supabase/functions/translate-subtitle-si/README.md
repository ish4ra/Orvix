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
  1500) cues per UTC day. A batch is charged up front; the cues that were not
  delivered are given back, whether the model left them out, it failed, or the
  app called the request off. Over the limit:
  `429 {"error":"daily_quota","resetAt":"<next UTC midnight>","limit":N}`.
- **Gemini.** `streamGenerateContent?alt=sse` (or `generateContent` for
  `protocol: "json"`), model `ORVIX_AI_SI_V2_MODEL` (default
  `gemini-3.1-flash-lite`), the server key only in the `x-goog-api-key`
  header, the four harm categories at `BLOCK_NONE`, `thinkingLevel: minimal`.
  The prompt is built on the server by `prompt.ts`, a port of the app's
  `PromptBuilder`. A `5xx` or a lost connection is tried once more right away.
  After 20 seconds without a sign of life (45 for `protocol: "json"`, which
  replies in one piece) the request ends as `503 translation_unavailable`, so
  the app can ask again in time. When the app hangs up, so does the function.
- **Rate limits.** `429 {"error":"rate_limited","retryAfterSeconds"}` passes on
  how long Google asks to wait (`RetryInfo` in its reply), or 20 seconds.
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

### Quota storage

`supabase/migrations/20261223120000_ai_sinhala_v2_quota.sql` creates one count
per user and UTC day (`orvix_ai_si_v2_usage`) and the two functions that change
it. Only the service role can call them, no client role can read the counts,
and the rows go with the account (`on delete cascade`). Until the migration is
applied, every v2 translation fails closed with
`503 {"error":"quota_unavailable"}`; v1 is unaffected.

### Deploying v2

No workflow applies the migration or deploys the function. By hand, with the
owner's approval:

1. Apply the migration to the project.
2. Deploy `translate-subtitle-si`. `GEMINI_API_KEY` is the one v1 uses.
3. In the app, signed in, choose *Orvix Managed* in the settings of AI Sinhala
   Engine V2 and run *Test Connection*. It does not charge the quota.

If only the function is deployed, v2 requests are refused and v1 keeps working.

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
