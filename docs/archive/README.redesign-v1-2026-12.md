<!--
  Orvix README.
  Visuals live in docs/readme/ (self-contained animated SVGs: no scripts, no external assets).
  The previous README is preserved verbatim at docs/archive/README.legacy-v0.5.md.
-->

<div align="center">

<a href="https://github.com/ish4ra/Orvix/releases"><img src="docs/readme/hero.svg" width="100%" alt="Orvix — discover, resolve and play. One cinematic media hub for Android, Android TV, Windows, macOS, iPhone and iPad."></a>

<br>

<a href="https://github.com/ish4ra/Orvix/releases/latest"><img alt="Latest stable release" src="https://img.shields.io/github/v/release/ish4ra/Orvix?display_name=tag&style=for-the-badge&label=stable&labelColor=0B0F0C&color=B9FF45"></a>
<a href="https://github.com/ish4ra/Orvix/releases"><img alt="Newest release including betas" src="https://img.shields.io/github/v/release/ish4ra/Orvix?include_prereleases&display_name=tag&style=for-the-badge&label=newest%20incl.%20beta&labelColor=0B0F0C&color=4E8A12"></a>
<a href="https://github.com/ish4ra/Orvix/actions/workflows/ci.yml"><img alt="CI status on develop" src="https://img.shields.io/github/actions/workflow/status/ish4ra/Orvix/ci.yml?branch=develop&style=for-the-badge&label=CI%20%C2%B7%20develop&labelColor=0B0F0C"></a>
<br>
<a href="https://github.com/ish4ra/Orvix/releases"><img alt="Total downloads" src="https://img.shields.io/github/downloads/ish4ra/Orvix/total?style=for-the-badge&label=downloads&labelColor=0B0F0C&color=263B18"></a>
<a href="LICENSE"><img alt="License: AGPL-3.0-only" src="https://img.shields.io/badge/license-AGPL--3.0--only-263B18?style=for-the-badge&labelColor=0B0F0C"></a>
<a href="pubspec.yaml"><img alt="Built with Flutter and Dart" src="https://img.shields.io/badge/built%20with-Flutter%20%C2%B7%20Dart-263B18?style=for-the-badge&labelColor=0B0F0C&logo=flutter&logoColor=B9FF45"></a>

<br><br>

<a href="#download"><kbd>&nbsp;Download&nbsp;</kbd></a>&nbsp;
<a href="#what-orvix-does"><kbd>&nbsp;Features&nbsp;</kbd></a>&nbsp;
<a href="#how-it-works"><kbd>&nbsp;How it works&nbsp;</kbd></a>&nbsp;
<a href="#platforms"><kbd>&nbsp;Platforms&nbsp;</kbd></a>&nbsp;
<a href="#project-status"><kbd>&nbsp;Status&nbsp;</kbd></a>&nbsp;
<a href="#architecture"><kbd>&nbsp;Architecture&nbsp;</kbd></a>&nbsp;
<a href="#build-from-source"><kbd>&nbsp;Build&nbsp;</kbd></a>&nbsp;
<a href="#release-engineering"><kbd>&nbsp;Releases&nbsp;</kbd></a>&nbsp;
<a href="#documentation-index"><kbd>&nbsp;Docs&nbsp;</kbd></a>

<br><br>

**Orvix is a cross-platform, multi-cloud cinematic media hub built with Flutter.**<br>
It brings movie and TV discovery, user-configured source providers, cloud and debrid accounts,<br>
built-in Free P2P streaming and native playback together in one app, on every screen you own.

<sub>
<a href="https://github.com/ish4ra/Orvix/releases">Official downloads: GitHub Releases only</a>
&nbsp;·&nbsp; <a href="CODE_SIGNING_POLICY.md">Code signing policy</a>
&nbsp;·&nbsp; <a href="PRIVACY.md">Privacy policy</a>
&nbsp;·&nbsp; <a href="THIRD_PARTY_NOTICES.md">Third-party notices</a>
&nbsp;·&nbsp; <a href="LICENSE">License: AGPL-3.0-only</a>
</sub>

</div>

<br>

<table>
<tr>
<td width="33%" valign="top">

**Stable channel**<br>
<sub>RECOMMENDED</sub>

### `v0.7.9`

Published 11 Oct 2026 for all five builds: Android Mobile, Android TV, Windows, macOS and iPhone/iPad.

</td>
<td width="33%" valign="top">

**Public beta channel**<br>
<sub>PRERELEASE</sub>

### `v0.7.10-beta.4`

