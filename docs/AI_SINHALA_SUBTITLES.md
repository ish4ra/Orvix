# AI Sinhala subtitles (Beta)

Orvix translates English text subtitles to Sri Lankan Sinhala.

This page describes the **legacy (V1) engine** that ships today, as it is
implemented in `lib/services/ai_sinhala_subtitle_service.dart` and
`lib/screens/player_screen.dart`. Its replacement, the V2 engine, is planned
in [`AI_SINHALA_V2_PLAN.md`](AI_SINHALA_V2_PLAN.md). Until V2 is wired in and
switched on, everything below is what users actually run.

## Where it runs

- AI Sinhala is implemented only in the MPV player screen
  (`player_screen.dart`). The ExoPlayer screen
  (`android_exo_player_screen.dart`) has no AI Sinhala path.
- On Android, `PlayerEnginePreferencesService` routes playback to MPV whenever
  AI Sinhala is enabled, even if the user chose ExoPlayer. Android mobile and
  Android TV therefore use the same MPV path as Windows and macOS.

## How a Sinhala subtitle is prepared

Most entry points translate the **whole subtitle file before playback
starts** and fail closed: if any cue is left untranslated, the attempt fails
rather than playing with gaps. The player screen calls these
`AiSinhalaSubtitleService` methods:

| Method | English source |
| --- | --- |
| `prepareTrustedTranscriptForNativeClock` | an embedded English text track or another trusted transcript, timed to the player's own subtitle clock |
| `prepareGeneratedSinhalaFile` | an OpenSubtitles match on the exact video file hash and size; writes a generated SRT |
| `prepareGeneratedSinhalaFromNativeCalibration` | a downloaded transcript calibrated against cues sampled from the player |
| `prepareGeneratedSinhalaFromOnlineSubtitle` | an online subtitle chosen for the title |

Full-file translation (`_translateEntireSubtitle`) sends batches of 96 cues,
three batches at a time, and halves a batch that fails. During playback the
player also calls `ensureTranslatedAround` (a window around the current
position) and `translateCue` (a single cue).

> Correction: an earlier version of this page said translation uses only a
> sliding window and never translates the whole movie in the background. The
> pre-playback paths above translate the complete file, and playback waits
> for them.

## Translation backend and keys

- The app calls the Supabase Edge Function `translate-subtitle-si`. It
  authenticates with the app's shared guest function token, **not** the
  signed-in user's session.
- The app sends the user's own Gemini API key, read from secure storage by
  `AiTranslationCredentialsService`, in the `X-Orvix-Gemini-Key` header. If no
  key is saved, the app does not call the function and reports
  `gemini_api_key_required`.
- While the user is signed in, that key is also kept in their Orvix account,
  with the debrid connections (`AiTranslationCredentialStore`), so a key
  added on a phone reaches a TV with **Sync now**. It has its own entry there
  and is never mixed with the Engine V2 keys, which go to their provider only.
- The function source in `supabase/functions/translate-subtitle-si/index.ts`
  uses a server-side `GEMINI_API_KEY` secret. It does not read the
  `X-Orvix-Gemini-Key` header and does not check for a signed-in user.
  Whether the deployed function matches this source cannot be confirmed from
  the repository.
- The function accepts either `segments` (up to 120 cues per request) or a
  single `text` cue.

> Correction: an earlier version of this page said the function requires a
> signed-in Orvix account and that no key ever leaves the app. The client
> uses the guest token, and the user's own Gemini key is sent with each
> request.

## Subtitle parsing

`AiSinhalaSubtitleService.parseSubtitleText` is the single parser for SRT,
WebVTT and ASS/SSA. The ExoPlayer screen's external subtitles
(`ExternalSubtitleTrack`) use the same parser. Its behavior against the golden
fixtures in `test/fixtures/subtitles/` is recorded in
`test/ai_subtitles/legacy_parser_characterization_test.dart`. Known gaps:

- Subtitles downloaded for AI translation (`_downloadSubtitle`) are decoded as
  UTF-8 with replacement characters. Windows-1252 text is garbled, and UTF-16
  files produce no cues. `SubtitleTextCleanup.decode`, used by the ExoPlayer
  screen, handles both correctly.
- Exact duplicate cues are kept.
- Cues keep only their start, end and text. Full-cue italics, speaker dashes,
  SDH and lyrics are not classified, and WebVTT `line:` and ASS `\an8`/`\pos`
  positions are discarded.
- ASS `\p1` vector drawings leak through as text such as
  `m 0 0 l 100 0 …`. Sign events are treated as ordinary dialogue.
- `parseSubtitleText` does not remove U+200B or U+2060. Display cleanup in
  `SubtitleTextCleanup.clean` (ExoPlayer and external tracks) removes them
  and, since the ZWJ/ZWNJ fix, keeps U+200C and U+200D, which Sinhala
  conjuncts such as ශ්‍රී and ක්‍ර need.

## Not re-verified in this revision

An earlier version of this page also made these claims. They were not
re-checked against the code when this page was corrected, so treat them as
unverified:

- English subtitles are not rendered while AI Sinhala is on; an English track
  may stay selected only as a hidden timing source.
- Seeking prioritises translation around the new position, and failed windows
  are retried.
- If a downloaded timeline does not match the embedded English cues, the
  embedded track is promoted to the live path.
- Image-based PGS/VobSub tracks can calibrate timing but cannot supply text.
- Choosing a native subtitle or **Off** overrides AI Sinhala for that playback
  session only.
