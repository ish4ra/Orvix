# Orvix Changelog

This file tracks user-visible changes to Orvix. Entries from v0.5.8 onward were reconciled with the tagged source and the published GitHub Release notes. Dates are GitHub Release publication dates (UTC). Versions with an `-alpha` or `-beta` suffix are **prereleases**. v0.7.8 was also published as a prerelease; every other version without a suffix is a stable release. Prerelease lines are summarized as one entry; each prerelease's own notes are on its GitHub Release.

## v0.7.10-beta.9 — public beta (prerelease), 2026-12-25

**Prerelease, Android only** (Android Mobile and Android TV). v0.7.9 remains the current stable release.

- **Translate full subtitle before playing (AI Sinhala Engine V2, new option, default off):** the film waits until its whole subtitle is translated and saved, then starts by itself. After that you can jump anywhere and Sinhala is there at once, with no further requests. It works in the ExoPlayer and the MPV player.
- **The wait:** a calm black screen shows how many lines are done. *Play now* starts with what is ready and translates the rest while you watch; *Cancel* leaves. A film can take several minutes the first time. The same file starts at once the next time, and a cancelled one goes on where it stopped.
- **If something is in the way:** at the daily limit, without a sign-in or key, or when only a part of the subtitle can be read, the screen says so and offers *Play with what's ready*.
- **Where to find it:** in the settings of AI Sinhala Engine V2, under *Subtitles* on Android TV. AI Sinhala subtitles and the V2 engine must be on as well. With the option off, V2 translates while you watch, as before.

## v0.7.10-beta.8 — public beta (prerelease), 2026-12-25

**Prerelease, Android only** (Android Mobile and Android TV). v0.7.9 remains the current stable release.

- **Android TV look:** a richer lime (`#ADFF00`) and the full official Orvix logo in the side menu, About and Account. Buttons, tabs and menus are slim and compact, and the Home hero and details page are calmer. The source picker fits all its filters on one line and shows more sources at once.
- **MPV player on Android TV:** the controls now match the ExoPlayer controls and can be reached with the remote. Up or Down shows them and starts on Play. Audio and subtitles, speed, picture size, *Skip intro* and *Up next* all work with the D-pad.
- **AI Sinhala Engine V2 (opt-in Beta, still default off), the whole film without gaps:** V2 reads the subtitle track of an indexed MKV directly, without downloading the video a second time. It translates 10 minutes ahead at first, and the rest of the film in the background once you keep watching. While a line is still being translated, its English subtitle shows instead of an empty screen.
- **Quieter AI Sinhala V2:** one short *preparing* notice at the start replaces the "ready" banner that kept coming back. If there will be no Sinhala, V2 says why once. Details stay in the subtitle menu and *Playback info*.
- **AI Sinhala V2 when the translation service has trouble:** a request that does not answer is given up after 15 seconds, and your own saved Gemini key takes over when there is one. Orvix's translation function (`v2.ts`) is changed to count only delivered lines against the daily quota; this takes effect when the function is redeployed on the server.
- **Gemini key from phone to TV:** the Orvix account store now keeps every AI key name, so a key saved on the phone can reach the TV with *Sync now*. If the account has no Gemini key, *Sync now* on the TV says so and explains how to add one. Open Orvix on the phone once before pressing *Sync now* on the TV.

## v0.7.10-beta.7 — public beta (prerelease), 2026-12-23

**Prerelease, Android only** (Android Mobile and Android TV). v0.7.9 remains the current stable release.

