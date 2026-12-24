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
  - The two engines never run together. While it is on, the MPV player
    keeps the legacy engine off for the whole video, so there is one Sinhala
    layer and each line is paid for once. The player's own subtitles stay on
    screen until V2 has a transcript, and return if V2 cannot run
    (`AiSubtitleController.ownsSubtitles`).
  - It is a device setting. The Orvix account's preference sync never
    uploads or restores it (Phase 6), so turning V2 on for one device never
    turns it on for another.
- Pre-player-wiring restore point: `develop` at `a590974` (Windows CI fix,
  Phases 0 to 2, no player changes). The player hook is the last Phase 3
  commit on its own, so `git revert` of that one commit removes V2 from the
  player without touching `lib/ai_subtitles/`.
- Pre-Phase-4 restore point: `develop` at `a8034c5` (the Phase 3 merge, before
  any transcript source). Phase 4 is four commits, each revertible on its
  own: alignment and the source resolver; the extraction backends; the
  stream-server patch-script route; and the controller and player wiring.
  Reverting the last one leaves Phase 4's code unused at runtime.
- Pre-ExoPlayer restore point: `develop` at `8a5d1ae` (the Phase 4 merge,
  before any ExoPlayer or routing change). Phase 5 is three commits, each
  revertible on its own: `ExoClock` and `ExoAiSubtitleV2` (no app file
  touched); the ExoPlayer screen hook; and the routing and title-screen
  change. Reverting the last one alone stops every route into V2 on
  ExoPlayer and restores the forced-MPV rule and the Windows preflight;
  reverting the screen hook as well removes V2 from ExoPlayer entirely.
- Pre-Phase-6 restore point: `develop` at `c5938de` (the Phase 5 merge,
  before the settings UI, account key sync and the Edge Function `v: 2`
  path). Phase 6 is four commits, each revertible on its own: the Edge
  Function `v: 2` path and its Deno tests (V1 code moved verbatim into
  `v1.ts`); account credential sync and LAN QR key pairing; the V2 settings
  widgets (no app file touched); and the Settings wiring with the legacy
  copy fix. Reverting the last one alone removes every V2 entry from
  Settings; the switch keeps its stored value and stays off unless the user
  turned it on.
- The legacy engine (`ai_sinhala_subtitle_service.dart` and its player
  wiring) stays in place and working until Phase 7.
- V2 code must build with Legacy iOS Flutter 3.32.8 / Dart 3.8.1: no Dart 3.9+
  syntax such as dot shorthands. New packages need owner approval.

## Module map (`lib/ai_subtitles/`)

Outside `lib/ai_subtitles/` and `test/`, three files import them, all behind
the kill switch: `lib/screens/player_screen.dart`
(`render/mpv_ai_subtitle_v2.dart`), `lib/screens/android_exo_player_screen.dart`
(`render/exo_ai_subtitle_v2.dart`, Phase 5) and `lib/screens/details_screen.dart`
(`v2_engine_preferences.dart` only, to read the switch, Phase 5).
Phase 6 adds two more, neither of which plays anything:
`lib/screens/settings_screen.dart` (the V2 entry for the current surface)
and `lib/services/orvix_account_service.dart` (`secrets/ai_credential_sync.dart`
for key sync, and `v2_engine_preferences.dart` to keep the switch local).
Phase 4 added one argument to the MPV call: a closure that describes the
playing file, which `MpvAiSubtitleV2.attachIfEnabled` calls only after the
kill switch check.

Present after Phase 1 (pure Dart):

