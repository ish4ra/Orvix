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

Present after Phase 1 (pure Dart, not imported by any runtime code):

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

Planned (names provisional until their phase starts): `providers/` (D6),
`translate/` (batching, cache and quota handling), `align/` (D5 anchor
alignment), `render/` (`SinhalaSubtitleLayer`, D4) and an engine facade
behind the kill switch.

Test support: `test/fixtures/subtitles/` (golden files),
`test/ai_subtitles/fakes/` (`ManualTimeSource`, `FakePlaybackClock`).

## Phases

Phases 0 and 1 are in progress. Phases 4 to 7 follow from D2, D4 and D8. The
split of work between Phases 2 and 3 is **provisional** and must be confirmed
before either starts.

- [ ] **Phase 0: foundation.** ZWJ/ZWNJ fix in `SubtitleTextCleanup`; golden
  fixtures; deterministic fakes; legacy parser characterization tests;
  corrected legacy docs; this plan.
- [ ] **Phase 1: core models and parsers.** `lib/ai_subtitles/core` and
  `lib/ai_subtitles/parse`, with unit tests. Not used at runtime.
- [ ] **Phase 2 (provisional): translation pipeline.** Provider interface and
  the D6 providers, batching, cancellation, a cache keyed by
  `transcriptId` + `textKey`, BYOK key storage including D7.
- [ ] **Phase 3 (provisional): source acquisition and alignment.** Transcript
  sources, D5 anchor alignment, `TimingTrust` assignment.
- [ ] **Phase 4: stream-server progressive route** (D8).
- [ ] **Phase 5: player integration.** `SinhalaSubtitleLayer` and
  `PlaybackClock` adapters for MPV and ExoPlayer, D3 soft gate, kill switch
  added (default OFF), forced MPV rule lifted only while V2 is active (D4).
- [ ] **Phase 6: Orvix Managed v2.** Additive `v: 2` Edge Function path with
  per-user quota (D1, D2). V1 behavior unchanged.
- [ ] **Phase 7: legacy retirement.** Remove the legacy engine and the kill
  switch, once the owner approves retirement.