- **Gemini key from phone to TV:** the Gemini key saved in Settings now syncs with your Orvix account, so *Sync now* on the TV brings it over. The provider chosen for AI Sinhala Engine V2 follows it. *Sync now* names the AI keys it copied, uploaded or could not save, and Settings shows them without a restart. Both devices need this version.
- **AI Sinhala Engine V2 (opt-in Beta, still default off):** when no Sinhala appears, the status now stays on screen and says why, instead of "preparing". When Orvix's own translation service keeps failing, V2 moves to your saved Gemini key. It renews an expired sign-in after a long standby. *Playback info* shows the transcript, the translation service and the last problem. V2 also needs *AI Sinhala subtitles* to be on, and its switch now says so.
- **Embedded subtitles with V2:** reading them no longer downloads the rest of the film in the background, one damaged frame no longer hides every track, and new lines reach the player in time.
- **Phone QR pairing for AI keys:** the TV's code uses the home network address instead of a Wi-Fi Direct or VPN address.
- **Android TV look:** true black (`#000000`) backgrounds and panels for OLED and Mini-LED screens, one lime accent, flat buttons that turn solid lime when focused, a single lime ring on posters and rows, and one icon family in the menu, settings and player. Remote navigation is unchanged, and phones and tablets keep their look.

## v0.7.10-beta.6 — public beta (prerelease), 2026-12-22

**Prerelease.** v0.7.9 remains the current stable release.

- **Android TV playback (ExoPlayer):** a cloud stream that drops mid-film reconnects at the same position and keeps speed, audio, subtitles, timing and pause. The read-ahead buffer is larger and limited to half of the app's memory. Skipping with the remote resumes sooner.
- **Android TV controls:** Skip Intro and Next Episode take one press of OK, with a countdown to the next episode that Back dismisses. The player shows the clock and end time, quality, HDR and audio badges, and a time bubble while scrubbing. It adds subtitle timing and start from the beginning, and supports the CC, audio, info, next and stop keys.
- **Video output setting (Android TV, default Standard):** *Direct* can show HDR10 and Dolby Vision on TVs that support them.
- **Audio the device cannot decode:** the player says so and offers MPV, where before the film played without sound.
- **AI Sinhala Engine V2 (opt-in Beta, still default off):** V2 and the earlier engine no longer run at the same time in the MPV player, which caused double subtitles and extra translation requests. V2 uses your saved Gemini key when Orvix's own translation service is not available. The film's own subtitles stay until Sinhala is ready. In ExoPlayer the subtitle menu shows its status, can start it or try again, and can translate a chosen online English subtitle.
- **Cloud library:** with V2 on, films opened from the cloud library follow the same player choice as the title screen.
- Android phones and tablets keep MPV as the default player. The Windows installer and macOS app are still not code signed or notarized.

## v0.7.10-beta.5 — public beta (prerelease), 2026-12-16

**Prerelease.** v0.7.9 remains the current stable release.

- **AI Sinhala Subtitle Engine V2 (opt-in Beta, default off):** Phases 0–6 behind a one-tap Beta switch in Settings. Providers: Direct Gemini with your own key, OpenAI-compatible or local LLM endpoints, and Orvix Managed v2 with SSE streaming. Adds an EDF scheduler, a text-keyed JSONL resume cache, sparse-anchor alignment, and a unified Flutter Sinhala subtitle layer that lets Android TV and Android Mobile use native ExoPlayer. Also adds TV account sync, LAN QR pairing, and an unsigned macOS KeyVault fallback. With the switch off, AI Sinhala behaves as in v0.7.10-beta.4.
- **Sinhala text:** subtitle cleanup (`SubtitleTextCleanup`) keeps ZWJ / ZWNJ, so Sinhala conjuncts render correctly in ExoPlayer and in external subtitle tracks.
- **Free P2P fast start:** recalibrated swarm-health ranking, deduplication of the same info-hash across providers with merged trackers, progressive non-blocking source loading on phones and desktop, and an earlier desktop live probe with a strict per-batch time budget.
- **Control Center:** Dashboard V2 with a backend preflight check and deploy runbook.
- **Watch Party:** Phase 1 and navigation groundwork. Compiled out of every release build unless built with `--dart-define=ORVIX_WATCH_PARTY=true`.
- **Build, CI and dependencies:** 7-Zip `unzip` shim for Flutter setup on newer Windows runners, a faster macOS Intel stream engine build from pinned Boost headers and OpenSSL, Go 1.27 in CI, hardened `renovate.json` rules, and updated docs and `THIRD_PARTY_NOTICES.md`.
- The Windows installer and macOS app are still not code signed or notarized.