Published 14 Oct 2026. Android TV redesign, ExoPlayer on TV, phone QR scanner, provider sync and a rebuilt update checker. [Details](#in-public-beta-v0710)

</td>
<td width="33%" valign="top">

**Integration branch**<br>
<sub>DEVELOP</sub>

### `0.7.9+4223`

[`develop`](https://github.com/ish4ra/Orvix/tree/develop) is the source of truth for current work. `main` is the formal stable branch but holds much older code.

</td>
</tr>
</table>

<sub>Channel snapshot as of December 2026. The badges above always show the live state of GitHub Releases.</sub>

<br>

<img src="docs/readme/divider.svg" width="100%" alt="">

## Download

> [!IMPORTANT]
> **Official Orvix builds are published only on [GitHub Releases](https://github.com/ish4ra/Orvix/releases).** They are built and published by this repository's GitHub Actions release workflow. Files from anywhere else, including mirrors, re-uploads and "repacks", are not official, even if they have the same name.

Every full release ships **ten files**. Pick the one for your device:

<table>
<thead>
<tr><th align="left" width="24%">Device</th><th align="left">File and notes</th></tr>
</thead>
<tbody>
<tr>
<td valign="top"><b>Android phones &amp; tablets</b></td>
<td><code>Orvix-v&lt;version&gt;-Android-Mobile.apk</code><br>Recommended universal APK, works on every supported phone. Android 7.0 (API 24) or later.</td>
</tr>
<tr>
<td valign="top"><b><sub>Smaller phone downloads</sub></b></td>
<td><code>…-Android-Mobile-arm64-v8a.apk</code> · <code>…-armeabi-v7a.apk</code> · <code>…-x86_64.apk</code><br>For one processor type: <code>arm64-v8a</code> for most modern phones, <code>armeabi-v7a</code> for older 32-bit phones, <code>x86_64</code> for emulators and Chromebooks. Any Android Mobile file can update or replace another.</td>
</tr>
<tr>
<td valign="top"><b>Android TV / Google TV</b></td>
<td><code>Orvix-v&lt;version&gt;-Android-TV.apk</code><br>Dedicated TV build with a D-pad interface and QR sign-in.</td>
</tr>
<tr>
<td valign="top"><b>Windows</b></td>
<td><code>Orvix-Setup-v&lt;version&gt;-Windows-x64.exe</code> · <code>Orvix-v&lt;version&gt;-Windows-x64.zip</code><br>x64. Inno Setup installer (per-user, installs to <code>%LOCALAPPDATA%\Programs\Orvix</code>) or portable ZIP. Not code signed yet, <a href="#code-signing">see below</a>.</td>
</tr>
<tr>
<td valign="top"><b>macOS</b></td>
<td><code>Orvix-v&lt;version&gt;-macOS.zip</code><br>macOS 10.15 or later. Unzip and move Orvix to Applications. Not signed or notarized: if macOS refuses to open it, Control-click the app and choose <i>Open</i>.</td>
</tr>
<tr>
<td valign="top"><b>iPhone / iPad · Modern<br><sub>recommended</sub></b></td>
<td><code>Orvix-v&lt;version&gt;-iOS-15.5-Plus.ipa</code><br>iOS / iPadOS 15.5 or later. Unsigned IPA for AltStore, SideStore or a compatible sideload tool. AltStore / SideStore source: <code>https://raw.githubusercontent.com/ish4ra/Orvix/develop/store.json</code></td>
</tr>
<tr>
<td valign="top"><b>iPhone / iPad · Legacy</b></td>
<td><code>Orvix-v&lt;version&gt;-iOS-12-Legacy.ipa</code><br>iOS 12.0 or later, for devices that cannot update to iOS 15.5, such as iPhone 5s, iPhone 6 and iPhone 6 Plus. If your device runs iOS 15.5+, use Modern.</td>
</tr>
</tbody>
</table>

<details>
<summary><b>iPhone and iPad: what to know before sideloading</b></summary>
<br>

- Download **one** IPA, chosen by your iOS version (**Settings › General › About › iOS Version**).
- Both IPAs are **unsigned**. Your sideload tool re-signs them with your own Apple account. They are **not** App Store releases.
- Apps signed with a free Apple account normally have to be re-signed periodically (every 7 days).
- iOS shows both builds with the marketing version without its prerelease suffix and the `+BUILD` number as the build (for example, version 0.7.9, build 4223).
- **Legacy** is not in the AltStore / SideStore source, because current AltStore and SideStore apps do not run on iOS 12. Install it from a computer with a sideload tool that still supports iOS 12.
- **Legacy** removes no features compared with Modern. It is built with an older, iOS 12 compatible Flutter toolchain and library versions, so details can differ slightly. See [`docs/ios-legacy-build.md`](docs/ios-legacy-build.md).
- Built-in local **Free P2P is not included on iOS yet**. Use supported cloud, debrid or direct playback sources.
- **Embedded subtitle extraction and the AI audio subtitle fallback are not available on iOS.**
- iOS does not let apps install their own updates: download the newer IPA and install it with your sideload tool.

</details>

<details>
<summary><b>Updating an existing install</b></summary>
<br>

Install over your current Orvix. **Do not uninstall first**: uninstalling deletes your library, history, settings and provider sign-ins. Every platform updates in place and keeps your data.

| Platform | How the in-app updater behaves |
|---|---|
| Android phones & tablets | Offers the new APK; press *Update* and allow Android to install. Orvix checks the downloaded APK before opening the installer and refuses one that would not install over your current Orvix. |
| Android TV | Offers the TV APK. In v0.7.9 the update banner's buttons cannot be reached with the remote; v0.7.10-beta.4 fixes that (press Up at the top of a screen). On v0.7.9, install the TV APK manually with a downloader app or a USB drive. |
| Windows | Downloads and runs the installer through a detached hand-off helper that waits for Orvix to exit, verifies the install and relaunches it. |
| macOS | v0.7.9 opens the downloaded ZIP in a temporary folder; it is easier to unzip the release ZIP yourself and replace the app in Applications. From v0.7.10-beta.4 the ZIP is shown in Finder with the remaining steps. |
| iPhone / iPad | Cannot self-update. From v0.7.10-beta.4 the updater opens the release page instead. |

**New update behaviour in the v0.7.10 beta line:** stable releases are offered automatically when Orvix starts; betas never pop up and are found under **Settings › App updates › Check for updates**, labelled *Beta*; *Later* is remembered for 24 hours for that version; "Orvix is up to date" appears only after a successful check; update checks use the public GitHub release list and work while signed out. In v0.7.9 the prompt reappears at every start because it cannot remember *Later*.

</details>

### Code signing

> [!WARNING]
> **Orvix Windows releases are currently unsigned.** Windows may show SmartScreen or "unknown publisher" warnings for the installer and `orvix.exe`. Download Orvix only from the official GitHub Releases page. The macOS app is not code signed or notarized either, so Gatekeeper may warn.

Orvix is applying to the [SignPath Foundation](https://signpath.org/) open-source code signing program. If the application is approved, signed Windows releases will say so explicitly in their release notes, and the [code signing policy](CODE_SIGNING_POLICY.md) will be updated. A signature identifies the publisher, but Windows may still show reputation warnings for a while after a new release.

<details>
<summary><b>What will (and will not) be signed once signing is in place</b></summary>
<br>

Only files built by Orvix's GitHub Actions workflow from source in this repository will carry the Orvix signing identity:

| File | Built from |
|---|---|
| `orvix.exe` | Flutter Windows runner and Dart code in this repository |
| `orvix-media-engine.exe` | Go source in `tools/orvix-media-engine` |
| `Orvix-Setup-v<version>-Windows-x64.exe` | Inno Setup script `installer/orvix.iss`, packaging the signed files above |

The portable ZIP contains the same signed executables; a ZIP file itself cannot carry an Authenticode signature. Upstream third-party DLLs and EXEs are never signed with the Orvix certificate just because they are bundled: the Flutter engine and plugin DLLs, libmpv, ANGLE, SwiftShader, the Vulkan loader, `d3dcompiler_47.dll`, FFmpeg and FFmpegKit libraries, `orvix-stream-server.exe` (built outside the release workflow) and the Inno Setup uninstaller keep whatever signature their upstream projects provide.

Signing requests may only come from GitHub-hosted runners in `ish4ra/Orvix`, only after release validation passes, and only with manual approval. A release is published only after the signed files are downloaded back into the workflow and verified. To check a signed file:

```powershell
Get-AuthenticodeSignature .\Orvix-Setup-v<version>-Windows-x64.exe | Format-List
```

Releases published before signing is in place report `NotSigned`. Full details: [`CODE_SIGNING_POLICY.md`](CODE_SIGNING_POLICY.md) and the integration plan in [`docs/CODE_SIGNING_INTEGRATION_PLAN.md`](docs/CODE_SIGNING_INTEGRATION_PLAN.md).

</details>

<br>

<img src="docs/readme/divider.svg" width="100%" alt="">

## What Orvix does

*One library, many ways to play. Everything below ships in the stable v0.7.9 build unless it is marked otherwise.*

<table>
<tr>
<td width="50%" valign="top">

#### Discover
<sub><code>ALL PLATFORMS</code></sub>

- Movies and TV discovery with instant search; exact title matches win over similarly named remakes and spin-offs
- Movie and series detail pages with seasons, episodes, cast, artwork and IMDb episode ratings
- Clear `UPCOMING` labels for unreleased titles
- Rich metadata from **AIO Metadata**, with **Cinemeta v3** as the built-in fallback
- Live **IMDb** charts for Top Rated Movies / TV and optional IMDb Top 250 shelves, falling back to Cinemeta if IMDb is unavailable

</td>
<td width="50%" valign="top">

#### Your library
<sub><code>ALL PLATFORMS</code></sub>

- Local **Library** (All / Movies / TV), **Watchlist** and **Continue Watching**
- Continue Watching lists recent unfinished titles, one entry per series at its latest episode
- **Customize Home**: enable, disable and drag-reorder rows such as My Library, My Watchlist, Trending, Top Rated and IMDb Top 250
- Resume points and next-episode handling
- Optional account sync, so all of it follows you to other devices

</td>
</tr>
<tr>
<td width="50%" valign="top">

#### Source Engine
<sub><code>ALL PLATFORMS</code></sub>

- User-configured **Stremio-compatible** source providers, all queried in parallel and merged into one ranked list
- Zero-config pool on fresh installs: a Torrentio-compatible provider plus Comet and MediaFusion, each removable; **AIOStreams** and your own manifests optional
- Drag-to-reorder **Source priority** (default: Cache → Quality → Resolution → Size → Seeders), ⚡ Cached badges and a **Smooth** ranking mode
- Per-title **pins**, series-wide source-family pins, ⭐ preferred release groups, Top 25 / 50 / 100 / 200 / All
- 3D / SBS and legacy low-quality releases hidden by default, both opt-in

</td>
<td width="50%" valign="top">

#### Clouds & debrid
<sub><code>ALL PLATFORMS</code></sub>

- **PikPak**: captcha-aware sign-in, library browsing, cloud transfers and rendition selection
- **TorBox**: API-key and device-login connection, torrent and web-download libraries, magnet and direct-link submission
- **Real-Debrid** and **Premiumize** accounts
- A **preferred cloud** setting, a source → cloud transfer bridge, task polling and playback hand-off
- Exact-file routing inside multi-file torrents and season packs

</td>
</tr>
<tr>
<td width="50%" valign="top">

#### Free P2P
<sub><code>ANDROID MOBILE</code> <code>ANDROID TV</code> <code>WINDOWS</code></sub>

- Play torrent sources **without a cloud account** through a local stream engine on your device (`127.0.0.1`)
- The source list opens as soon as providers answer; any source can be played the moment you pick it
- Live checks measure first byte, throughput and peers; Quick Play prefers verified-live sources
- Slow torrents are given time ("Still connecting to peers…") instead of being treated as failed
- A copyable, redacted **playback report** for troubleshooting

</td>
<td width="50%" valign="top">

#### Native playback
<sub><code>ALL PLATFORMS</code></sub>

- Built-in **media_kit / libmpv** player everywhere, pinned to reviewed Debrify stability patches
- **ExoPlayer** on Android as a selectable second engine
- Audio and subtitle track selection, external subtitle files, speed, volume, resume and fullscreen
- Fit / Fill / Zoom resize modes and automatic black-bar crop on mobile
- Skip intro, recap and outro with community timestamps from **IntroDB**

</td>
</tr>
<tr>
<td width="50%" valign="top">

#### Subtitles & AI Sinhala
<sub><code>AI SINHALA IS BETA</code></sub>

- Embedded text and image tracks (PGS decoding), local files, and **OpenSubtitles v3** online search in a preferred language
- Exact-file OpenSubtitles matching by video hash, size and filename, with a server-side **SubDL** transcript fallback
- **AI Sinhala subtitles (beta)**: English subtitles translated to natural Sri Lankan Sinhala with a release-matched timeline and a sliding translation window
- Bundled **Noto Sans Sinhala** subtitle font

</td>
<td width="50%" valign="top">

#### Orvix account
<sub><code>OPTIONAL</code></sub>

- Email sign-up with an in-app **six-digit verification code**
- Password recovery with a six-digit code, password change and **permanent account deletion**
- Local-first sync of library, watchlist, progress, Home layout, preferred cloud and settings
- Optional sync of provider sign-ins between your devices
- **Android TV QR sign-in**, approved from a signed-in phone or computer

</td>
</tr>
<tr>
<td width="50%" valign="top">

#### Built for the big screen
<sub><code>ANDROID TV</code></sub>

- A dedicated TV build (`--dart-define=ORVIX_TV=true`) with its own shell, theme and D-pad focus system
- TV source browser with Re-check live, source modes and pins; Play starts or lists sources at once, hold OK on an episode for manual choice
- Remote-friendly player controls and QR sign-in
- Launcher banner and TV-specific Continue Watching cards

</td>
<td width="50%" valign="top">

#### Community & transparency
<sub><code>ALL PLATFORMS</code></sub>

- An in-app **Supporters** wall fed by GitHub Sponsors, Ko-fi and Buy Me a Coffee, private by default
- Limited technical diagnostics with secret redaction; no raw IP addresses, precise location or hardware identifiers are stored
- A published [privacy policy](PRIVACY.md), [code signing policy](CODE_SIGNING_POLICY.md) and [third-party notices](THIRD_PARTY_NOTICES.md)
- Fully open source under AGPL-3.0-only

</td>
</tr>
</table>

<details>
<summary><b>Deep dive: Source Engine rules</b></summary>
<br>

- **Provider pool.** Every configured Stremio-compatible provider is queried in parallel and merged. Identical resources from different providers stay as separate rows so provider-specific metadata is preserved. Identical provider results are always listed in the same order.
- **Defaults.** Fresh installs get a built-in Torrentio default (so Source Engine never starts as `NOT CONFIGURED`), plus Comet and MediaFusion public instances seeded once and removable from Provider configuration. Custom providers and legacy Torrentio migrations stay intact. AIOStreams is an optional manifest.
- **Parsing.** Resolution is read from the stream `name`, `title` and filename together; releases are classified as `REMUX`, `BluRay`, `WEB-DL`, `WEBRip`, `HDTV`, `DVD` or `CAM`; seed counts, GiB/TiB sizes, comma decimals and behavior hints are parsed; limited Torrentio "Lite" / `limit=` profiles are supplemented with a broad request and de-duplicated.
- **Ranking.** Default priority is Cache → Quality → Resolution → Size → Seeders, fully drag-reorderable. Low-quality filtering runs before cache ranking, so cached CAM/DVD/sub-720p results never outrank good HD sources. **Smooth** prefers likely easier-to-stream results (compatible formats, 1080p/720p, efficient x265/HEVC, strong seeds, smaller files, cache) and only reorders, never hides.
- **Free streaming ranking.** Without a debrid account, ranking prefers healthy seed swarms while preserving quality and resolution; Free P2P combines measured live health with your Source Priority.
- **Pins.** Per-title pins for movies and series-wide source-family pins for TV (Stremio `bingeGroup` when available, otherwise the same torrent-pack infohash across episode file indexes). A pinned result moves to the top and becomes Quick Play's first choice. Preferred release groups get a ⭐ badge without changing provider results.
- **Safety filters.** Explicit wrong-year and wrong-episode collisions are filtered. 3D / SBS / HSBS / top-bottom releases are hidden by default to prevent accidental side-by-side playback. Magnet links are sanitized: Orvix metadata is stripped, genuine parameters are preserved, the BTIH hash is validated and malformed magnets are rejected.

</details>

<details>
<summary><b>Deep dive: cloud and debrid providers</b></summary>
<br>

**PikPak** support includes authentication with captcha handling, secure token and device state, cloud browsing, title and episode matching, cloud-task submission and playable rendition selection. Rendition selection follows PikPak's own semantics: the `is_default` media rendition first, then the origin, then the first usable media link, with `web_content_link` only as a fallback. Exact files inside multi-file tasks are resolved by `original_file_index`, filename and size, with a largest-video fallback only inside the selected task output. PikPak relies on community-observed, undocumented endpoints, so this integration may need maintenance when PikPak changes its API behavior.

**TorBox** support includes API-key authentication, device authorization, account metadata, torrent and web-download library listing, magnet submission, direct HTTP/HTTPS resource submission, task polling, playable video selection and generated download/playback URLs. The v0.7.10 beta adds *Get TorBox from my Orvix account* on Android TV.

**Real-Debrid** and **Premiumize** are available as additional cloud/debrid providers alongside PikPak and TorBox; cloud/debrid playback is unchanged by the Free P2P work in the v0.7.9 betas.

Tokens are stored in secure storage rather than plain preferences. Catalog metadata is independent from cloud storage: a title can appear in Home and Search even if it does not exist in any connected cloud.

</details>

<details>
<summary><b>Deep dive: Free P2P behaviour (v0.7.9 beta line)</b></summary>
<br>

- **The source list opens at once, everywhere.** Play, Find Sources, episodes, pinned sources and Continue Watching open the list as soon as providers answer; opening a title starts no torrent.
- **Any source can be played when you choose it.** Quick Play, a tapped row and OK on TV start the source straight away, checked or not. On TV, *Re-check live* only runs when you press it and stops once playback starts.
- **Patient startup.** A torrent may need minutes before its first frame; Orvix keeps the same source and player with a calm "Still connecting to peers…" note and only reports a failure when the player or torrent engine really cannot continue. Magnet metadata gets as long as it needs, and Back always works.
- **No penalties for slow starts.** A slow start is never recorded as a failed source.
- **Reuse.** Reopening sources or pressing Play again on the same title reuses live-check results from the last three minutes; *Re-check* starts over.
- **Session cleanup.** Torrent sessions survive the hand-off from live check to playback, and abandoned attempts no longer keep connecting in the background. Successful live-probed torrents stay warm briefly and can be handed straight into playback.
- **Diagnostics.** The live-check report records each attempt and why it ended, with torrents and URLs redacted. Copy it from the source list on mobile, or from the *Live report* chip on TV.
- **Engines.** Android uses pinned Stremio Android native libraries; Windows bundles `orvix-stream-server.exe`, an Orvix-patched build of the MIT-licensed `stream-server` ([why the mod exists](docs/ORVIX_STREAM_SERVER_MOD.md)).

> [!NOTE]
> As with any BitTorrent client, your IP address and the torrent you are downloading are visible to other peers, trackers and the DHT network, and downloaded pieces may be uploaded to other peers while the engine runs. Temporary cache files are stored locally and cleaned up. Whether a torrent plays also depends on its swarm at that moment.

</details>

<details>
<summary><b>Deep dive: AI Sinhala subtitles (beta)</b></summary>
<br>

Orvix translates English text subtitles to natural Sri Lankan Sinhala. It is designed for Windows, macOS, Android Mobile and Android TV and runs in the MPV player on every platform; when AI Sinhala is enabled on Android, Orvix routes playback to MPV automatically.

- **Requirements.** Turn on *AI Sinhala subtitles* in Settings, sign in to an Orvix account and add your own **Gemini API key** (stored in the device's secure storage and sent only to the Orvix translation endpoint; translation uses your own Gemini quota). The in-app setting currently describes AI Sinhala as available for **Free P2P playback only**.
- **No English flash.** While enabled, English subtitles are never rendered automatically; an English track may remain selected internally only as a hidden timing source.
- **Release-matched timing.** Orvix uses the video's own synced English text track as the timing ground truth, matches an OpenSubtitles transcript by dialogue (exact-file hash, size and filename when the stream supports range reads, title/episode otherwise) and shows Sinhala on the video's real cue events.
- **Sliding window.** Translation works around the current playback position instead of translating the whole title in the background. Seeking re-prioritizes the new position, and failed windows are retried instead of skipped.
- **Fallbacks.** If release-matched preparation fails, a live AI fallback uses the source's hidden English text track; if a downloaded timeline does not match the embedded cues, the real embedded track is promoted to the live path. Image-based PGS/VobSub tracks can calibrate timing but cannot supply text. When no usable subtitle exists, short audio clips can be transcribed (not on iOS).
- **Override.** Choosing a native subtitle or *Off* overrides AI Sinhala for that session; the saved preference applies again next time.
- **Backend.** `translate-subtitle-si` requires an authenticated Orvix account and supports buffered `segments` and single-cue `text` translation; the function reads a server-side `GEMINI_API_KEY` secret, which is never shipped in the app. See [`docs/AI_SINHALA_SUBTITLES.md`](docs/AI_SINHALA_SUBTITLES.md).

</details>

<br>

<img src="docs/readme/divider.svg" width="100%" alt="">

## How it works

<p align="center">
<img src="docs/readme/pipeline.svg" width="100%" alt="Pipeline: Discover (catalog), Resolve (Source Engine), Route (cloud and debrid, Free P2P, or direct links), Play (MPV or ExoPlayer with subtitles, AI Sinhala and skip segments).">
</p>

### The cloud-first playback flow

This is the multi-cloud flow Orvix was built around. With a cloud or debrid account connected, Orvix reads the preferred cloud and checks it for an existing playable match before asking source providers.

```mermaid
%%{init: {"theme": "base", "themeVariables": {"primaryColor": "#0F1A0C", "primaryTextColor": "#EEF5DC", "primaryBorderColor": "#B9FF45", "lineColor": "#7FB82A", "textColor": "#7FB82A", "edgeLabelBackground": "#0F1A0C"}}}%%
flowchart TD
    A["Home / Search"] --> B["Movie or TV detail"]
    B --> C["Movie Play / Episode Play"]
    C --> D{"Check preferred<br>connected cloud"}
    D -- "already available" --> E["Resolve playable URL"]
    E --> P(["libmpv player"])
    D -- "no" --> F["Query user-configured<br>source providers"]
    F --> G["Choose / Quick Play source"]
    G --> H["Send resource to PikPak or TorBox<br>(or another connected provider)"]
    H --> I["Poll cloud task until playable"]
    I --> J["Resolve selected video file"]
    J --> P
```

1. The user selects a movie or episode.
2. Orvix reads the preferred cloud.
3. If that cloud is connected, Orvix checks it for an existing playable match.
4. If no suitable cloud item exists, Orvix queries user-configured source providers.
5. The chosen source is submitted to the preferred cloud.
6. Orvix polls the cloud task until the selected video is ready.
7. Orvix resolves a playable URL and hands it to the built-in player.
8. Resume and Continue Watching state is stored locally (and synced if you are signed in).

Without a cloud account, torrent sources play through Free P2P on Android and Windows ([how it behaves](#what-orvix-does)), and direct links play as they are.

> [!NOTE]
> **Your sources, your responsibility.** Orvix does not bundle a hard-coded torrent-site or indexer list, or a preconfigured infringing source configuration. Source providers are user-configured Stremio-compatible add-ons (fresh installs are seeded with public, removable add-on endpoints) and should be used only for content and services you are authorized to access.

<br>

<img src="docs/readme/divider.svg" width="100%" alt="">

## Platforms

*One Flutter codebase, five shipping builds. Each is a separate regression surface: a fix for one platform must not change another.*

| Capability | Android Mobile | Android TV | Windows | macOS | iPhone / iPad |
|---|:-:|:-:|:-:|:-:|:-:|
| Discovery, library, Home rows | ● | ● | ● | ● | ● |
| Source Engine and pins | ● | ● | ● | ● | ● |
| PikPak · TorBox · Real-Debrid · Premiumize | ● | ● | ● | ● | ● |
| Built-in Free P2P | ● | ● | ● | — ¹ | — ² |
| MPV (media_kit / libmpv) | ● default ³ | ● default ³ | ● | ● | ● |
| ExoPlayer | ○ selectable | ○ selectable ³ | — | — | — |
| Embedded subtitle extraction | ● | ● | ● | ● | — |
| OpenSubtitles · SubDL | ● | ● | ● | ● | ● |
| AI Sinhala subtitles ⁴ | β | β | β | β | — |
| Skip intro / recap (IntroDB) | ● | ● | ● | ● | ● |
| Orvix account and sync | ● | ● QR sign-in | ● | ● | ● |
| In-app updates | ● APK | ● APK | ● installer | ● ZIP | manual ⁵ |
| Distribution | APK (universal + 3 ABIs) | APK | installer + ZIP | ZIP | 2 unsigned IPAs |

<sub>● available · ○ optional · β beta, with limits · — not available.<br>
¹ The desktop torrent engine looks for a bundled stream server; the macOS release job does not bundle one, so Free P2P is not packaged for macOS today.<br>
² "Built-in local Free P2P is not included on iOS yet."<br>
³ In v0.7.9, *Auto* uses MPV on Android Mobile and Android TV (ExoPlayer is used when chosen explicitly) until ExoPlayer startup is device-tested. The v0.7.10 public beta makes ExoPlayer the Android TV default; phones keep MPV.<br>
⁴ Needs an Orvix account and your own Gemini API key, and is currently limited to Free P2P playback.<br>
⁵ iOS does not let apps install their own updates; from v0.7.10-beta.4 the updater opens the release page.</sub>

<details>
<summary><b>How the five builds differ under the hood</b></summary>
<br>

- **Android Mobile and Android TV** share Dart code but differ in manifest, build scripts, dart-define, navigation and focus, player and subtitle rendering, P2P tuning and update asset. The TV build is compiled with `--dart-define=ORVIX_TV=true` (see [`lib/services/platform_profile.dart`](lib/services/platform_profile.dart)).
- **Android and macOS projects are generated in CI, not committed.** CI runs `flutter create`, then the scripts in [`tools/`](tools) patch the result: manifest, Kotlin (the ExoPlayer bridge in `tools/android/OrvixExoPlayer.kt`), Gradle, signing, branding and native libraries. Changing Android or macOS behavior usually means editing `tools/*.py` or `tools/*.sh`.
- **Windows** is committed under [`windows/`](windows). Packages bundle `orvix-media-engine.exe` (Go), `orvix-stream-server.exe` (Free P2P and the remote/debrid subtitle path), verified LGPL FFmpeg tools, and the Inno Setup installer with a single-instance guard.
- **iOS** builds come in two flavors: Modern (iOS 15.5+) and Legacy (iOS 12), the latter with its own toolchain, dependency overrides and Mach-O deployment-target checks ([`docs/ios-legacy-build.md`](docs/ios-legacy-build.md)).
- **Design principle carried since v0.5:** the Flutter services and domain layer is shared by every platform, and platform-specific native code (such as Kotlin on Android) is added only where native integration is actually required.

</details>

<br>

<img src="docs/readme/divider.svg" width="100%" alt="">

## Project status

<p align="center">
<img src="docs/readme/timeline.svg" width="100%" alt="Timeline: v0.2 Go prototype, v0.3 Flutter MVP, v0.4 Library and custom Home, v0.5 Orvix rebrand and TorBox, v0.5.9 free streaming ranking, v0.6 accounts and sync, v0.7.0 AI Sinhala beta, v0.7.5 first stable with Android and TV, v0.7.7 new identity and macOS, v0.7.9 stable with iPhone and iPad, v0.7.10 public beta in progress.">
</p>

Orvix is actively developed by a single maintainer, with a fast prerelease cadence: more than 190 public releases so far, most of them betas. Here is where everything stands.

### Shipped in stable v0.7.9

- Five builds from one codebase: Android Mobile (universal + per-ABI APKs), Android TV, Windows (installer + portable ZIP), macOS, and Modern + Legacy iPhone/iPad IPAs with an AltStore / SideStore source
- Discovery, rich metadata, live IMDb charts, Library, Watchlist, Continue Watching and customizable Home
- Source Engine with zero-config provider pool, priority, Smooth ranking, pins, release groups and live Free P2P ranking
- PikPak, TorBox, Real-Debrid and Premiumize with preferred-cloud transfers and exact-file routing
- Free P2P on Android Mobile, Android TV and Windows with non-blocking source lists, patient playback, session cleanup and redacted playback reports
- MPV everywhere plus ExoPlayer on Android; subtitle rendering fixes, PGS decoding, resize modes and black-bar crop on mobile; reliable Back, Escape and fullscreen on Windows; ExoPlayer phone playback locked to landscape
- OpenSubtitles + SubDL, AI Sinhala (beta) and IntroDB skip segments
- Orvix accounts behind a backend-neutral boundary, with verification codes, password recovery and change, account deletion, provider credential sync and hardened TV QR login
- Desktop layouts that stay usable in narrow windows, and a rebuilt Android TV interface
- In-app updates on every platform, hardened Supabase privileges, telemetry secret redaction and a narrow public supporters contract

### In public beta (v0.7.10)

`v0.7.10-beta.4` is the first public build of the v0.7.10 line (earlier v0.7.10 test builds were never public):

- **Android TV:** ExoPlayer becomes the default player, with startup that waits for real progress, clear errors with *Try MPV*, *Retry* and *Details*, styled subtitles and Fit / Fill / Zoom without stretching; a redesigned source picker (artwork backdrop, segmented source modes, provider tabs with counts, lime edge for recommended sources); redesigned player controls; calmer buffering with no time limit on slow Free P2P sources; real subtitle formats (SRT, ASS, PGS, VobSub) in the menu and *Playback info*; correct character encoding for downloaded subtitle files; new menu, launcher banner and Continue Watching cards; *Get TorBox from my Orvix account*; an update banner reachable with the remote.
- **Phones and tablets:** MPV stays the default; a TV sign-in QR scanner that explains camera use, recovers with *Retry camera*, shows error codes, offers *Open app settings* and always allows *Enter TV code*; *Sync now* reports what happened and never shows a key.
- **Every platform:** the rebuilt update checker described in [Updating](#download).

### Ongoing

- **Real-device validation** of the v0.7.10 changes: ExoPlayer, the new Android TV screens, the phone QR scanner, provider sync, and the new updater's download and install on every platform. These are covered by automated tests and build checks today.
- **Free P2P reliability** on real phones and TVs, including torrents reported as slow or failing to start.
- **Windows code signing** through the SignPath Foundation application.
- **ExoPlayer on Android phones:** *Auto* stays on MPV until the ExoPlayer startup path is fixed and device-tested.
- **Exact-file embedded subtitles:** the stream-server mod is validated on Windows first; Android keeps its existing Stremio native library until the behavior is proven.
- **Backend portability:** existing Supabase-backed account code moves behind Orvix service boundaries as it is touched, rather than in one large rewrite.
- **Supporters contract migration:** released apps still read the supporters table directly; that compatibility path will be retired.

### Planned and not yet available

- Built-in Free P2P on iOS, and embedded subtitle extraction plus the AI audio fallback on iOS
- Free P2P packaging for macOS
- Signed Windows releases (only after SignPath approval and a verified signed release)
- Items carried over from the v0.5-era roadmap that the code does not show yet: richer transfer/task management, cloud-provider health indicators, player mini controls, background transfers, Android media session / picture-in-picture, and an in-app analytics opt-out
- Archiving or removing the legacy Go prototype once it is no longer useful for reference

### Known limitations

- Windows builds are unsigned (SmartScreen warnings); the macOS app is unsigned and not notarized (Gatekeeper warnings).
- iOS IPAs are unsigned sideload builds that free Apple accounts must re-sign every 7 days; the Legacy IPA is not in the AltStore / SideStore source.
- PikPak uses community-observed, undocumented endpoints and may break when PikPak changes its API.
- Free P2P depends on the torrent swarm, exposes your IP address to peers, and is not available on macOS or iOS.
- AI Sinhala requires an account and your own Gemini key, and is currently limited to Free P2P playback.
- Usage analytics and crash diagnostics are always on; there is currently no in-app switch to turn them off ([details](PRIVACY.md)).
- On v0.7.9 specifically: the Android TV update banner cannot be reached with the remote, the macOS updater unpacks into a temporary folder, and the update prompt cannot remember *Later*. All three are addressed in v0.7.10-beta.4.

### Development-only and internal

- **Private draft releases.** Pushes to non-stable release branches build every selected platform but publish only a **draft** by default; a manual run needs `distribution: public` to publish a public prerelease. Owner-only internal update checks (`orvix-internal-update`) let the maintainer test drafts on devices.
- **Owner Control Center.** A private analytics dashboard (`supabase/functions/orvix-admin`) showing downloads by platform, activity and versions; it is not part of the app.
- **CI-only builds.** Pull-request APKs are signed with the debug key; CI never publishes.
- **Supabase migrations and Edge Functions** are applied to production by hand, never by a workflow.
- **Legacy v0.2 prototype.** The root `*.go` files and `ui/` are retained for reference only and are not the target architecture.

### What "beta" means here

Unless a release is explicitly called stable, every Orvix release is a **prerelease / beta** using the `X.Y.Z-beta.N+BUILD` convention. Betas pass automated tests and build checks on every platform they ship for, but many changes have not yet been tested on real devices. If something behaves differently from the last stable release, please open an issue, and for Free P2P problems include the playback report.

<details>
<summary><b>The v0.5 foundation, and where each piece stands today</b></summary>
<br>

The original v0.5 README listed this foundation. All of it still underpins Orvix:

| v0.5 foundation item | Today |
|---|---|
| Native Flutter Windows UI | Shipping, alongside Android Mobile, Android TV, macOS and iOS |
| Cinematic dark Orvix branding and Windows icon asset | Replaced by the lime ribbon identity in v0.7.7 (icon corrected in v0.7.8) |
| Movies + TV discovery and instant search | Shipping, with AIO Metadata, Cinemeta fallback and live IMDb charts |
| Movie/series detail pages with seasons and episodes | Shipping |
| Local Library, Watchlist and Continue Watching state | Shipping, with optional account sync |
| Customizable Home rows | Shipping |
| User-configured Stremio-compatible source providers | Shipping, with a zero-config default pool |
| Source quality/ranking controls | Shipping: priority, Smooth, pins, release groups, live ranking |
| PikPak sign-in, library browsing and cloud-transfer flow | Shipping |
| TorBox API-key and device-login connection flows | Shipping |
| TorBox torrent/web-download library browsing | Shipping |
| Selectable preferred cloud: PikPak or TorBox | Shipping; Real-Debrid and Premiumize joined later |
| Source → preferred cloud transfer bridge | Shipping |
| Cloud-task progress polling and playback handoff | Shipping |
| Built-in `media_kit` / libmpv player | Shipping on every platform, plus ExoPlayer on Android |
| Audio/subtitle track selection, external subtitles, resume and fullscreen controls | Shipping, greatly extended |
| Windows x64 portable ZIP and Inno Setup installer pipeline | Shipping, now with installer, updater and single-instance smoke tests |

**The v0.5 pre-release focus list, revisited:**

1. *Validate TorBox login, library, transfer and playback flows against real accounts.* TorBox ships in every stable release since v0.5; the v0.5 roadmap's "validate against production accounts and edge cases" item was never ticked off there.
2. *Harden cloud matching for season packs and multi-file torrents.* Exact `fileIdx` routing (v0.3.3) and series source-family pins (v0.5.6) address this; the roadmap item for very large season packs remains open in `docs/ROADMAP.md`.
3. *Finish Windows packaging/release validation.* Done: CI and the release workflow build, smoke-test, install, update and uninstall the Windows package.
4. *Update user-facing changelog and release notes.* [`CHANGELOG.md`](CHANGELOG.md) covers v0.3.0 to v0.5.7; since then, notes are generated for every [GitHub Release](https://github.com/ish4ra/Orvix/releases), with hand-written highlights in [`docs/release-notes/`](docs/release-notes).
5. *Remove or archive legacy prototype code once it is no longer useful for reference.* Still pending: `ui/` and the root Go files remain.

</details>

<details>
<summary><b>Version history at a glance</b></summary>
<br>

| Version | Highlights |
|---|---|
| v0.2 | Go prototype with a web UI (`ui/`, root `*.go`), the Pikora-era starting point |
| v0.3.0 | Rebuilt as a Flutter desktop app: cinematic dark UI, Cinemeta catalog, PikPak flow, Stremio-compatible providers, media_kit/libmpv, Windows installer + ZIP |
| v0.3.1 – v0.3.7 | Sources experience, quality/seeders/size sorting, exact episode routing (`fileIdx`), Debrify-aligned PikPak playback, 4K stability, pinned Debrify media_kit, startup watchdog |
| v0.4.0 – v0.4.2 | Library tab, richer Continue Watching, Customize Home, release-source classification, drag-to-reorder priority, 3D filtering, preferred release groups |
| v0.5.0 | Rebrand from Pikora to **Orvix**, TorBox as a second cloud, preferred cloud, Orvix Windows pipeline |
| v0.5.1 – v0.5.7 | Zero-config source pool, cache-first ordering and ⚡ badge, magnet reliability, Smooth ranking, source pins, live IMDb charts |
| v0.5.8 – v0.5.9 | AIO Metadata with Cinemeta fallback and IMDb episode ratings; Free Streaming ranking for non-debrid users |
| v0.6.0 – v0.6.2 | Optional Orvix account with local-first Supabase sync; six-digit email verification |
| v0.7.0 – v0.7.2 | First AI Sinhala subtitle beta, buffered translation, exact OpenSubtitles matching |
| v0.7.5 | **First stable release**: live-evidence Free P2P, Windows update hand-off helper, Android Mobile and Android TV builds |
| v0.7.7 – v0.7.8 | New Orvix visual identity on every platform, macOS build; icon-only correction |
| v0.7.9 | Current stable: iOS sideload builds, account management, TV interface rebuild, Free P2P overhaul, analytics and security hardening |
| v0.7.10 β | Public beta: Android TV redesign, ExoPlayer on TV, QR scanner, provider sync, rebuilt updater |

Full per-release notes: [GitHub Releases](https://github.com/ish4ra/Orvix/releases) · early history: [`CHANGELOG.md`](CHANGELOG.md).

</details>

<br>

<img src="docs/readme/divider.svg" width="100%" alt="">

## Architecture

```mermaid
%%{init: {"theme": "base", "themeVariables": {"primaryColor": "#0F1A0C", "primaryTextColor": "#EEF5DC", "primaryBorderColor": "#B9FF45", "lineColor": "#7FB82A", "textColor": "#7FB82A", "clusterBkg": "#0A110A", "clusterBorder": "#3E6B1A", "titleColor": "#B9FF45", "edgeLabelBackground": "#0F1A0C"}}}%%
flowchart TB
    subgraph UI["Flutter UI · lib/screens · lib/tv"]
        direction LR
        U1["Home · Search<br>Details"] ~~~ U2["Library · Clouds<br>Sources"] ~~~ U3["MPV player<br>ExoPlayer screen"] ~~~ U4["Settings · Account<br>Supporters"] ~~~ U5["Android TV<br>shell + focus"]
    end
    subgraph SV["Services · lib/services"]
        direction LR
        S1["Catalog · state<br>Home prefs"] ~~~ S2["Sources · ranking<br>Free P2P probes"] ~~~ S3["PikPak · TorBox<br>Real-Debrid · Premiumize"] ~~~ S4["Playback · subtitles<br>AI Sinhala · skip"] ~~~ S5["Account · telemetry<br>updater"]
    end
    subgraph NT["Native engines"]
        direction TB
        N1["media_kit / libmpv<br>Debrify fork, pinned"] ~~~ N2["ExoPlayer bridge<br>Kotlin"] ~~~ N3["Stream server<br>Android libs · Windows mod"] ~~~ N4["orvix-media-engine<br>Go"] ~~~ N5["FFmpeg / FFmpegKit"]
    end
    subgraph BE["Orvix backend · Supabase"]
        direction TB
        B1["Auth · user state<br>credentials"] ~~~ B2["Edge Functions"]
    end
    subgraph EX["External services"]
        direction TB
        E1["Cinemeta · AIO Metadata<br>IMDb"] ~~~ E2["Stremio-compatible<br>add-ons"] ~~~ E3["Cloud / debrid APIs"] ~~~ E4["OpenSubtitles · SubDL<br>IntroDB · Gemini"] ~~~ E5["GitHub Releases"]
    end
    UI --> SV
    SV --> NT
    SV --> BE
    SV --> EX
```

<details>
<summary><b>Services map</b> (<code>lib/services</code>)</summary>
<br>

| Area | Services |
|---|---|
| Catalog and state | `catalog_service` · `media_state_service` · `home_preferences_service` · `cloud_preferences_service` |
| Sources | `source_provider_service` · `source_ranking_diagnostics` · `free_p2p_live_probe_service` · `free_p2p_playback_trace` · `local_torrent_service` · `local_p2p_startup_policy` |
| Clouds and debrid | `pikpak_service` · `pikpak_transfer_service` · `torbox_service` · `real_debrid_service` · `premiumize_service` |
| Playback | `playback_service` · `playback_preparation` · `player_engine_preferences_service` · `player_exit_controller` · `player_resize_preferences_service` · `orvix_exo_player` · `android_video_surface_service` · `video_black_bar_crop_service` · `desktop_fullscreen_service` · `local_media_bridge_service` · `orvix_media_engine_service` · `skip_segment_service` |
| Subtitles and AI | `online_subtitle_service` · `subdl_transcript_service` · `embedded_subtitle_extractor_service` · `external_subtitle_track` · `native_subtitle_event_parser` · `subtitle_render_policy` · `subtitle_preferences_service` · `subtitle_file_picker` · `ai_sinhala_subtitle_service` · `ai_sinhala_preferences_service` · `ai_sinhala_runtime_state` · `ai_sinhala_trace_service` · `ai_audio_stt_service` · `ai_translation_credentials_service` |
| Account and backend | `orvix_account_service` · `orvix_account_backend` · `supabase_orvix_account_backend` · `tv_device_login_service` · `supporters_service` · `secure_storage_factory` |
| Diagnostics and updates | `orvix_telemetry_service` · `telemetry_redaction` · `telemetry_session_policy` · `app_update_service` · `platform_profile` |

</details>

<details>
<summary><b>Native engines and pinned dependencies</b></summary>
<br>

These are pinned on purpose. They are not bumped or replaced casually.

| Component | Role | Pin |
|---|---|---|
| `media_kit` / `media_kit_video` | Desktop and mobile MPV player. Debrify's fork adds safer `NativeCallable` ownership/disposal and waits for native render-context teardown before libmpv is destroyed on Windows/Apple. | [`varunsalian/debrify`](https://github.com/varunsalian/debrify) commit `709eca3a0828f2b5bfdaf153ab6a0c00a89c5f2d` in [`pubspec.yaml`](pubspec.yaml) |
| Full libmpv for Android Mobile | Full-codec libmpv JARs patched into the generated Android project | SHA-256-pinned in `tools/configure_android_mobile_media_kit.py` |
| `orvix-stream-server.exe` | Windows Free P2P engine and remote/debrid subtitle transport; Orvix mod of upstream `stremio-native/stream-server` | Upstream commit `f585ab6eda9b1411034548c131bb0dc30c6f5f9e`; release tag `stream-server-orvix-v0.1.8.3`, digest-verified at build time |
| Stremio Android native libraries | Android Free P2P engine | `stremio-native/stremio-android` v1.2.4, fetched by `tools/prepare_android_native.sh` |
| `orvix-media-engine` | Small Go HTTP service (`/prepare`, `/audio-window`, `/media/`, `/capabilities`) for subtitle preparation and audio windows on Windows | Built from [`tools/orvix-media-engine`](tools/orvix-media-engine) |
| FFmpeg | Windows `ffmpeg.exe` / `ffprobe.exe` (BtbN LGPL static build, SHA-256 verified) and `ffmpeg_kit_flutter_new_https` 2.6.2 for cross-platform embedded subtitle extraction | Resolved and verified in the release workflow; FFmpegKit pinned in `pubspec.yaml` |

The stream-server mod adds exact selected-file embedded subtitles for season packs (`/subtitlesTracks?subsUrl=…/<hash>/<fileIdx>`), remote media routes for signed HTTP/debrid URLs, and an `/orvix/capabilities` endpoint so the app fails closed against unmodified servers. Details: [`docs/ORVIX_STREAM_SERVER_MOD.md`](docs/ORVIX_STREAM_SERVER_MOD.md).

</details>

<details>
<summary><b>Backend (Supabase) and portability</b></summary>
<br>

Supabase currently provides authentication, account sync, selected server functions and the public supporters data store. All public tables have row-level security on; credential and TV-login tables are RPC-only. The security model is documented in [`docs/SUPABASE_SECURITY.md`](docs/SUPABASE_SECURITY.md).

| Edge Function | Purpose |
|---|---|
| `translate-subtitle-si` · `transcribe-audio-si` | AI Sinhala translation and audio transcription |
| `opensubtitles-exact` · `subdl-transcript` | Exact OpenSubtitles matching and SubDL transcripts |
| `tv-login-link` · `tv-login-exchange` | Android TV QR sign-in |
| `delete-account` | Permanent account deletion |
| `orvix-telemetry` | Usage analytics and redacted diagnostics |
| `supporters-github-webhook` · `supporters-kofi-webhook` · `supporters-bmc-webhook` | Supporters wall ingestion |
| `orvix-admin` · `orvix-internal-update` | Owner-only Control Center and internal update metadata |

**Portability rule.** New UI and domain code depends on an Orvix service or repository interface; Supabase SDK calls stay inside the concrete implementation, so another backend (self-hosted API, PocketBase, Appwrite, PostgreSQL) could be introduced without rewriting screens. Provider secrets for GitHub Sponsors, Ko-fi and Buy Me a Coffee stay server-side and are never shipped in app binaries. See [`docs/BACKEND_PORTABILITY.md`](docs/BACKEND_PORTABILITY.md).

</details>

### Tech stack

| Layer | Technology |
|---|---|
| App | **Flutter / Dart** (SDK ≥ 3.4), **Material 3** |
| Playback | **`media_kit` / libmpv** (pinned Debrify patches), **ExoPlayer** through a Kotlin platform-channel bridge on Android |
| Storage | **`flutter_secure_storage`** for tokens and keys, **`shared_preferences`** for local state |
| Networking and media | **`http`**, **`cached_network_image`**, `ffmpeg_kit_flutter_new_https`, `archive`, `crypto` |
| Platform | **`window_manager`** (desktop), `package_info_plus`, `path_provider`, `url_launcher`, `file_picker`, `qr_flutter`, `mobile_scanner`, `simple_icons` |
| Backend | `supabase_flutter` 2.15.4, Supabase Edge Functions (Deno / TypeScript) |
| Engines | Go (`orvix-media-engine`), Orvix-patched `stream-server`, Stremio Android native libraries, FFmpeg |
| Packaging | **Inno Setup** for the Windows installer, CI-generated Android and macOS projects, unsigned iOS IPAs with an AltStore source |
| Automation | **GitHub Actions** for validation and builds on every platform, CodeRabbit reviews, Renovate dependency updates |

<br>

<img src="docs/readme/divider.svg" width="100%" alt="">

## Build from source

> [!TIP]
> Work from **`develop`**. It is the active source of truth. `main`, the old `orvix-v0.*` branches, `release/*` branches and old tags are historical and are never a valid base for new work.

**Prerequisites:** Flutter (stable channel), Go 1.22 for the media engine, Python 3 with Pillow for the Android/desktop build helpers, and the platform toolchain you are targeting (Visual Studio on Windows, Xcode on macOS/iOS, JDK 17 and the Android SDK for Android).

### Validate like CI does

```bash
flutter pub get
```

```bash
flutter analyze lib --no-fatal-warnings --no-fatal-infos
```

```bash
flutter test
```

```bash
cd tools/orvix-media-engine && go test ./...
```

```bash
deno test --allow-read --no-remote supabase/functions/orvix-admin/ supabase/functions/orvix-telemetry/
```

The Flutter suite has 90+ focused regression test files in [`test/`](test), covering playback, Free P2P, subtitles, AI Sinhala, layouts, TV focus, accounts, telemetry redaction, the updater contract and release-workflow invariants. Build helpers are syntax-checked with `python3 -m py_compile tools/*.py` and `bash -n tools/*.sh`, and Python helper tests live in `tools/tests/`.

### Windows

The Windows runner is committed, so no `flutter create` step is needed.

```bash
flutter pub get
```

```bash
flutter run -d windows
```

```bash
flutter build windows --release
```

Free P2P and the media engine need their companions next to `orvix.exe`. Build the media engine from `tools/orvix-media-engine`:

```bash
cd tools/orvix-media-engine && go build -trimpath -ldflags "-s -w" -o ../../build/windows/x64/runner/Release/orvix-media-engine.exe .
```

The release workflow additionally bundles `orvix-stream-server.exe` and verified FFmpeg tools, compiles `installer/orvix.iss` with Inno Setup, and runs installer, updater-handoff and single-instance smoke tests.

### Android Mobile and Android TV

The Android project is generated, then patched by the helpers in `tools/`, exactly as CI does it:

```bash
flutter create --platforms=android --org com.orvix --project-name orvix .
```

```bash
bash tools/prepare_android_native.sh android-native
```

```bash
mkdir -p android/app/src/main/jniLibs android/app/libs && cp -R android-native/jniLibs/. android/app/src/main/jniLibs/ && cp android-native/libs/rustls-platform-verifier-0.1.1.aar android/app/libs/
```

For **Android Mobile**:

```bash
python3 tools/configure_android_build.py && python3 tools/configure_android_mobile_compat.py && flutter pub get && python3 tools/configure_android_mobile_media_kit.py
```

```bash
flutter build apk --release && flutter build apk --release --split-per-abi --android-project-arg=force-version-code-ignoring-abi=true
```

For **Android TV**, configure with `--tv` and build with the TV flag:

```bash
python3 tools/configure_android_build.py --tv && python3 tools/configure_android_mobile_compat.py && flutter pub get
```

```bash
flutter build apk --release --dart-define=ORVIX_TV=true
```

Without the release keystore, local builds are debug-signed and cannot update an official install. `tools/verify_android_apk.py` checks ABIs, signing and installability the same way CI does.

### macOS

```bash
flutter create --platforms=macos --org com.orvix --project-name orvix .
```

```bash
flutter pub get && flutter build macos --release
```

The release job also applies Orvix branding (`tools/generate_desktop_branding.py`) and requires macOS 10.15+.

### iPhone and iPad

Unsigned sideload IPAs are produced on macOS by `tools/build_ios_ipa.sh` (Modern) and `tools/build_ios_legacy_ipa.sh` (Legacy), then checked with `tools/verify_ios_ipa.sh` and `tools/verify_ios_legacy_ipa.sh`. See [`docs/ios-legacy-build.md`](docs/ios-legacy-build.md) for why Legacy needs its own toolchain.

<details>
<summary><b>Historical: the v0.5 Windows development build</b></summary>
<br>

These were the instructions when development happened on the `orvix-v0.5.0-dev` branch and the Windows runner was not yet committed. They are kept for reference and are **not** how current Orvix is built.

```bash
git checkout orvix-v0.5.0-dev
flutter create --platforms=windows --project-name orvix .
flutter pub get
dart run flutter_launcher_icons
flutter run -d windows
```

Release build:

```bash
flutter build windows --release
```

At the time, the Windows GitHub Actions pipeline created both a portable ZIP and an Inno Setup installer, and a tag matching the `pubspec.yaml` version (for example `v0.5.0`) could publish those assets as a GitHub Release. `flutter_launcher_icons` generated the Windows icon from `assets/branding/orvix_icon.png`. Releases now go through release branches and `prerelease.yml`, described below.

</details>

<br>

<img src="docs/readme/divider.svg" width="100%" alt="">

## Release engineering

```mermaid
%%{init: {"theme": "base", "themeVariables": {"primaryColor": "#0F1A0C", "primaryTextColor": "#EEF5DC", "primaryBorderColor": "#B9FF45", "lineColor": "#7FB82A", "textColor": "#7FB82A", "clusterBkg": "#0A110A", "clusterBorder": "#3E6B1A", "titleColor": "#B9FF45", "edgeLabelBackground": "#0F1A0C"}}}%%
flowchart LR
    D["develop"] --> R["release branch<br>+ pubspec.yaml bump"]
    R --> M["metadata<br>version · platforms"]
    M --> V["validate<br>analyze · tests · engine · smoke"]
    V --> W["Windows"]
    V --> MAC["macOS"]
    V --> IOS["iOS Modern + Legacy"]
    V --> AN["Android native engine"]
    AN --> AM["Android Mobile"]
    AN --> AT["Android TV"]
    W & MAC & IOS & AM & AT --> P["publish_orvix_release.sh<br>draft → verify every asset → publish"]
```

- **Versioning.** [`pubspec.yaml`](pubspec.yaml) is the single source of truth, formatted `X.Y.Z-stage.N+BUILD`. The release tag is `v` plus the version without `+BUILD`. `+BUILD` must increase on every release; it is also the Android `versionCode` of every APK and must stay above 4205, the highest code the old ABI-specific APKs used.
- **Workflows.** [`ci.yml`](.github/workflows/ci.yml) validates and builds every platform on pushes to `develop` and on pull requests to `develop` or `main`; it never publishes. [`prerelease.yml`](.github/workflows/prerelease.yml) is the only workflow that publishes.
- **Release branches.** Each release is cut from `develop` onto a version-specific branch (for example `release/all-v…` or `release/internal-v…` for all-platform builds, `release/android-v…` for Android-only test builds, `release/stable-v…` for a stable release), and `prerelease.yml`'s trigger and concurrency group are updated to match.
- **Draft first.** The publish script uploads to a draft release, checks that every expected asset is present, and only then publishes. Pushes to non-stable branches stay private drafts by default; a public prerelease needs an explicit `distribution: public` run; stable branches publish a full release.
- **Release notes** combine optional highlights from `docs/release-notes/v<version>.md`, the download guides for Android, Windows signing and iOS, and GitHub's generated change list.
- **AltStore source.** Full releases produce a candidate `store.json` entry for the Modern IPA; changes to [`store.json`](store.json) reach `develop` through a normal pull request.
- **Update compatibility.** The in-app updater reads GitHub releases (prereleases included), matches assets by name and compares versions, so asset names, tag format and the installer AppId are treated as a contract.

<br>

<img src="docs/readme/divider.svg" width="100%" alt="">

## Repository layout

```text
lib/                      active Flutter application
├── screens/              Home, Search, Details, Library, Sources, Player, ExoPlayer, Settings, Account…
├── services/             catalog, sources, clouds, Free P2P, playback, subtitles, AI Sinhala, account…
├── tv/  utils/           Android TV shell, theme, focus and key handling
└── widgets/  models/     shared widgets (cards, rails, update gate, loading overlay) and media models
test/                     focused regression tests, including release-workflow and platform-scope checks
assets/branding/          Orvix visual assets (logo, icon, TV banner)
assets/fonts/             Noto Sans Sinhala subtitle font and its OFL license
windows/                  committed Windows runner
installer/                Windows Inno Setup definition (orvix.iss)
tools/                    Android/macOS/iOS generators and patchers, APK/IPA verifiers, release publisher,
                          orvix-media-engine (Go), stream-server patcher, Android ExoPlayer bridge, iOS Legacy overrides
supabase/                 migrations, Edge Functions and email templates for the Orvix backend
docs/                     architecture, roadmap, AI Sinhala, backend, security, signing, iOS and release-note docs
docs/readme/              the animated SVG artwork used by this README
docs/archive/             earlier documentation kept for reference (including the previous README)
licenses/                 third-party license files shipped with packages (stream-server)
.github/workflows/        ci.yml (validation and builds) and prerelease.yml (the only publishing workflow)
store.json                AltStore / SideStore source for the Modern iOS build
ui/ + *.go                legacy v0.2 prototype retained for reference
```

<br>

<img src="docs/readme/divider.svg" width="100%" alt="">

## Privacy, security and licensing

- **Privacy.** Orvix sends usage analytics and crash diagnostics to the Orvix backend every time it runs (a random installation ID, app version, platform, device type and language; secrets are redacted before sending and again on the server). Features send what they need to the service behind them. Your account is optional: without one, your library, watchlist, progress and settings stay on your device. Orvix does not ask for location permission and does not show ads. The full policy is in [`PRIVACY.md`](PRIVACY.md).
- **Security.** Tokens and API keys live in platform secure storage. The Supabase security model is in [`docs/SUPABASE_SECURITY.md`](docs/SUPABASE_SECURITY.md). Report vulnerabilities privately to the maintainer through their [GitHub profile](https://github.com/ish4ra) rather than in public issues.
- **License.** Orvix is licensed under [AGPL-3.0-only](LICENSE).
- **Third-party software.** Flutter and Dart packages ship their combined notices in every build; `stream-server` is MIT-licensed (see [`licenses/stream-server/`](licenses/stream-server)); FFmpeg tools are LGPL builds whose source and checksum are recorded in packages; Noto Sans Sinhala is under the SIL Open Font License ([`assets/fonts/OFL.txt`](assets/fonts/OFL.txt)). Everything is listed in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

## Community and support

<table>
<tr>
<td width="50%" valign="top">

**Follow and talk**

- Website: [isharalakshan.xyz/orvix](https://isharalakshan.xyz/orvix/)
- Mastodon: [@orvix@fosstodon.org](https://fosstodon.org/@orvix)
- Lemmy: [c/Orvix on lemmy.ml](https://lemmy.ml/c/Orvix)
- Issues and ideas: [GitHub issues](https://github.com/ish4ra/Orvix/issues)

</td>
<td width="50%" valign="top">

**Support the project**

- [GitHub Sponsors](https://github.com/sponsors/ish4ra)
- [Ko-fi](https://ko-fi.com/ish4ra)
- [Buy Me a Coffee](https://buymeacoffee.com/ish4ra)
- Supporters appear on the in-app Supporters wall (private unless you choose otherwise)

</td>
</tr>
</table>

### Contributing

Orvix uses a deliberately small branch model, described in [`AGENTS.md`](AGENTS.md):

- `main` is the formal stable branch; `develop` is the canonical prerelease integration branch where current work lands.
- Short-lived `feature/*`, `fix/*` and `maintenance/*` branches start from `develop` and merge back into `develop` through pull requests.
- Pull requests are reviewed by the maintainer (with CodeRabbit assisting) and must pass the same CI as everything else. Renovate dependency updates target `develop` and follow the same rules.
- Keep changes platform-scoped: a fix for one of Android Mobile, Android TV, Windows, macOS or iOS must not silently change another. Add or update regression tests for bugs that previously returned.
- Playback, Free P2P, debrid, subtitle, AI Sinhala, updater and authentication code are sensitive areas; touch them only when a change requires it.

## Documentation index

| Document | What it covers |
|---|---|
| [`CHANGELOG.md`](CHANGELOG.md) | User-visible changes from v0.3.0 to v0.5.7 and the original versioning policy |
| [`docs/release-notes/`](docs/release-notes) | Hand-written highlights for selected releases (v0.7.9-beta.65, beta.66, beta.70) |
| [`docs/AI_SINHALA_SUBTITLES.md`](docs/AI_SINHALA_SUBTITLES.md) | AI Sinhala design and its cloud function |
| [`docs/ORVIX_STREAM_SERVER_MOD.md`](docs/ORVIX_STREAM_SERVER_MOD.md) | Why and how Orvix patches `stream-server` |
| [`docs/BACKEND_PORTABILITY.md`](docs/BACKEND_PORTABILITY.md) | Keeping backend code behind Orvix interfaces |
| [`docs/SUPABASE_SECURITY.md`](docs/SUPABASE_SECURITY.md) | Table access model, RPCs and functions |
| [`docs/ios-legacy-build.md`](docs/ios-legacy-build.md) | Modern vs Legacy iOS builds |
| [`docs/CODE_SIGNING_INTEGRATION_PLAN.md`](docs/CODE_SIGNING_INTEGRATION_PLAN.md) | SignPath integration plan for Windows |
| [`CODE_SIGNING_POLICY.md`](CODE_SIGNING_POLICY.md) · [`PRIVACY.md`](PRIVACY.md) · [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) | Policies and notices |
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) · [`docs/ROADMAP.md`](docs/ROADMAP.md) | v0.5-era architecture and roadmap, kept for history |
| [`docs/archive/README.legacy-v0.5.md`](docs/archive/README.legacy-v0.5.md) | The previous README, preserved verbatim |
| [`AGENTS.md`](AGENTS.md) | Branch, release and change-scope rules |

<br>

<div align="center">

<img src="docs/readme/divider.svg" width="60%" alt="">

<sub>Orvix is an independent open-source project, built in the open by <a href="https://github.com/ish4ra">@ish4ra</a>.<br>
Official builds come only from <a href="https://github.com/ish4ra/Orvix/releases">GitHub Releases</a>.</sub>

</div>