| Path | Contents |
| --- | --- |
| `core/cancel_token.dart` | `CancelToken`, `CancelTokenSource`, `CancelledException`: cooperative cancellation |
| `core/normalized_cue.dart` | `NormalizedCue`, `CueLine`, `CueFlags`, `normalizeForKey()`, timing-independent SHA-1 `textKey` |
| `core/source_identity.dart` | `TimingTrust` (`exact`, `aligned`, `unverified`), `SourceIdentity`, SHA-256 `transcriptId` |
| `core/coverage_set.dart` | `CoverageSet`: the parts of a title whose lines have been read |
| `core/subtitle_timeline.dart` | `SubtitleTimeline`: sorted cues with interval lookup, overlapping cues stacked in start order; `knownUntil` says how far the lines after a position are known while a track is still being read |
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
| `translate/rate/rate_governor.dart` | `RateGovernor` (RPM/TPM buckets, AIMD concurrency, `Retry-After` pause, circuit breaker that waits 3 s and then longer, up to 30 s, halt on quota/auth/config), `CapacityEstimator` |
| `translate/provider.dart` | `ProviderKind`, `ProviderDescriptor`, `TranslationRequest`, `ItemOk`/`ItemRejected`/`BatchFailed`, `ProbeResult`, `SubtitleTranslationProvider` |
| `translate/provider_config.dart` | `ProviderConfig` (no secrets), `EndpointPolicy` (https, or http only for loopback, RFC 1918 and `*.local`) |
| `translate/provider_registry.dart` | `ProviderRegistry`: presets (OpenRouter, Groq, DeepSeek, Together, Ollama, LM Studio, llama.cpp) and provider factory |
| `translate/providers/http_support.dart` | per-request clients, cancellation, timeout, SSE decoding, redacted tracing |
| `translate/providers/gemini_direct_provider.dart` | BYOK Gemini: SSE streaming, JSON fallback, key in `x-goog-api-key` only |
| `translate/providers/openai_compatible_provider.dart` | `/chat/completions` with SSE or JSON, optional bearer key |
| `translate/providers/orvix_managed_provider.dart` | client side of the `v: 2` Edge Function contract (below) |
| `translate/providers/key_fallback_provider.dart` | `KeyFallbackProvider`: Orvix Managed with the user's own Gemini key behind it. Moves over for the session on `auth`, `config`, `dailyQuota`, `quota_unavailable` or `ai_not_configured`. On a temporary error the own key answers the same request at once, and Orvix Managed is asked again after 30 s, then less often, up to every 5 min (`ManagedSession`); refused lines stay with it |
| `translate/providers/stall_guard.dart` | `StallGuard`: ends a request that has gone quiet (15 s before the first line, 12 s between two, 45 s for a reply in one piece), so its lines can be asked for again in time; a service that needs longer gets longer |
| `translate/app_managed_auth.dart` | `AppManagedAuth`: the app's Orvix sign-in for Orvix Managed, shared by Settings and both players |
| `translate/settings_provider_resolver.dart` | `SettingsProviderResolver`: the provider and key behind the user's settings, one lookup for playback, Settings and Test Connection |
| `secrets/key_vault.dart` | `KeyVault`: `flutter_secure_storage` with read-back check, `0600` private-file fallback (D7), `KeyStorageBackend` |

Added in Phase 3:

| Path | Contents |
| --- | --- |
| `schedule/session_state.dart` | `AiSubtitleSessionPhase` (`idle`, `acquiring`, `ready`, `catchingUp`, `degraded`, `stopped`), immutable `AiSubtitleSessionSnapshot`, `AiSubtitleMetrics` (local JSONL events T0–T5 plus `degraded`; every record redacted, and only numbers, booleans and identifier-like strings are written, so no key or cue text can be logged) |
| `schedule/session_report.dart` | `AiSubtitleReport`: transcript, translator and last problem in fixed words and codes, for the ExoPlayer screen's Playback info and its copied report |
| `schedule/translation_scheduler.dart` | `TranslationScheduler`: EDF over `d_i = (start_i - playhead) / speed`; batch size from `CapacityEstimator` so `estLatency(B) <= d_first - 2 s`, clamped to `[6, maxBatch]` (6–10 when `d_first < 4 s`); 10 min lookahead plus 30 s look-behind, the rest of the title once 10 min of it were watched (2 min with an own key); `updateTimeline` takes over a longer or better timed transcript in place, keeping translations, attempts and running requests; after a seek (250 ms debounce) running batches are only cancelled when the new place needs their slot; `(sessionGen, timelineGen)` check on every emission; each validated item committed at once (memory, journal, glossary); missing or rejected items retried up to 3 attempts, the last in a batch of at most 2 in JSON; JSON for the session after 2 malformed line replies; refusals bisected to one cue, retried once with a faithful-fiction note, then left in English; D3 soft gate (3 s) and hard gate (30 s ahead and capacity >= 1.2x); `degraded` on `auth`, `dailyQuota`, `config` (halted, asked again after 10 min), on `offline` and after 3 batches in a row without a usable line (both recover), cached cues stay on screen |
| `schedule/session_notice.dart` | `SessionNotice`: the few words over the picture (see [A film without gaps](#a-film-without-gaps)), and `aiSubtitleHudText`, the same state in more detail for the subtitle menu |
| `v2_engine_preferences.dart` | the kill switch and the V2 settings: `orvix_ai_sub_v2_provider_v1`, `_model_v1`, `_endpoint_v1`, `_tone_v1`, `_hard_gate_v1`, `_dual_sub_v1`, `_cache_budget_mb_v1` (separate from the legacy keys) |
| `render/clocks/media_kit_clock.dart` | `MediaKitClock`: `PlaybackClock` over the MPV player's position, rate, playing and completed streams, interpolated between reports (capped at 1 s), seek detection above 1.5 s; of a resumed film it says where that goes on until the player is there |
| `render/sinhala_subtitle_layer.dart` | `SinhalaSubtitleLayer` (D4): ticker-driven, rebuilds only on change, `RepaintBoundary` + `IgnorePointer` + `ExcludeFocus`; `OrvixSubtitle` font, ZWJ conjuncts untouched, italics, top placement, stacked overlaps, user offset, dimmed English while catching up, dual subtitles, a chip with the session's notice |
| `ai_subtitle_controller.dart` | `AiSubtitleController`: `attachClock`, `startSession`, `setTranscript` (the entry point for Phase 4 sources), `ownsSubtitles` (whether V2 or the player draws), `setUserOffset`, `stop`, `dispose` |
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
| `acquire/sources/embedded_progressive_source.dart` | the embedded English text track, extracted in windows of 30 s to 2 min, 90 s to 5 min ahead of the playhead, or the whole track where that is cheap; what is at the playhead first after a seek; tries again after a failure instead of ending; never a forced, signs or commentary track, or one with too few lines for the film; reports bitmap-only English tracks; not used on iOS |
| `acquire/extraction/mkv_index_backend.dart`, `matroska.dart` | `MkvIndexBackend`: reads the text subtitles of an MKV with HTTP ranges through the file's own index, so without its video: 3.5 MB instead of 247 MB for a 40-minute episode, all of it within minutes. Not for torrents, other formats, or files whose index leaves the subtitles out |
| `acquire/extraction/` | `SrtStreamParser`; `StreamServerBackend` (the progressive route below); `FfmpegKitTailBackend` (Android and macOS), which has to download the video again |
| `acquire/source_resolver.dart` | `SourceResolver`: cache first, then exact sources in parallel, online sources after a 600 ms grace (at once when no exact source applies, all came back empty, or the English track is a bitmap); a lower trust never replaces a higher one; anchors from embedded chunks align candidates; what is read of an embedded track is handed on once a second; an aligned transcript that covers 80 % of the title stops embedded extraction and online sources, unless the whole track is on its way: its own lines then replace the online ones 20 s ahead of the playhead; a source that found nothing may try again later without anybody waiting for it |
| `acquire/app_sources.dart` | the app's source list for a session (the exact-hash lookup only for signed-in users) |

`AiSubtitleController.startSession(media: ...)` starts the race at once,
alongside loading the settings while the player opens the file. Each resolved
timeline goes to `setTranscript`; Sinhala already translated in the session is
carried to the new timeline by English text, so a timing upgrade translates
nothing twice. The snapshot reports `bitmapTrackDetected`,
`acquisitionExhausted` and `needsManualSync` (an unverified transcript).

### A film without gaps

What keeps a subtitle on screen from the first line to the last, whatever the
network and the translation service do. `test/ai_subtitles/whole_film_test.dart`
plays two-hour films through slow and broken connections, rate limits, outages,
a used up quota and jumps, and checks every line.

1. **One subtitle is always there.** V2 draws a line in Sinhala, or in English
   until its Sinhala arrives. Where it does not know the lines yet (at the
   start, after a jump, when the video comes in too slowly to read ahead) it
   lets go (`ownsSubtitles`), a second before it runs out, and the player shows
   the film's own English track. The player selects that track for this, also
   when the user prefers a language that the film does not have.
2. **The lines are known early.** `MkvIndexBackend` reads a whole track in
   minutes without the video. Where the video has to be read again, a failure
   is retried for as long as the film runs.
3. **They are translated early.** 10 minutes ahead at first, then the rest of
   the title. A resumed film starts where it goes on. A growing transcript
   changes nothing about requests that are under way.
4. **Trouble with the service stays invisible.** A request that goes quiet is
   given up after 15 s and asked for again. The own Gemini key, if there is
   one, answers while Orvix Managed cannot, and for the rest of the session
   once the day's quota is used up. Without one the film goes on in English.
5. **Lines are not paid for twice.** A film costs about as many cues as it has
   lines, and the server only counts what it delivered. The quota is spent in
   the order the lines are spoken, so what it is enough for is one piece.
6. **Nothing is said about all this over the picture**, except: "preparing"
   for up to 8 seconds at the start, and a reason why there is no Sinhala,
   once, for 8 seconds of watched film. A reason that may pass by itself is
   only given after 30 seconds without Sinhala. How far ahead the translation
   is stands in the subtitle menu and in Playback info.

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
`FFmpegKit.cancel`, so `FfmpegKitTailBackend` runs bounded windows and a cancel
stops reading the window and deletes its file instead of killing FFmpeg. The
bound is `-to` on the output: with `-t` on the input FFmpeg reads on to the end
of the film. It is never used on iOS.

Added in Phase 5:

| Path | Contents |
| --- | --- |
| `render/clocks/exo_clock.dart` | `ExoClock`: `PlaybackClock` over the native ExoPlayer's 500 ms state reports (`ExoClockSnapshot`, `ExoClockSource`, `ExoPlayerClockSource`); extrapolates at the playback rate while playing and not buffering, at most 750 ms of wall time past a report; freezes on pause, buffering and end; ignores value changes without a new report (cues, tracks); seek detection above 1.5 s; `bind`/`bindPlayer` follow the replacement player of a retried stream |
| `render/exo_ai_subtitle_v2.dart` | `ExoAiSubtitleV2`: what the ExoPlayer screen creates when the kill switch and AI Sinhala are both on; same gate, media context and `SinhalaSubtitleLayer` as `MpvAiSubtitleV2`, plus `bindPlayer` and `setOffset` |

Added in Phase 6:

| Path | Contents |
| --- | --- |
| `secrets/ai_credential_sync.dart` | `AiSubtitleKeySlots` (the KeyVault slots that sync with the Orvix account: Gemini, custom and the cloud OpenAI-compatible presets; the Ollama, LM Studio and llama.cpp presets never sync) and `AiSubtitleCredentialStore` over `KeyVault` |
| `secrets/provider_choice_store.dart` | the chosen provider, its model and its address, synced as one entry next to the keys, so a device that gets a key also uses it; never an address on the device itself |
| `secrets/lan_key_pairing_server.dart` | `LanKeyPairingServer`: a one-shot LAN page (private IPv4 only) where a phone on the same network enters a provider key for the TV; 6-digit PIN compared in constant time, 2-minute expiry, lock after 5 wrong PINs, 16 KB body limit; the key goes straight to `KeyVault`, from there to the Orvix account like any other key when signed in, and is never logged |
| `ui/shared/ai_subtitle_v2_surface.dart` | `AiSubtitleV2Surface` (phone, desktop, TV), so each surface gets its own widgets |
| `ui/shared/ai_subtitle_v2_settings_controller.dart` | `AiSubtitleV2SettingsController`: engine switch, provider, endpoint and model, keys (save, remove, account sync, pairing), Test Connection (latency or a fixed, key-free message), tone, startup gate, dual subtitles, signs and lyrics (stored only; the engine does not use them yet), cache size and clear |
| `ui/phone/ai_subtitle_v2_phone_settings.dart` | Phone entry (switch and settings link) and page |
| `ui/desktop/ai_subtitle_v2_desktop_settings.dart` | Desktop entry and page, with local endpoints (marked experimental) and a badge that says where the key is stored, including the private-file fallback |
| `ui/tv/ai_subtitle_v2_tv_settings.dart` | TV entry tiles and a DPAD-only page: account sync, LAN QR pairing with PIN and countdown, no typing with the remote |

Server side (`supabase/functions/translate-subtitle-si/`): `index.ts` routes
a JSON body with `v: 2` to `v2.ts` and everything else to `v1.ts`, which is
the previous `index.ts` handler moved verbatim. See that folder's
`README.md` for the `v: 2` errors, quota and environment.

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
`{v: 2, probe: true}` is a credentials check. The server side is in the
repository since Phase 6 but is **not deployed**. Its per-user quota needs the
migration `20261223120000_ai_sinhala_v2_quota.sql`, which is not applied either
and needs owner approval; until it is, `v: 2` fails closed with
`quota_unavailable`, and V1 is unaffected. The function's `README.md` has the
steps.

Until then, playback with Orvix Managed selected uses the Gemini key the user
saved for AI Sinhala, if there is one (the V2 `provider.gemini` slot, else the
legacy key). That key goes to Google only, never to Orvix. Without one, the
English transcript stays on screen and a notice says once what to do.

## Phases

Phases 0 to 5 are merged. Phase 6's scope is final (below). Phase 7 follows
from D8.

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
- [x] **Phase 4: sources and stream-server progressive route** (D5, D8). Restore point `a8034c5`. The `acquire/` modules above; the
  additive progressive route in the stream-server patch script; the
  controller wiring; and one additive argument in `player_screen.dart` (the
  `MediaContext` closure), all behind the kill switch. Not in Phase 4:
  rebuilding the Windows and macOS stream engines with the route, the manual
  sync UI for unverified timing, ExoPlayer, settings UI.
- [x] **Phase 5: ExoPlayer integration** (D4). Restore point
  `8a5d1ae`. All of it behind the kill switch, which stays off:
  - `ExoClock` and `ExoAiSubtitleV2` (above). No Kotlin change: the native
    player already draws into a Flutter texture and reports its state
    every 500 ms.
  - `AndroidExoPlayerScreen` takes `allowAiSinhalaV2` (default false) and
    `aiSourceUrl`. Only with it, the switch and AI Sinhala on does the screen
    create `ExoAiSubtitleV2`. The V2 layer then takes the place of the
    player's own subtitles (dual subtitles are drawn by the V2 layer), the
    subtitle delay is forwarded, and the engine is disposed on close.
    Picking an embedded track, a subtitle file, an OpenSubtitles result or
    Off removes V2 and restores the native subtitles; the subtitle menu then
    offers AI Sinhala again. Automatic subtitle selection is skipped while V2
    shows subtitles.
  - `PlayerEngineRouter.choose` takes `aiSinhalaV2Enabled` (default false).
    With AI Sinhala on and V2 off, MPV is forced as before; with both on,
    the product's own choice applies (Android TV Auto stays on ExoPlayer).
  - The title screen reads the switch only when AI Sinhala is on, passes it
    to the router and to the ExoPlayer screen (also on the MPV -> ExoPlayer
    fallback, which V2 allows with AI Sinhala on), and skips the legacy
    blocking Windows preflight while V2 is on.
  Not in Phase 5: the D3 startup gate in either player (the controller's
  `startGate()` exists but no player waits on it yet), sibling subtitle URLs
  from the title screen, settings UI.
  Later additions: the cloud library follows the same routing. In the
  ExoPlayer screen the player's own subtitles stay until V2 has a transcript.
  Its subtitle menu shows what V2 is doing, can start it or try again, and
  can hand it an online English subtitle to translate for this film.
- [ ] **Phase 6: Orvix Managed v2, key provisioning and settings** (D1, D2,
  D7; scope final). Restore point `c5938de`. The kill switch stays off:
  - Edge Function: additive `v: 2` path (signed-in users only, per-user
    daily cue quota, Gemini SSE streamed as `id|si` lines, refund of what
    was not sent) with Deno tests for both paths. V1 code is moved
    verbatim and answers old clients (v0.7.9, v0.7.10-beta.4) exactly as
    before. Not deployed; no migration applied.
  - Account credential sync: V2 provider keys and the choice of provider
    join the existing Orvix account credential sync (fingerprints in state,
    whole set saved, unknown keys kept). The kill switch is excluded from
    preference sync, and so is the provider, which travels with the keys.
  - LAN QR key pairing for TV (above).
  - Settings: one-tap "AI Sinhala Engine V2" switch and a V2 settings page,
    separate widgets for phone, desktop and TV, next to the unchanged legacy
    AI Sinhala toggle. The legacy copy no longer says AI Sinhala is limited
    to Free P2P or uses the user's own Gemini quota: the title screen does
    not limit it to Free P2P, and the function source translates with the
    server's key (see `AI_SINHALA_SUBTITLES.md`).
  Not in Phase 6: deploying the function, the quota migration, the D3
  startup gate in the players, applying the signs and lyrics settings,
  flipping the kill switch default.

  Before the kill switch default is reconsidered, verify on physical
  devices (switch on, then off again, on each):
  - [ ] Android phone (MPV and ExoPlayer): Settings switch, provider and
    key, Test Connection, a Free P2P and a debrid title with V2 subtitles,
    switch off returns to the legacy engine from the next video.
  - [ ] Android TV: DPAD reaches every V2 control; key from the account;
    key by LAN QR pairing from a phone (right PIN, wrong PIN lockout,
    expiry); ExoPlayer Auto with V2 on.
  - [ ] Windows: keychain storage, local endpoint (Ollama or LM Studio),
    cache size and clear.
  - [ ] macOS (unsigned Apple Silicon): the private-file badge appears when
    the keychain is unavailable, and the key still works.
  - [ ] Legacy iOS (Flutter 3.32.8): builds and opens Settings.
  - [ ] A v0.7.9 or v0.7.10-beta.4 client still translates through V1
    after the function is deployed.
  - [ ] Orvix Managed v2 after deployment and the approved quota migration:
    Test Connection, translation, and the daily quota message.
- [ ] **Phase 7: legacy retirement.** Remove the legacy engine and the kill
  switch, once the owner approves retirement.