## v0.7.10-beta.4 — public beta (prerelease), 2026-10-14

**Prerelease.** v0.7.9 remains the current stable release. v0.7.10-beta.1 to beta.3 were private test builds and were never published. Full notes: [`docs/release-notes/v0.7.10-beta.4.md`](docs/release-notes/v0.7.10-beta.4.md).

- Android TV plays in ExoPlayer (Media3) by default; MPV stays available as a manual choice. Android phones and tablets keep MPV as the default and can choose ExoPlayer in Settings.
- ExoPlayer startup waits for real playback progress instead of a fixed timeout. Failures show *Try MPV*, *Retry* and *Details*, and the subtitle menu reports each track's real format (SRT, ASS, PGS, VobSub).
- Android TV redesign: navigation with distinct focus and selection, source picker, player controls and buffering states, full-bleed launcher banner and Continue Watching cards.
- Rebuilt update checker on every platform, using the public GitHub release list without an account. Stable releases are offered at startup; betas only through **Settings › App updates › Check for updates**. *Later* is remembered for 24 hours per version, and a failed check says so instead of reporting "up to date". On Android TV the update banner can be reached with the remote, and Android checks a downloaded APK before opening the installer.
- Phone QR scanner for TV sign-in explains its camera use, recovers from camera start failures, and keeps *Enter TV code* available.
- Provider credential sync between phone and TV reports what happened without showing keys. Clouds › TorBox on Android TV can restore the TorBox connection from the Orvix account.
- Windows, macOS, iPhone and iPad mainly receive the new update checker. The Windows installer and macOS app are not code signed or notarized.

## v0.7.9 — stable, 2026-10-11

Stable release after the v0.7.9-beta.1 to beta.69 prereleases (beta.70 and beta.71 were private draft builds).

- **iPhone and iPad:** unsigned sideload IPAs in two builds: Modern (iOS 15.5 or later, also listed in the AltStore / SideStore source `store.json`) and Legacy (iOS 12 or later, built with an older Flutter toolchain). Built-in Free P2P is not available on iOS.
- **Accounts:** Android TV sign-in by QR code approved from the phone app, or with a TV code; in-app password recovery with a six-digit code; password change; permanent account deletion; cloud and debrid provider credentials can sync between devices through the Orvix account.
- **Android TV:** rebuilt TV interface with D-pad navigation and focus fixes.
- **Free P2P:** live-first source selection that no longer auto-picks a torrent that failed its probe, respects Source Priority, and falls back within bounds after a failed start; Android playback reliability fixes.
- **Android playback:** MPV is the Auto player on Android Mobile and Android TV; ExoPlayer stays an explicit choice. Android Mobile restores native subtitle rendering (including PGS through a full libmpv build), adds video resize modes, and crops black bars encoded into the video.
- **Playback:** skip-intro and recap segments from IntroDB in the MPV and ExoPlayer players, with a setting.
- **AI Sinhala:** translation is opt-in, and users can supply their own Gemini API key.
- **Windows:** reliable player Back, Escape and fullscreen; layouts that stay usable in narrow windows; stale P2P cache cleanup; bundled FFmpeg is the static LGPL build from BtbN.
- **Android Mobile:** universal and ABI-specific APKs install over each other.
- **Updates:** the updater version follows the installed build, update downloads can be cancelled, and Android update downloads resume after background disconnects.
- **Community:** Support Orvix page with supporters and community links.
- **Privacy:** usage analytics and crash diagnostics (random installation and session IDs, app version, platform and device type, language, and a country code the backend resolves) feed the owner's private analytics Control Center, as described in [`PRIVACY.md`](PRIVACY.md). Error text is redacted before it is sent. There is no in-app switch to turn analytics off yet.
- The Windows installer and portable ZIP are not code signed.

## v0.7.8 — icon correction (published as a prerelease), 2026-09-26

- Icon-only corrective build of v0.7.7, first published as `v0.7.7-beta`. The app icon ends cleanly at its rounded border with transparent outer corners. Windows, Android Mobile, Android TV and macOS icon assets were regenerated from the corrected artwork, and CI checks the transparent corners before packaging.
- Only the icon assets and release and update metadata changed.

