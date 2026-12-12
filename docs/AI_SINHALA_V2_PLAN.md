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
  users run the legacy engine unchanged. It was added in Phase 3
  (`lib/ai_subtitles/v2_engine_preferences.dart`), together with V2's first
  runtime entry point. Its contract:
  - Reading it never writes it. Anything but an explicit `true`, including
    unreadable preferences, means off.
  - While it is off, the MPV player creates nothing from `lib/ai_subtitles/`:
    no controller, clock or layer, and no provider, key or cache access.
    Every legacy AI Sinhala method, field and test is unchanged.
  - It stays off for every user until V2 has been verified on physical
    devices (Phase 6).
- Pre-player-wiring restore point: `develop` at `a590974` (Windows CI fix,
  Phases 0 to 2, no player changes). The player hook is the last Phase 3
  commit on its own, so `git revert` of that one commit removes V2 from the
  player without touching `lib/ai_subtitles/`.
- Pre-Phase-4 restore point: `develop` at `a8034c5` (the Phase 3 merge, before
  any transcript source). Phase 4 is four commits, each revertible on its
  own: alignment and the source resolver; the extraction backends; the
  stream-server patch-script route; and the controller and player wiring.
  Reverting the last one leaves Phase 4's code unused at runtime.
- The legacy engine (`ai_sinhala_subtitle_service.dart` and its player
  wiring) stays in place and working until Phase 7.
- V2 code must build with Legacy iOS Flutter 3.32.8 / Dart 3.8.1: no Dart 3.9+
  syntax such as dot shorthands. New packages need owner approval.

## Module map (`lib/ai_subtitles/`)

Outside `lib/ai_subtitles/` and `test/`, only `lib/screens/player_screen.dart`
imports them (`render/mpv_ai_subtitle_v2.dart`), behind the kill switch.
Phase 4 added one argument to that call: a closure that describes the playing
file, which `MpvAiSubtitleV2.attachIfEnabled` calls only after the kill switch
check.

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

Added in Phase 3:

| Path | Contents |
| --- | --- |
| `schedule/session_state.dart` | `AiSubtitleSessionPhase` (`idle`, `acquiring`, `ready`, `catchingUp`, `degraded`, `stopped`), immutable `AiSubtitleSessionSnapshot`, `AiSubtitleMetrics` (local JSONL events T0–T5 plus `degraded`; every record redacted, and only numbers, booleans and identifier-like strings are written, so no key or cue text can be logged) |
| `schedule/translation_scheduler.dart` | `TranslationScheduler`: EDF over `d_i = (start_i - playhead) / speed`; batch size from `CapacityEstimator` so `estLatency(B) <= d_first - 2 s`, clamped to `[6, maxBatch]` (6–10 when `d_first < 4 s`); 10 min lookahead plus 30 s look-behind, whole title above 3x capacity; 250 ms seek debounce, then batches with no cue within 2 min of the playhead are cancelled and the rest adopted; `(sessionGen, timelineGen)` check on every emission; each validated item committed at once (memory, journal, glossary); missing or rejected items retried up to 3 attempts, the last in a batch of at most 2 in JSON; JSON for the session after 2 malformed line replies; refusals bisected to one cue, retried once with a faithful-fiction note, then left in English; D3 soft gate (3 s) and hard gate (30 s ahead and capacity >= 1.2x); `degraded` on `auth`, `dailyQuota`, `config` (halted) and `offline` (recovers), cached cues stay on screen |
| `v2_engine_preferences.dart` | the kill switch and the V2 settings: `orvix_ai_sub_v2_provider_v1`, `_model_v1`, `_endpoint_v1`, `_tone_v1`, `_hard_gate_v1`, `_dual_sub_v1`, `_cache_budget_mb_v1` (separate from the legacy keys) |
| `render/clocks/media_kit_clock.dart` | `MediaKitClock`: `PlaybackClock` over the MPV player's position, rate, playing and completed streams, interpolated between reports (capped at 1 s), seek detection above 1.5 s |
| `render/sinhala_subtitle_layer.dart` | `SinhalaSubtitleLayer` (D4): ticker-driven, rebuilds only on change, `RepaintBoundary` + `IgnorePointer` + `ExcludeFocus`; `OrvixSubtitle` font, ZWJ conjuncts untouched, italics, top placement, stacked overlaps, user offset, dimmed English while catching up, dual subtitles, auto-hiding status chip with fixed copy per state and `ErrorClass` |
| `ai_subtitle_controller.dart` | `AiSubtitleController`: `attachClock`, `startSession`, `setTranscript` (the entry point for Phase 4 sources), `setUserOffset`, `stop`, `dispose` |
| `render/mpv_ai_subtitle_v2.dart` | `MpvAiSubtitleV2`: what the MPV player screen creates when the kill switch and AI Sinhala are both on |

