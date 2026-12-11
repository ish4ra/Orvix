# AI Sinhala subtitle engine V2: engineering plan

This is the shared record of the V2 decisions and phases. Update it in the
same PR as any change to scope or status. The legacy engine it replaces is
described in [`AI_SINHALA_SUBTITLES.md`](AI_SINHALA_SUBTITLES.md).

## Locked decisions (D1–D8)

Approved by the project owner. Change them only with the owner's approval.

| ID | Decision |
| --- | --- |
| D1 | **Orvix Managed v2** for signed-in users, with a daily cue quota per user. Guests, and signed-in users beyond their quota, use their own key (BYOK). |
| D2 | Edge Function V1 (`translate-subtitle-si`) stays untouched for old clients (v0.7.9, v0.7.10-beta.4). A separate request path marked `v: 2` is added in Phase 6. |
| D3 | Soft startup gate by default: wait at most 3 s, then play with dimmed English and a loading chip while Sinhala arrives. An optional setting, "Always wait for Sinhala", keeps the hard gate. |
| D4 | One Flutter `SinhalaSubtitleLayer` driven by a `PlaybackClock` for both MPV and ExoPlayer. The rule that forces AI Sinhala onto MPV is removed only while V2 is active (wired in Phase 5). |
| D5 | External transcripts are accepted when anchor-aligned with a median residual of 150 ms or less. Online transcripts that cannot be verified are still shown, with a manual Sync chip. |
| D6 | Launch providers: Orvix Managed v2, direct Gemini (BYOK) and any OpenAI-compatible endpoint (cloud, or local Ollama, LM Studio, llama.cpp). Google Cloud Translate is deferred to a fallback for model refusals. |
| D7 | TV keys are provisioned through the existing Orvix account credential sync, or by local LAN QR pairing. On unsigned Apple Silicon Macs, probe the keychain; if it is unavailable, fall back to a private `0600` file and say so in the UI. |
| D8 | Approved: a progressive stream-server route (Phase 4); external text subtitles only on iOS, including Legacy iOS on Dart 3.8.1; legacy AI code kept behind the kill switch `orvix_ai_sub_engine_v2_v1` (default OFF) until Phase 7. |

## Rollback safety

- Every phase is a small PR off `develop` that can be reverted on its own.
  It must not edit unrelated runtime code.
- The kill switch `orvix_ai_sub_engine_v2_v1` defaults to **OFF**. With it off,
  users run the legacy engine unchanged. It does not exist in code yet: it
  arrives with the first PR that gives V2 a runtime entry point, and nothing
  in V2 may run before then.
- The legacy engine (`ai_sinhala_subtitle_service.dart` and its player
  wiring) stays in place and working until Phase 7.
- V2 code must build with Legacy iOS Flutter 3.32.8 / Dart 3.8.1: no Dart 3.9+
  syntax such as dot shorthands. New packages need owner approval.

## Module map (`lib/ai_subtitles/`)

Nothing outside `lib/ai_subtitles/` and `test/` imports these modules yet.

Present after Phase 1 (pure Dart):

| Path | Contents |
| --- | --- |
| `core/cancel_token.dart` | `CancelToken`, `CancelTokenSource`, `CancelledException`: cooperative cancellation |
| `core/normalized_cue.dart` | `NormalizedCue`, `CueLine`, `CueFlags`, `normalizeForKey()`, timing-independent SHA-1 `textKey` |
| `core/source_identity.dart` | `TimingTrust` (`exact`, `aligned`, `unverified`), `SourceIdentity`, SHA-256 `transcriptId` |
| `core/subtitle_timeline.dart` | `SubtitleTimeline`: sorted cues with interval lookup, overlapping cues stacked in start order |
| `core/playback_clock.dart` | `PlaybackClock` interface and sealed `ClockEvent` types (seek, rate change, play state, track change, ended) |
| `parse/text_decoder.dart` | BOM sniffing (UTF-8, UTF-16LE/BE); UTF-8 with a Windows-1252 fallback above 0.5 % U+FFFD |
| `parse/srt_parser.dart` | tolerant SRT parser |
| `parse/vtt_parser.dart` | WebVTT parser (skips `NOTE`/`STYLE`/`REGION`, reads `line:` for top placement) |
| `parse/ass_parser.dart` | `Format:`-aware ASS/SSA parser (drops comments and `\p` drawings, classifies italics, top and signs) |
| `parse/cue_normalizer.dart` | `CueNormalizer`: one entry point from file bytes or text to `List<NormalizedCue>` |

Added in Phase 2:

| Path | Contents |
| --- | --- |
| `store/store_files.dart` | safe path segments, `titleKeyFor()`, atomic temp-file + rename writes, directory sizes |
| `store/translation_journal.dart` | `TranslationJournal`: append-only JSONL memory at `<root>/<titleKey>/tm.<target>.<providerModelHash>.<promptVersion>.jsonl`, records `{k, c, si, t}`; lookup by `(textKey, ctxHash)`, then `textKey`, then (optionally, read-only) older model/prompt journals; torn last line cut off on load |
| `store/source_cache.dart` | `SourceCache`, `SourceCacheEntry`, `AlignmentParams`: normalized English cues, `TimingTrust` and alignment at `<root>/<titleKey>/sources/<transcriptId>.json` |
| `store/cache_index.dart` | `CacheIndex`: `<root>/index.json` LRU over whole title folders, 150 MB default budget, never evicts the active title; evict one title, clear all |
| `translate/glossary.dart` | `Glossary`: bounded name → Sinhala glossary learned from accepted batches (stem co-occurrence), plus pinned entries |
| `translate/redactor.dart` | `Redactor`: masks registered secrets, `key=`-style query values, auth headers and debrid query strings |
| `translate/contract/prompt_builder.dart` | `PromptBuilder` (stable system prompt, `TranslationTone.spoken`/`formal`, source-language tag), `PromptContext`, `SpeakerDashDecomposer` (`17a`/`17b`), protocol escaping, 1200-character cap, `kPromptVersion` |
| `translate/contract/line_protocol.dart` | `LineProtocolParser`: incremental `<id>\|<Sinhala>` parser for streamed chunks |
| `translate/contract/json_protocol.dart` | `JsonProtocolParser` (strict JSON fallback), `ResponseProtocolSelector` (JSON after 2 malformed line replies) |
| `translate/validation/error_taxonomy.dart` | `ErrorClass`, `ClassifiedError`, `TranslationFailure`, `ErrorClassifier` (HTTP status/body, `Retry-After`, Gemini `retryDelay`, refusals, network errors) |
| `translate/validation/cue_validator.dart` | `CueValidator`: the ten per-item checks; good items commit even when others fail |
| `translate/rate/rate_governor.dart` | `RateGovernor` (RPM/TPM buckets, AIMD concurrency, `Retry-After` pause, circuit breaker, halt on quota/auth/config), `CapacityEstimator` |
| `translate/provider.dart` | `ProviderKind`, `ProviderDescriptor`, `TranslationRequest`, `ItemOk`/`ItemRejected`/`BatchFailed`, `ProbeResult`, `SubtitleTranslationProvider` |
| `translate/provider_config.dart` | `ProviderConfig` (no secrets), `EndpointPolicy` (https, or http only for loopback, RFC 1918 and `*.local`) |
| `translate/provider_registry.dart` | `ProviderRegistry`: presets (OpenRouter, Groq, DeepSeek, Together, Ollama, LM Studio, llama.cpp) and provider factory |
| `translate/providers/http_support.dart` | per-request clients, cancellation, timeout, SSE decoding, redacted tracing |
| `translate/providers/gemini_direct_provider.dart` | BYOK Gemini: SSE streaming, JSON fallback, key in `x-goog-api-key` only |
| `translate/providers/openai_compatible_provider.dart` | `/chat/completions` with SSE or JSON, optional bearer key |
| `translate/providers/orvix_managed_provider.dart` | client side of the `v: 2` Edge Function contract (below) |
| `secrets/key_vault.dart` | `KeyVault`: `flutter_secure_storage` with read-back check, `0600` private-file fallback (D7), `KeyStorageBackend` |

Still to come: `align/` (D5 anchor alignment), the translation scheduler
that drives the store, providers, validator and governor, `render/`
(`SinhalaSubtitleLayer`, D4) and an engine facade behind the kill switch.

Test support: `test/fixtures/subtitles/` (golden files),
`test/ai_subtitles/fakes/` (`ManualTimeSource`, `FakePlaybackClock`).

### Orvix Managed `v: 2` contract (client side)

`POST translate-subtitle-si` with `Authorization: Bearer <user JWT>` and the
public `apikey`, body
`{v: 2, target, tone, sourceLanguage, protocol: "lines", metadata, glossary, before: [{en, si}], after: [en], items: [{id, en}]}`.
The server builds the prompt and uses the Orvix key; the client never sends
a user key. Reply `text/event-stream`: each `data:` is one `<id>|<Sinhala>`
line; `event: error` carries `{error, status, retryAfterSeconds}`;
`event: done` may carry `{finishReason}`; `data: [DONE]` ends it. A body
`{v: 2, probe: true}` is a credentials check. The server side is Phase 6.

## Phases

Phases 0 and 1 are merged. Phase 2's scope is final (below). Phases 4 to 7
follow from D2, D4 and D8. The scope of Phase 3 is **provisional** and must be
confirmed before it starts.

- [x] **Phase 0: foundation.** ZWJ/ZWNJ fix in `SubtitleTextCleanup`; golden
  fixtures; deterministic fakes; legacy parser characterization tests;
  corrected legacy docs; this plan.
- [x] **Phase 1: core models and parsers.** `lib/ai_subtitles/core` and
  `lib/ai_subtitles/parse`, with unit tests. Not used at runtime.
- [ ] **Phase 2: store, translation contract and providers** (scope final).
  `store/` (JSONL translation memory, source cache, LRU index),
  `translate/` (prompt contract, line and JSON protocols, validator, error
  taxonomy, rate governor, glossary, redactor, the three D6 provider
  families with presets), and `secrets/key_vault.dart` (BYOK storage with
  the D7 keychain probe and private-file fallback). Unit tests only; no
  runtime wiring. Not in Phase 2: the batch scheduler, TV key provisioning
  (account sync, LAN QR pairing) and the Edge Function side of Managed v2.
- [ ] **Phase 3 (provisional): source acquisition, alignment and
  scheduling.** Transcript sources, D5 anchor alignment, `TimingTrust`
  assignment, and the translation scheduler over the Phase 2 modules.
- [ ] **Phase 4: stream-server progressive route** (D8).
- [ ] **Phase 5: player integration.** `SinhalaSubtitleLayer` and
  `PlaybackClock` adapters for MPV and ExoPlayer, D3 soft gate, kill switch
  added (default OFF), forced MPV rule lifted only while V2 is active (D4).
- [ ] **Phase 6: Orvix Managed v2.** Additive `v: 2` Edge Function path with
  per-user quota (D1, D2). V1 behavior unchanged.
- [ ] **Phase 7: legacy retirement.** Remove the legacy engine and the kill
  switch, once the owner approves retirement.