## v0.7.7 — stable, new Orvix branding, 2026-09-26

Stable release promoted from v0.7.6-beta.45.

- New Orvix app icon and wordmark on every platform: Windows EXE, installer and shortcut icons; Android Mobile launcher and adaptive icons; Android TV launcher icon and 16:9 banner; macOS AppIcon set.
- Includes the v0.7.6 beta line below. Playback, P2P, debrid, subtitle and AI Sinhala behaviour are otherwise those of v0.7.6-beta.45.
- Platforms: Windows x64 installer and portable ZIP; Android Mobile universal APK plus arm64-v8a, armeabi-v7a and x86_64 APKs; Android TV APK; macOS app ZIP.

## v0.7.6-beta.1 to beta.45 — beta line (prereleases), 2026-09-21 to 2026-09-25

There is no v0.7.6 stable release; these changes reached stable users in v0.7.7.

- Continue Watching redesigned as wide information cards with a poster panel, episode or year, and a progress bar with watched percentage.
- Real-Debrid and Premiumize cloud providers alongside PikPak and TorBox.
- The Orvix media engine (Go) and the native stream server prepare cloud, debrid and P2P media before the player opens; Windows debrid playback goes through the Orvix stream engine.
- AI Sinhala prepares a complete Sinhala SRT from the exact media's embedded English subtitle before playback, instead of translating cues live. TorBox subtitle files from the same torrent are used before external fallbacks.
- Mouse-friendly horizontal rail controls and a native Windows updater helper.

## v0.7.5 — stable, 2026-09-21

First stable release after the v0.7.3 alpha, v0.7.4 alpha and v0.7.5 beta lines; promoted from v0.7.5-beta.19.

- Free P2P ranks sources by live playability from sustained multi-window swarm probes, not by resolution alone. A successfully probed torrent stays warm briefly and is handed straight to playback.
- Explicit wrong-year and wrong-episode source matches are filtered out.
- Windows: local-P2P player exit is serialized to avoid native teardown races. In-app updates use a detached handoff helper that waits for Orvix to exit, verifies the installation and relaunches the installed build.
- Android Mobile and Android TV gain the signed in-app APK update path.
- Android TV gets its own remote-first screens, including a full-screen source browser, and a native ExoPlayer (Media3) playback path. Android playback can be set to Auto, ExoPlayer or MPV in Settings.
- Platforms: Windows x64 installer and portable ZIP; Android Mobile universal APK plus per-ABI APKs; Android TV APK.

## v0.7.4-alpha.01 to alpha.23 — alpha line (prereleases), 2026-09-18 to 2026-09-19

- Android Mobile compatibility: Android API 24 or later, a persistent Orvix signing certificate, v2/v3 APK signing, extracted native libraries and legacy JNI packaging for custom ROMs.
- AI Sinhala uses the selected video's native English text track as the timing authority and generates a cached Sinhala SRT. English transcripts come from the embedded track, an exact-file OpenSubtitles match, or dialogue matching against OpenSubtitles and SubDL.
- SubDL is queried through the Orvix backend with a server-side key. SubDL ZIP downloads are unpacked safely and only text subtitle formats are accepted.

## v0.7.3-alpha.1 to alpha.12 — alpha line (prereleases), 2026-09-17 to 2026-09-18

- First multi-platform test builds (from alpha.5): Windows, Android Mobile, Android TV and macOS. From alpha.12 the release targets are Windows, Android Mobile and Android TV; macOS releases are paused.
- Built-in local P2P torrent streaming, first on Windows and later enabled for Android and macOS. Direct HTTP streams play without PikPak or TorBox.
- English audio is preferred when a correctly tagged English track exists.
- OpenSubtitles v3 add-on with an online picker, subtitle appearance and language preferences.
- AIOStreams manifest integration, pinned-source continuity, local-only storage of source credentials and a custom source result count.

## v0.7.2 — stable, smart AI Sinhala subtitle sync, 2026-09-17

