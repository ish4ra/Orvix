# Orvix Architecture

Orvix is a Flutter/Dart media hub: catalogs and metadata, Stremio-compatible source providers, cloud and debrid services, built-in Free P2P streaming, and its own players. One codebase builds every product:

| Product | How it is built | Release asset |
| --- | --- | --- |
| Windows x64 | committed `windows/` runner, Inno Setup installer (`installer/orvix.iss`) | `Orvix-Setup-v<version>-Windows-x64.exe` installer and portable ZIP |
| macOS | project generated in CI | `Orvix-v<version>-macOS.zip` (not notarized) |
| Android Mobile | project generated in CI | universal APK plus `arm64-v8a`, `armeabi-v7a` and `x86_64` APKs |
| Android TV | project generated in CI, built with `--dart-define=ORVIX_TV=true` | `Orvix-v<version>-Android-TV.apk` |
| iPhone / iPad | project generated in CI, two profiles (see [Builds and releases](#builds-and-releases)) | unsigned Modern and Legacy sideload IPAs |

`lib/services/platform_profile.dart` turns the `ORVIX_TV` flag into `PlatformProfile.isAndroidTv` / `isAndroidMobile`. Android TV has its own shell, focus handling and screens; everything else is shared.

## Directory layout

```text
lib/
├─ main.dart, app.dart     app start-up, Supabase and telemetry initialization, shell
├─ screens/                phone, tablet and desktop screens; player_screen.dart (MPV),
│                          android_exo_player_screen.dart (ExoPlayer), TV source browser,
│                          TV QR scanner
├─ tv/                     Android TV shell, focus, theme and widgets
├─ services/               catalogs, sources, clouds and debrid, Free P2P, playback,
│                          subtitles and AI Sinhala, accounts and sync, telemetry, updates
├─ widgets/, models/, utils/
test/                      Flutter unit and widget tests
tools/                     CI build helpers: Android, macOS and iOS project patching, signing,
│                          branding, APK/IPA verification, release publishing
├─ orvix-media-engine/     Go media engine bundled with Windows
├─ ios_legacy/             Legacy iOS dependency overrides and overlay files
└─ tests/                  Python tests for the build helpers
supabase/                  database migrations, Edge Functions, SQL tests, email templates
control-center/            owner-only analytics console (static web app) and its tests
windows/, installer/       committed Windows runner and Inno Setup script
docs/                      design notes, runbooks and release notes
*.go, ui/                  legacy v0.2 Go prototype (see the end of this document)
```

## Product layers

```text
UI
├─ Home / Discover / Search / Movie and TV details / Seasons and episodes
├─ Library / Watchlist / Continue Watching
├─ Sources: source picker (Android TV: full-screen source browser)
├─ Clouds: PikPak, TorBox, Real-Debrid, Premiumize
├─ Account: optional Orvix account, TV sign-in by QR code or TV code
├─ Settings: player engine, subtitles, AI Sinhala, skip segments, app updates
├─ Support
└─ Player: MPV (media_kit / libmpv) everywhere; ExoPlayer (Media3) on Android

Services (lib/services)
├─ CatalogService               Cinemeta, AIOMetadata and IMDb charts
├─ SourceProviderService        Stremio-compatible add-ons, ranking, pinning
├─ CloudPreferencesService      preferred cloud: PikPak, TorBox, Real-Debrid or Premiumize
├─ PikPakService, PikPakTransferService, TorBoxService, RealDebridService, PremiumizeService
├─ LocalTorrentService, FreeP2pLiveProbeService      Free P2P streaming and live probes
├─ OrvixMediaEngineService, LocalMediaBridgeService  Windows media engine, local media proxy
├─ PlaybackService, PlayerEnginePreferencesService
├─ OnlineSubtitleService, SubDlTranscriptService, EmbeddedSubtitleExtractorService
├─ AiSinhalaSubtitleService     AI Sinhala subtitles (see docs/AI_SINHALA_SUBTITLES.md)
├─ SkipSegmentService           intro and recap segments from IntroDB
├─ OrvixAccountService          account, sync and provider-credential sync
├─ TvDeviceLoginService         TV QR sign-in
├─ OrvixTelemetryService        usage analytics and error diagnostics
├─ AppUpdateService, PublicReleaseDiscovery, UpdatePromptPolicy, ReleaseVersion
└─ MediaStateService            Library, Watchlist, Continue Watching, resume state

Platform
├─ secure storage for tokens and credentials; shared preferences for settings
├─ media_kit / libmpv (pinned media_kit fork), Media3 ExoPlayer on Android
└─ bundled native helpers: stream server, media engine, FFmpeg (see below)
```

## Source providers

Sources come from Stremio-compatible add-ons. `SourceProviderService.getAddonUrls()` queries every configured provider in parallel and merges the results into one ranked list. The defaults are not purely user-configured:

- **Torrentio is built in.** The default comes from `String.fromEnvironment('PIKORA_TORRENTIO_URL', defaultValue: 'https://torrentio.strem.fun')`. No workflow passes that define, so every release uses the public Torrentio URL. A user can replace it, but removing it in the app only clears the saved override, and the built-in default returns. Only a build with `--dart-define=PIKORA_TORRENTIO_URL=` (empty) ships without it.
- **Comet and MediaFusion (ElfHosted public instances) are added once** on first run, and can be removed from Provider configuration. A marker key stops them from being re-added.
- **User additions:** any other add-on URL, plus an optional AIOStreams manifest that is kept on the device only.

Whether Orvix should keep shipping these defaults is an **open decision for the project owner**. Until that decision is made, the defaults are documented here as they are and are not changed. See [`COMPLIANCE_CHECKLIST.md`](COMPLIANCE_CHECKLIST.md).

## Playback

1. The user picks a movie or episode. Orvix asks the providers for sources and ranks them. Quick Play and pinned sources choose automatically; the source picker lets the user choose.
2. Depending on the source and settings, Orvix resolves a playable stream:
   - **Cloud and debrid:** the source is sent to the preferred cloud (PikPak, TorBox, Real-Debrid or Premiumize), which returns a playable URL. Existing items in the user's cloud library can be played directly.
   - **Free P2P:** the torrent is streamed through the local stream server at `127.0.0.1:11470`. Live probes measure which torrents actually deliver data, and a successful probe can hand its warm session to playback.
   - **Direct HTTP streams** play without a cloud service.
3. The stream opens in the player for the platform and setting:
   - Windows, macOS and iOS use MPV (media_kit / libmpv, the pinned fork commit in `pubspec.yaml`).
   - Android has an **Auto / ExoPlayer / MPV** setting. Auto resolves through `AndroidPlayerDefaults`: **ExoPlayer on Android TV, MPV on phones and tablets**. See [`android-exoplayer.md`](android-exoplayer.md).
4. Resume and Continue Watching state is stored locally and, with an Orvix account, synced.

PikPak relies on community-observed endpoints, so that integration may need maintenance when PikPak changes its API.

## Native helpers

| Platform | Free P2P stream server | Other helpers |
| --- | --- | --- |
| Windows | `orvix-stream-server.exe`: the Orvix mod of `stremio-native/stream-server` ([`ORVIX_STREAM_SERVER_MOD.md`](ORVIX_STREAM_SERVER_MOD.md)), downloaded from this repository's `stream-server-orvix-v0.1.8.3` release and checked against GitHub's SHA-256 digest | `orvix-media-engine.exe` built from `tools/orvix-media-engine` (Go, local HTTP API for subtitle preparation, audio windows and media proxying); FFmpeg and ffprobe from BtbN's static LGPL Win64 build |
| Android | `libstream_server.so` taken from the pinned `stremio-native/stremio-android` v1.2.4 APKs by `tools/prepare_android_native.sh` (SHA-256 checked) | Android Mobile: full libmpv build for media_kit (pinned JAR hashes, `tools/configure_android_mobile_media_kit.py`) |
| macOS | `orvix-stream-server`: a universal (`arm64` and `x86_64`) build of the stream server, built by the `macos-engine` job with `tools/build_macos_stream_engine.sh` and bundled into the app by `tools/bundle_macos_stream_engine.sh` ([`MACOS.md`](MACOS.md)) | — |
| iOS | none: Free P2P is not available on iOS | — |

## Subtitles and AI Sinhala

Players render embedded text and image subtitles and external files. Online subtitles come from OpenSubtitles (v3 add-on and an exact-file REST lookup through the backend) and SubDL (through the backend). AI Sinhala translates English subtitles into Sinhala through Supabase Edge Functions; its design and platform differences are in [`AI_SINHALA_SUBTITLES.md`](AI_SINHALA_SUBTITLES.md).

## Accounts, sync and backend

The Orvix account is optional. Library, Watchlist, Continue Watching and preferences are stored on the device first and synced through Supabase when signed in. While signed in, connecting TorBox, Real-Debrid, Premiumize or PikPak also uploads that provider's sign-in data to a credential store tied to the account, so other signed-in devices can use it; disconnecting removes it ([`PRIVACY.md`](../PRIVACY.md)). That credential store's server-side code is not in this repository. App code reaches the backend through the backend-neutral boundary in `lib/services/orvix_account_backend.dart` ([`BACKEND_PORTABILITY.md`](BACKEND_PORTABILITY.md)).

Supabase Edge Functions in `supabase/functions/`:

- `delete-account`
- `opensubtitles-exact`
- `subdl-transcript`
- `translate-subtitle-si`
- `transcribe-audio-si`
- `tv-login-link`
- `tv-login-exchange`
- the `supporters-*` webhooks
- `orvix-telemetry`
- `orvix-admin`
- `orvix-internal-update` (dormant, see below)

Database security notes are in [`SUPABASE_SECURITY.md`](SUPABASE_SECURITY.md).

## Telemetry and the Control Center

`OrvixTelemetryService` sends a session start, a heartbeat every 60 seconds in the foreground, session end, events and redacted errors to the `orvix-telemetry` Edge Function. What is collected is described in [`PRIVACY.md`](../PRIVACY.md). There is currently no in-app switch to turn analytics off.

The owner-only **Control Center V2** reads aggregated data through the `orvix-admin` Edge Function (per-view API, contract version 2). Its database aggregation is in `supabase/migrations/20261203120000_control_center_v2_analytics.sql`, and its static console is in `control-center/web/`, published separately on the owner's site. Details: [`control-center/ARCHITECTURE.md`](control-center/ARCHITECTURE.md). Deployment: [`control-center/DEPLOY_RUNBOOK.md`](control-center/DEPLOY_RUNBOOK.md).

## Updates

Update checks use only **public GitHub releases** of this repository. No account is needed.

- `PublicReleaseDiscovery` lists published releases, parses their tags with `ReleaseVersion` (Semantic Versioning precedence), and picks the asset for the running product: the APK for the device's ABI or the universal APK, the Android TV APK, the Windows installer, or the macOS ZIP. iPhone and iPad open the release page.
- Automatic checks at start-up offer **stable releases only**. **Settings › App updates › Check for updates** also offers prereleases.
- `UpdatePromptPolicy` remembers *Later* for one version for 24 hours.
- Android verifies a downloaded APK before opening the installer. Windows installs through a handoff helper that waits for Orvix to exit. macOS shows the downloaded ZIP in Finder.
- `private_update_channel.dart` is **dormant**. The owner-only channel through `orvix-internal-update` and draft releases is not constructed anywhere in the app ([`private-updates.md`](private-updates.md)).

## Builds and releases

- **`pubspec.yaml` is the version source of truth** (`X.Y.Z-stage.N+BUILD`). `+BUILD` is the Android versionCode and must stay above 4205.
- **`.github/workflows/ci.yml` validates and never publishes.** Its eight jobs are:
  - `quality`: analyze, Flutter tests, Go, Deno and Python tests, and build-helper checks
  - `windows`
  - `android-mobile`
  - `android-mobile-install`
  - `android-tv`
  - `macos`
  - `ios-modern`
  - `ios-legacy`
- **`.github/workflows/prerelease.yml` is the only publishing workflow.** It builds every product, bundles and smoke-tests the native helpers, and verifies each APK and IPA. `tools/publish_orvix_release.sh` then uploads to a draft release and checks every expected asset before publishing.
- **Android, macOS and iOS projects are not committed.** CI runs `flutter create`, then the scripts in `tools/` patch the generated project: manifest, Kotlin, Gradle, signing, branding and native libraries.
- **iOS has two profiles** (`tools/ios_profiles.py`):
  - **Modern** (iOS 15.5 or later) is built with stable Flutter.
  - **Legacy** (iOS 12 or later) is built with Flutter 3.32.8. Its dependency overrides in `tools/ios_legacy/` are copied in only during that build, so they never affect other products ([`ios-legacy-build.md`](ios-legacy-build.md)).
  - Both IPAs are unsigned, for sideloading. `store.json` is the AltStore / SideStore source for the Modern IPA.
- **Code signing:** Windows and macOS builds are not code signed or notarized yet. See [`CODE_SIGNING_POLICY.md`](../CODE_SIGNING_POLICY.md) and [`CODE_SIGNING_INTEGRATION_PLAN.md`](CODE_SIGNING_INTEGRATION_PLAN.md).

## Legacy prototype

The root Go files (`main_windows.go`, `pikpak.go`, `search.go`, `server.go`, `go.mod`) and the `ui/` directory belong to the older v0.2 prototype. They are kept for reference and are not the architecture for new Orvix features. The current Go code is `tools/orvix-media-engine`.