Added in Phase 4 (`acquire/`):

| Path | Contents |
| --- | --- |
| `acquire/media_context.dart` | `MediaContext`: what is playing (URL, provider URL behind the engine proxy, catalogue ids, release name, stream-engine base, info hash and file index, playhead, duration); `toString` has no URLs |
| `acquire/http_fetch.dart` | `fetchBody`: one per-request client, closed on cancel, size and time limits |
| `acquire/alignment/anchor_aligner.dart` | `AnchorAligner` (D5): text-matched anchors, least squares with scale bounded to [0.94, 1.06] and snapped to 1, 25/23.976 or 23.976/25, median offset; `aligned` with >= 6 anchors and median residual <= 150 ms, `rejected` above 400 ms, otherwise `unverified`; piecewise segments when the offset drifts by more than 300 ms |
| `acquire/sources/transcript_source.dart` | `TranscriptSource` (`cache`, `exact`, `fallback` tiers) and its updates: `FullTranscript`, `CueChunk`, `BitmapTrackDetected`, `SourceFailed` |
| `acquire/sources/cache_source.dart` | the source cache; exact or aligned timing is trusted only for the same file (`fileTag`) |
| `acquire/sources/exact_hash_source.dart` | OpenSubtitles movie hash (local engine `/opensubHash` or two Range reads) and the `opensubtitles-exact` function; only with `moviehash_match` |
| `acquire/sources/torbox_sibling_source.dart` | English subtitle files next to the video in the same torrent or debrid folder |
| `acquire/sources/addon_source.dart` | online transcripts (OpenSubtitles v3, SubDL fallback), `unverified` until aligned |
| `acquire/sources/embedded_progressive_source.dart` | the embedded English text track, extracted in 30 s windows up to 90 s ahead of the playhead, restarted on a seek into an uncovered range; reports bitmap-only English tracks; not used on iOS |
| `acquire/extraction/` | `SrtStreamParser`; `StreamServerBackend` (the progressive route below); `FfmpegKitTailBackend` (Android and macOS) |
| `acquire/source_resolver.dart` | `SourceResolver`: cache first, then exact sources in parallel, online sources after a 600 ms grace (at once when no exact source applies, all came back empty, or the English track is a bitmap); a lower trust never replaces a higher one; anchors from embedded chunks align candidates; an aligned transcript that covers 80 % of the title stops embedded extraction and online sources |
| `acquire/app_sources.dart` | the app's source list for a session (the exact-hash lookup only for signed-in users) |

`AiSubtitleController.startSession(media: ...)` starts the race at once,
alongside loading the settings while the player opens the file. Each resolved
timeline goes to `setTranscript`; Sinhala already translated in the session is
carried to the new timeline by English text, so a timing upgrade translates
nothing twice. The snapshot reports `bitmapTrackDetected`,
`acquisitionExhausted` and `needsManualSync` (an unverified transcript).