- Matches OpenSubtitles against the selected video by OpenSubtitles hash, file size and filename when the stream supports range reads, and falls back to title and episode matching.
- Uses an embedded English text track as a hidden timing reference to calibrate the prepared Sinhala timeline; image subtitles (PGS, VobSub) are excluded from automatic calibration.
- Adds a per-video Earlier/Later 0.5 s sync control as a fallback and remembers the adjustment.

## v0.7.1 — stable, buffered AI Sinhala subtitles, 2026-09-17

- Prepares a synced English text subtitle and translates an initial buffer before the player opens, then keeps translating upcoming cues in background batches.
- Shows prepared Sinhala cues on the original subtitle timestamps, replacing v0.7.0's live per-cue translation.
- Adds a persistent Settings toggle for AI Sinhala subtitles.

## v0.7.0 — stable, AI Sinhala subtitle beta, 2026-09-17

- First AI Sinhala subtitle beta: an embedded or local text subtitle track is translated to Sinhala through the authenticated Orvix Supabase backend, with dialogue context and an in-memory cache. The original subtitle stays visible while a translation is pending or unavailable.
- The Gemini API key stays server-side and is not shipped in the app.

## v0.6.2 — stable, 2026-09-17

- Fixes account email verification by verifying the six-digit code as an email OTP.

## v0.6.1 — stable, 2026-09-17

- In-app six-digit email verification for Orvix accounts, with a resend cooldown and clearer authentication errors.

## v0.6.0 — stable, optional Orvix account and cloud sync, 2026-09-17

- Optional Orvix account with local-first Supabase sync for Library, Watchlist, Continue Watching and resume progress, and app preferences. PikPak and TorBox credentials stay on the device.

## v0.5.9 — stable, 2026-09-17

- Adds a Free Streaming source mode for users without a debrid service, ranking healthy seed swarms while keeping quality and resolution.
- Moves the source result-count control to Settings.

## v0.5.8 — stable, rich metadata, 2026-09-17

- AIOMetadata becomes the default rich metadata provider, with Cinemeta as the fallback, and IMDb episode ratings are shown.

## v0.5.7 — live IMDb top-rated catalogs

- Fixed the Home Top Rated Movies and Top Rated TV shelves so they use IMDb's live ranked charts instead of Cinemeta's misleading imdbRating catalog order.
- Reads current IMDb chart order, ratings, vote-backed titles, posters, release years and runtimes from IMDb GraphQL, then enriches each IMDb ID with Cinemeta descriptions, backgrounds, genres and episode metadata.
- The optional IMDb Top 250 shelves now use the same live chart source instead of HTML scraping, which had become unreliable behind IMDb's web protections.
- Falls back to the previous Cinemeta catalog if the live IMDb chart endpoint is temporarily unavailable.
- Preserved the v0.5.6 source count, pinning, Smooth ranking, buffering and manually fixed Windows icon behavior.

## v0.5.6 — customizable source browser

- Added a **Smooth** source-ranking toggle that prioritizes likely easier-to-stream results instead of the normal size-descending priority: compatible formats first, then 1080p/720p, efficient x265/HEVC encodes, stronger seed counts, smaller files and cache. It only reorders results; it does not hide large releases.
- Added a persistent result-count selector in the source picker: Top 25 / 50 / 100 / 200 / All.
- Added per-title source pinning for movies and series-wide source-family pinning for TV. A pinned result is remembered, moved to the top when it is returned again, and becomes Quick Play's first choice.
- Series pins prefer Stremio `bingeGroup` when available and otherwise reuse the same torrent-pack infohash across episode file indexes, following Debrify-style source binding without guessing the wrong episode.
- Compatibility filtering and the existing Cache → Quality → Resolution → Size → Seeders priority continue to apply; pinning only reorders results that survive the active filter.
- Kept the manually fixed Windows icon resources untouched.

## v0.5.3 — PikPak magnet reliability

- Fixed Orvix source metadata not being stripped from magnet links before they were sent to PikPak.
- Preserves genuine magnet parameters exactly, validates the BTIH hash, and rejects malformed provider magnets instead of letting PikPak save tiny `magnet...` text files.
- Resets source priority to Cache → Quality → Resolution → Size → Seeders.
- Low-quality filtering still runs before cache ranking, so cached CAM/DVD/sub-720p results do not outrank good HD sources.
- Added generated Flutter metadata to `.gitignore` to prevent build output from polluting the repository again.

## v0.5.2 — cache-first source ordering & refreshed icon

- Source ranking now defaults to Cache → Quality → Resolution → Size → Seeders.
- Added cache detection from structured add-on metadata and common cached debrid stream labels, plus a visible ⚡ Cached badge.
- Auto-pick ranking follows the same cache-first order as the Source Engine list.
- Replaced the packaged Orvix app icon with the supplied green Orvix artwork and regenerated Windows executable/installer icon assets.
- Reset the stored source-priority key so existing installs receive the new default order once.


## v0.5.1 — zero-config source pool

- Restored a built-in Torrentio default for fresh installs, so Source Engine no longer starts as NOT CONFIGURED and users do not need to paste a Torrentio URL.
- Added Comet and MediaFusion (ElfHosted public instances) as additional zero-config Stremio-compatible providers, seeded once and still removable from Provider configuration.
- Kept custom providers and legacy Torrentio migration intact; all configured providers continue to resolve in parallel and merge into one ranked source list.
- Cleaned remaining Pikora wording from the active Source Engine screen.

## v0.5.0 — Orvix rebrand & multi-cloud foundation

- Rebranded the active Flutter application from Pikora to **Orvix**, including package/app naming, in-app branding, installer naming, documentation and the Windows icon asset.
- Added **TorBox** as a second cloud provider alongside PikPak.
- Added TorBox API-key authentication and device authorization flows with secure token storage.
- Added TorBox torrent and web-download library browsing, playable-file selection and direct playback URL resolution.
- Added source → TorBox transfer support for magnets and direct HTTP/HTTPS resources, including task polling until content is playable.
- Added a persistent preferred-cloud setting so playback/source resolution can use PikPak or TorBox.
- Updated the Clouds UI to switch between PikPak and TorBox account/library views.
- Updated the movie/episode playback flow to check the preferred cloud before resolving configured source providers.
- Added the Orvix Windows icon generation configuration through `flutter_launcher_icons`.
- Replaced the old Pikora-specific packaging path with an Orvix Windows pipeline that builds a portable ZIP and `Orvix-Setup` Inno Setup installer.
- Added tag-based GitHub Release publishing for tags matching the `pubspec.yaml` version.
- Removed the one-time upgrade-patch/self-modifying behavior from the active v0.5 validation workflow.
- Updated README, architecture and roadmap documentation for the current `orvix-v0.5.0-dev` branch.

## v0.4.2 — PikPak playback rollback, 3D filtering & source preferences

- Reverted the v0.4.1 size-based PikPak transcode override. Playback now follows PikPak's `is_default` media rendition first, then origin, matching the proven official-client/Debrify selection order.
- Removed the global forced mpv cache/reconnect profile; PikPak VOD now uses the patched media_kit/mpv platform defaults.
- 3D/SBS/HSBS/top-bottom releases are hidden by default to prevent accidental side-by-side double-image playback; users can opt in from Source Engine settings.
- Added user-defined Preferred release groups. Matching rows receive a visible ⭐ badge without changing or fabricating provider results.
- Renamed Advanced providers to Provider pool and clarified that every configured Stremio-compatible provider is queried in parallel and merged.
- Kept the strict default ranking: release quality → resolution → seeders → file size.

## v0.4.1 — source ranking, broader Torrentio results & smoother huge-file playback