Stream-server route (`tools/patch_orvix_stream_server.py`, additive; no existing
route changes): `GET /{infoHash}/{fileIdx}/embedded/{trackId}/progressive.srt`
and `GET /orvix/remote/embedded/{trackId}/progressive.srt?videoUrl=`, both with
`from` and `durationMs`. FFmpeg writes SRT to the response as it reads, and is
killed when the client disconnects. Remote URLs must be public http(s) hosts.
The Windows engine is a pinned prebuilt release and the macOS engine is built
from `tools/patch_macos_stream_engine.py`, so neither has the route until that
engine is rebuilt; until then the client gets a 404 and falls back to the next
backend (FFmpegKit on Android and macOS).

Known limit: the Legacy iOS FFmpegKit stub has neither `executeAsync` nor
`FFmpegKit.cancel`, so `FfmpegKitTailBackend` runs bounded windows (`-t`) and a
cancel stops reading the window and deletes its file instead of killing FFmpeg.
It is never used on iOS.

Still to come: the ExoPlayer clock.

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

Phases 0 to 3 are merged. Phase 4's scope is final (below). Phases 5 to 7
follow from D2, D4 and D8.

- [x] **Phase 0: foundation.** ZWJ/ZWNJ fix in `SubtitleTextCleanup`; golden
  fixtures; deterministic fakes; legacy parser characterization tests;
  corrected legacy docs; this plan.
- [x] **Phase 1: core models and parsers.** `lib/ai_subtitles/core` and
  `lib/ai_subtitles/parse`, with unit tests. Not used at runtime.
- [x] **Phase 2: store, translation contract and providers**.
  `store/` (JSONL translation memory, source cache, LRU index),
  `translate/` (prompt contract, line and JSON protocols, validator, error
  taxonomy, rate governor, glossary, redactor, the three D6 provider
  families with presets), and `secrets/key_vault.dart` (BYOK storage with
  the D7 keychain probe and private-file fallback). Unit tests only; no
  runtime wiring. Not in Phase 2: the batch scheduler, TV key provisioning
  (account sync, LAN QR pairing) and the Edge Function side of Managed v2.
- [x] **Phase 3: scheduler, renderer and MPV hook**. The EDF
  translation scheduler with session state and metrics; `MediaKitClock`,
  `SinhalaSubtitleLayer` and `AiSubtitleController`; the kill switch
  `orvix_ai_sub_engine_v2_v1` (default OFF); and a minimal hook in
  `player_screen.dart` that, only with the switch and AI Sinhala on, mounts
  the layer over MPV and disposes it on close, on choosing another subtitle
  track, on turning subtitles off and on turning AI Sinhala off. No
  transcript source feeds it yet, so with the switch on it shows only the
  status chip while the legacy engine keeps producing subtitles. Not in
  Phase 3: transcript sources, alignment, ExoPlayer, settings UI.
- [ ] **Phase 4: sources and stream-server progressive route** (D5, D8;
  scope final). Restore point `a8034c5`. The `acquire/` modules above; the
  additive progressive route in the stream-server patch script; the
  controller wiring; and one additive argument in `player_screen.dart` (the
  `MediaContext` closure), all behind the kill switch. Not in Phase 4:
  rebuilding the Windows and macOS stream engines with the route, the manual
  sync UI for unverified timing, ExoPlayer, settings UI.
- [ ] **Phase 5: ExoPlayer and gate wiring.** `PlaybackClock` adapter for
  ExoPlayer on the same `SinhalaSubtitleLayer`, D3 gate in the player
  startup, forced MPV rule lifted only while V2 is active (D4).
- [ ] **Phase 6: Orvix Managed v2.** Additive `v: 2` Edge Function path with
  per-user quota (D1, D2). V1 behavior unchanged. Physical-device
  verification before the kill switch default is reconsidered.
- [ ] **Phase 7: legacy retirement.** Remove the legacy engine and the kill
  switch, once the owner approves retirement.