- Fixed Torrentio resolution detection by parsing stream `name`, `title`, and filename hints together; Torrentio commonly places resolution in `name` rather than `title`.
- Added release-source classification (`REMUX`, `BluRay`, `WEB-DL`, `WEBRip`, `HDTV`, `DVD`, `CAM`).
- Default source ranking is now strict **release quality → resolution → seeders → file size**.
- Added fully customizable drag-to-reorder source priority in both the source picker and Source Engine settings.
- Limited Torrentio Lite / `limit=` profiles are automatically supplemented with a broad request and merged/de-duplicated, so legacy one-result-per-quality profiles no longer starve Orvix's result list.
- Huge PikPak remuxes now prefer a cloud transcode, with 70GB-class files biased toward a safer 1080p rendition before falling back to the raw origin.
- Restored patched media_kit's native Windows decoder defaults instead of forcing `auto-safe`.
- Replaced the always-on 512MiB/300s/cache-pause profile with Debrify's vetted Large + Extended network profile (256MiB/120s + reconnect), avoiding repeated visible cache-pause stalls.

## v0.4.0 — Library, richer Continue Watching & customizable Home

- Added a dedicated local **Library** separate from My PikPak storage; movies and series can be added/removed from the detail page.
- Added a Library navigation tab with All / Movies / TV filters and quick removal.
- Continue Watching now keeps up to 24 recent unfinished titles, deduplicates TV episodes to the most recently watched episode per series, and starts tracking after a shorter watch threshold.
- Added **Customize Home** with row enable/disable and drag-to-reorder controls.
- Home rows can include My Library, My Watchlist, Popular Movies, Popular TV, Top Rated Movies/TV, and optional IMDb Top 250 Movies/TV shelves.
- IMDb chart shelves resolve current official IMDb chart IDs through Cinemeta metadata and fail softly if IMDb is unavailable.

## v0.3.7 — richer source browser & quality-first ranking

- Source cards now surface parsed seeder counts and file sizes before the release name.
- Default ranking is strict `quality → seeders → file size` priority.
- Added live Quality / Seeders / File size sorting directly inside the source picker; the selected mode is remembered.
- Removed the 30-row source display cap; every unique result returned by configured providers is shown.
- Expanded Stremio/Torrentio parsing for seed-count variants, GiB/TiB sizes, comma decimals, behavior hints, and alternate size fields.
- Keeps identical resources from different configured providers as separate rows so provider-specific metadata is preserved.

## v0.3.6 — Smooth huge-file streaming

- Added PikPak Auto rendition selection for huge/high-bitrate files. Files around 24 GiB+ (or UHD/high-bitrate origins) now prefer a visible cloud transcode instead of forcing the raw remux when PikPak provides a suitable rendition.
- Auto mode prefers known transcodes up to 30 Mbps, choosing the highest usable resolution up to 2160p; if PikPak does not provide a suitable transcode, playback falls back to the provider default/origin path.
- Restored mpv `auto-safe` direct hardware decoding on Windows. v0.3.5's `auto-copy-safe` path prevented crashes but could become a throughput bottleneck on 4K HEVC because decoded frames are copied back through system RAM.
- Increased forward packet cache from 256 MiB to 512 MiB and raised cloud VOD read-ahead to 300 seconds where bitrate/byte limits allow.
- Enabled explicit mpv network caching, demuxer prefetching, controlled rebuffer recovery, a 60-second network timeout, and FFmpeg reconnect handling for temporary 5xx/network drops.
- Retains Debrify's patched media_kit/media_kit_video packages for safer Windows native renderer teardown.

## v0.3.5 — 4K stability, safer Windows decode & PikPak file sizes

- Switched Windows playback to mpv `auto-copy-safe` hardware decoding to keep GPU decode while avoiding fragile direct decoder-surface interop on difficult high-bitrate HEVC/Dolby Vision files.
- Added Debrify's vetted `Large` VOD read-ahead values (`256MiB`, `120s`) without the aggressive `cache-pause`/`cache-pause-initial` behavior that regressed startup in v0.3.3.
- Pinned Debrify's patched `media_kit` and `media_kit_video` packages at commit `709eca3a0828f2b5bfdaf153ab6a0c00a89c5f2d`, including its desktop-safe native player/render-context teardown work.
- My PikPak now shows human-readable file sizes next to each file's MIME type.
- Retains v0.3.4's Debrify-aligned PikPak `usage=FETCH&_magic=2021` request and provider-selected media ordering.

## v0.3.4 — Debrify-aligned PikPak playback

- Reworked PikPak rendition selection to follow Debrify/PikPak semantics: `is_default` first, then `is_origin`, then the first usable media link, with `web_content_link` only as fallback.
- Aligned PikPak file-detail requests with Debrify by adding the `_magic=2021` parameter alongside `usage=FETCH`, `thumbnail_size=SIZE_LARGE`, and `with_audit=true` when resolving streaming URLs.
- Removed Orvix's custom "highest transcode up to 1080p" selection that could choose a non-default/broken PikPak rendition.
- Removed always-on mpv cache/reconnect overrides. The default playback path now uses stock media_kit/libmpv behavior, matching Debrify's `Standard` network preset.
- Removed the custom forced `hwdec` VideoController configuration from the default path and returned to the stock controller setup used by Debrify on desktop.
- Added a 12-second startup watchdog: a VOD stream that remains at `0:00 / 0:00` is reported as a stream-start failure instead of showing an endless buffering spinner.
- Kept v0.3.3's exact `fileIdx`/torrent-child routing, so this playback alignment does not reintroduce cross-source or wrong-episode matching.

## v0.3.3 — Exact episode routing & smoother PikPak playback

- Preserves Stremio torrent `fileIdx`, filename hints, and video-size metadata instead of discarding them.
- Resolves the exact video inside PikPak multi-file torrents/season packs after a cloud task completes.
- Prevents a newly selected source from accidentally falling back to an older matching 4K/3D file elsewhere in the PikPak library when the task output is a folder.
- Uses PikPak `original_file_index`, filename, and size to identify the intended child file, with largest-video fallback only inside the selected task output.
- Prefers a visible PikPak transcoded rendition up to 1080p for smooth default playback before falling back to the original/raw file.
- Enables media_kit hardware acceleration explicitly and adds initial/rebuffer cache tuning for cloud VOD.
- CI now cancels superseded Windows builds so rapid incremental commits cannot overwrite an older release's assets.

## v0.3.2 — Catalog clarity & release history

- Re-ranked search results so an exact title match wins over similarly named remakes/spin-offs.
- Added clear `UPCOMING` labeling for unreleased movies and series.
- Upcoming titles are also identified directly in the details metadata.
- Added automated GitHub Release publishing with Windows installer and portable ZIP assets.
- Added this changelog so the project's improvement history is visible in the repository.

## v0.3.1 — Sources & large-file playback

- Integrated the existing Torrentio-compatible provider configuration into Orvix's Sources experience.
- Migrates an existing Torrentio-compatible URL from the old manual provider list automatically.
- Added persistent source sorting by:
  - seeders,
  - file size,
  - quality.
- Added quality, seed-count, and file-size parsing for source results.
- Improved source result cards and Quick Play ordering.
- Changed PikPak playback URL selection to prefer PikPak `medias` streaming links before `web_content_link` fallback.
- Added larger mpv read-ahead/cache settings and reconnect/network timeout tuning for cloud VOD playback.
- Fixed the Windows build after the new Sources UI introduced an unsupported Flutter icon name.

## v0.3.0 — Flutter MVP

- Rebuilt Orvix as a Flutter desktop application.
- Cinematic dark UI for Home, Search, Movies/TV discovery, details, and episodes.
- Cinemeta-powered catalog metadata.
- PikPak sign-in, cloud task handling, library matching, and playback flow.
- Stremio-compatible source-provider support.
- Built-in media_kit/libmpv playback.
- Windows x64 portable build and Inno Setup installer through GitHub Actions.

## Versioning policy

- `pubspec.yaml` is the version source of truth, in the form `X.Y.Z-stage.N+BUILD` (stable releases have no `-stage.N`). The release tag is `v` plus the version without `+BUILD`.
- A version with an `-alpha.N` or `-beta.N` suffix is published as a GitHub prerelease. Only versions without a suffix are stable releases.
- `+BUILD` increases with every release; it is also the Android versionCode.
- Patch releases contain fixes and incremental UX/playback improvements.
- Each packaged release includes builds for its active platforms; its release notes list the exact files.
- User-facing changes should be recorded here before a release is published.

