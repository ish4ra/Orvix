# Orvix compliance checklist

This checklist records Orvix's licensing, notice and privacy state as of 2026-12-07. It reflects the `integration/consolidate-v0.7.10-beta4` line, whose version is `0.7.10-beta.4+4227`.

It prepares two things:

- the SignPath Foundation application described in [`CODE_SIGNING_POLICY.md`](../CODE_SIGNING_POLICY.md) and [`CODE_SIGNING_INTEGRATION_PLAN.md`](CODE_SIGNING_INTEGRATION_PLAN.md);
- open-source distribution in general.

It is an engineering record, not legal advice. Items marked **Owner action** need a decision from the project owner. Nothing in this checklist changes app behaviour.

> SignPath Foundation's current conditions were not re-read for this checklist; signpath.org was not reachable from the environment it was written in. Confirm the current conditions on signpath.org before applying.

## Owner actions

| # | Gap | Where | Decision needed |
| --- | --- | --- | --- |
| 1 | Default Stremio source providers ship with the app, and the built-in Torrentio default cannot be removed in the app | `lib/services/source_provider_service.dart` | Keep, change or remove the defaults ([details](#1-default-stremio-source-providers)) |
| 2 | No confirmed licence for the Android `libstream_server.so` binaries | `tools/prepare_android_native.sh`, `THIRD_PARTY_NOTICES.md` | Confirm the licence or replace the binaries ([details](#2-android-libstream_serverso-licence)) |
| 3 | Usage analytics cannot be turned off | `PRIVACY.md`, `lib/main.dart`, `lib/services/orvix_telemetry_service.dart` | Add an analytics switch, or document why there is none ([details](#3-no-analytics-opt-out)) |
| 4 | The AltStore / SideStore source still lists v0.7.9-beta.64 | `store.json` | Choose the track and update the source ([details](#4-storejson-lists-v079-beta64)) |

## Project licence

- [x] Orvix's own code is **AGPL-3.0-only**: the full licence is in [`LICENSE`](../LICENSE), and the README and the code signing policy state it. AGPL-3.0 is OSI-approved.
- [x] The source is public at https://github.com/ish4ra/Orvix. Release builds come only from `.github/workflows/prerelease.yml` on GitHub-hosted runners (`ubuntu-latest`, `windows-latest`, `macos-15`), the same runners `ci.yml` uses.
- [x] [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md) states that bundled components keep their own licences.

## Dart and Flutter package inventory

Method: every package in `pubspec.lock` was resolved with Flutter 3.50.2 (Dart 3.14.2). Each package's licence file was read from the pub cache at the locked version and classified by its text.

| Licence | Packages |
| --- | --- |
| BSD-3-Clause | 91, plus the 4 Flutter SDK packages |
| MIT | 47 |
| Apache-2.0 | 9: `app_links` (4 packages), `clock`, `fake_async`, `material_color_utilities`, `retry`, `rxdart` |
| BSD-2-Clause | 5: the `sqflite` packages |
| LGPL-3.0 | 1: `ffmpeg_kit_flutter_new_https` 2.6.2 |
| MPL-2.0 | 1: `dbus` 0.7.15, used only by the Linux implementations of `file_picker` and `wakelock_plus`. Orvix ships no Linux build. |
| CC0-1.0 | 1: `simple_icons` |
| Git (Debrify fork) | 2: `media_kit`, `media_kit_video` (see [below](#media_kit-fork-debrify-709eca3a)) |

No package is GPL, AGPL (apart from the fork's repository, below) or without a licence file. Every licence above is compatible with distributing Orvix under AGPL-3.0-only.

Direct dependencies and their notice coverage:

| Package | Version | Licence | In `THIRD_PARTY_NOTICES.md` |
| --- | --- | --- | --- |
| archive | 4.3.0 | MIT | yes |
| cached_network_image | 3.4.1 | MIT | yes |
| crypto | 3.0.7 | BSD-3-Clause | yes |
| ffmpeg_kit_flutter_new_https | 2.6.2 | LGPL-3.0 | Windows only (see [A](#notice-corrections)) |
| file_picker | 13.5.0 | MIT | yes |
| flutter_secure_storage | 11.2.0 | BSD-3-Clause | yes |
| http | 1.6.0 | BSD-3-Clause | yes |
| media_kit, media_kit_video | Debrify fork `709eca3a` | MIT package files; AGPL-3.0-only repository | as MIT (see [B](#notice-corrections)) |
| media_kit_libs_video | 1.0.7 | MIT | only the Windows variant by name (see [C](#notice-corrections)) |
| mobile_scanner | 6.0.11 | BSD-3-Clause | yes |
| package_info_plus | 10.2.2 | BSD-3-Clause | yes |
| path_provider | 2.1.6 | BSD-3-Clause | yes |
| qr_flutter | 4.1.0 | BSD-3-Clause | yes |
| shared_preferences | 2.5.5 | BSD-3-Clause | yes |
| simple_icons | 16.23.0 | CC0-1.0 | yes |
| supabase_flutter | 2.15.4 | MIT | yes |
| url_launcher | 6.3.2 | BSD-3-Clause | yes |
| video_player | 2.14.1 | BSD-3-Clause | yes |
| video_player_avfoundation (override, pinned) | 2.12.1 | BSD-3-Clause | as a Flutter team package |
| window_manager | 0.5.2 | MIT | yes |

The Legacy iOS build replaces `ffmpeg_kit_flutter_new_https` with the stand-in package in `tools/ios_legacy/packages/`. That package has no plugin section, so the Legacy IPA links no FFmpegKit native code.

## Bundled native components

| Component | Products | Licence | Status |
| --- | --- | --- | --- |
| Flutter engine | all | BSD-3-Clause plus the engine's own notices (`NOTICES.Z`) | listed |
| libmpv (media-kit builds) | Windows; Android (full flavour); macOS and iOS through media_kit | LGPL-2.1-or-later build for Windows; the bundled libraries keep their licences | listed |
| FFmpeg and ffprobe command-line tools (BtbN static LGPL Win64 build) | Windows | LGPL-2.1-or-later; `licenses/ffmpeg/NOTICE.txt` is written into the package | listed |
| FFmpegKit native libraries | Windows, Android, macOS, Modern iOS | LGPL-3.0 wrapper; FFmpeg under its build terms | listed for Windows only (see [A](#notice-corrections)) |
| `orvix-stream-server.exe` (Orvix mod of `stremio-native/stream-server`) | Windows | MIT; [`licenses/stream-server/`](../licenses/stream-server/) is copied into the package | listed |
| `libstream_server.so`, `libc++_shared.so` from `stremio-native/stremio-android` v1.2.4 | Android Mobile, Android TV | **unconfirmed**; `libc++` is Apache-2.0 WITH LLVM-exception | **Owner action 2** |
| rustls-platform-verifier AAR | Android | MIT or Apache-2.0 | listed |
| `orvix-media-engine.exe` (`tools/orvix-media-engine`) | Windows | Orvix's own code (AGPL-3.0-only); Go standard library only, no third-party modules | n/a |
| Noto Sans Sinhala | all | SIL OFL 1.1 ([`assets/fonts/OFL.txt`](../assets/fonts/OFL.txt)) | listed |
| Inno Setup runtime | Windows installer | Inno Setup License | listed |

## media_kit fork (Debrify `709eca3a`)

`pubspec.yaml` pins `media_kit` and `media_kit_video` to `packages/media_kit_patched` and `packages/media_kit_video_patched` in `https://github.com/varunsalian/debrify.git` at commit `709eca3a0828f2b5bfdaf153ab6a0c00a89c5f2d`. At that commit:

- **The Debrify repository** has an AGPL-3.0 `LICENSE`. Its README states that "Debrify's original source code" is licensed **AGPL-3.0-only**, and that "third-party components and assets remain under their respective licenses".
- **Both patched packages** keep upstream media_kit's MIT `LICENSE` (Copyright (c) 2021 & onwards Hitesh Kumar Saini). `media_kit_video_patched/PATCHES.md` says "Upstream LICENSE is retained."
- **Compatibility:** read either way (the patches as MIT, or as Debrify's AGPL-3.0-only code), the fork can be distributed inside Orvix, because Orvix is itself AGPL-3.0-only.
- **Obligations:**
  - Keep the MIT notice.
  - Keep the corresponding source available: the fork commit is public and pinned by hash.
  - Do not use Debrify's name or logo as Orvix branding (Debrify's `TRADEMARKS.md`). Orvix's documentation mentions Debrify only to describe where code or behaviour came from, which that policy permits.
- [ ] **Notice correction B**: see below.

## Owner-action details

### 1. Default Stremio source providers

What the code does (`lib/services/source_provider_service.dart`):

- **Torrentio is built in.**
  - The default is `String.fromEnvironment('PIKORA_TORRENTIO_URL', defaultValue: 'https://torrentio.strem.fun')`.
  - No workflow passes that define, so every release, stable or beta, ships with the public Torrentio URL.
  - `removeAddonUrl` only clears a saved override; `getAddonUrls` then falls back to the built-in URL. A user cannot remove Torrentio in the app.
- **Comet and MediaFusion** (`https://comet.elfhosted.com`, `https://mediafusion.elfhosted.com`) are added to the user's provider list once, and can be removed. A marker key stops them from being re-added.
- **A comment contradicts the code.** The comment above `_bundledTorrentioProvider` says a distributor may inject an endpoint "without putting a public index URL in source control", but the `defaultValue` is a public URL in source control.

Documentation that describes this:

- [`docs/ARCHITECTURE.md`](ARCHITECTURE.md#source-providers) is now accurate.
- `README.md`, in its **Defaults** bullet, correctly says Torrentio is built in.
- `README.md`, in the **Your sources, your responsibility** note under *Configuration model*, says fresh installs are seeded with "public, removable add-on endpoints". That is not true for Torrentio. Update it together with the decision below.

Decision needed: keep the defaults as they are and document them; make the built-in Torrentio removable; or ship without default providers (build with an empty `PIKORA_TORRENTIO_URL` and stop seeding Comet and MediaFusion). The last two change runtime behaviour. They need their own change with tests, and are deliberately not made here.

### 2. Android `libstream_server.so` licence

- `tools/prepare_android_native.sh` downloads the `stremio-native/stremio-android` v1.2.4 release APKs and checks their SHA-256. It extracts `libstream_server.so` and `libc++_shared.so` for each ABI, and they ship in every Android Mobile and Android TV APK.
- `THIRD_PARTY_NOTICES.md` already says the licence is "being confirmed": the upstream repository has no top-level licence file.
- Decision needed: get written licence terms for these binaries from upstream and record them in `THIRD_PARTY_NOTICES.md`, or replace them with a build whose licence is known.

### 3. No analytics opt-out

- `lib/main.dart` calls `OrvixTelemetryService.instance.initialize()` on every start. Telemetry runs for signed-in and signed-out users. It sends:
  - a session start;
  - a heartbeat every 60 seconds in the foreground;
  - session end;
  - events;
  - redacted errors.
- [`PRIVACY.md`](../PRIVACY.md) discloses this, including the server-side country lookup (through `country.is` when the hosting platform supplies no country). It also states: "There is currently no in-app switch to turn analytics off."
- PRIVACY.md also says no automatic retention period is defined for analytics or account data.
- Decision needed: add an analytics switch (opt-out or opt-in) and update PRIVACY.md, or keep the current behaviour and keep it disclosed. A switch is a behaviour change for its own PR.

### 4. `store.json` lists v0.7.9-beta.64

- `store.json`, the AltStore / SideStore source, lists one version: `0.7.9`, build `4209`, which downloads `Orvix-v0.7.9-beta.64-iOS.ipa` (dated 2026-10-09).
- Since then, v0.7.9 stable (build 4223) and v0.7.10-beta.4 (build 4227) have been published. The v0.7.9 release notes point iPhone and iPad users to this source, so they receive the beta.64 build listed as 0.7.9.
- `prerelease.yml` builds a candidate `store.json` (artifact `altstore-source`) for every all-platform release, but by design never commits it: "store.json changes go to develop through a normal PR".
- Decision needed: should the source follow stable releases or betas? Then open a PR with the candidate `store.json` from the matching release run.

## Notice corrections

These are documentation fixes. They are not made here, so that the owner can review the wording.

- [ ] **A.** Add FFmpegKit (`ffmpeg_kit_flutter_new_https`, LGPL-3.0) to the Android and macOS sections of `THIRD_PARTY_NOTICES.md`, and note the Modern iOS IPA. The plugin has Android, iOS and macOS implementations, and Orvix calls it on Android, Windows and macOS (`EmbeddedSubtitleExtractorService`).
- [ ] **B.** Reword the media_kit fork row: upstream media_kit files are MIT, and Debrify's repository and original code are AGPL-3.0-only.
- [ ] **C.** Optionally name `media_kit_libs_video` (MIT) in "All platforms".

## SignPath readiness

From [`CODE_SIGNING_POLICY.md`](../CODE_SIGNING_POLICY.md) and the repository state:

- [x] OSI-approved licence, public repository, privacy policy, third-party notices and code signing policy, with roles and official artifacts defined.
- [x] Release builds only on GitHub-hosted runners, from `prerelease.yml`.
- [x] Releases are verified before they are published: `tools/publish_orvix_release.sh` uploads to a draft, checks every expected asset, then publishes.
- [x] The files to be signed are Orvix's own Windows binaries only: `orvix.exe`, `orvix-media-engine.exe` and the installer. Third-party binaries are not signed.
- [ ] Multi-factor authentication on GitHub (and later SignPath) for every member. This cannot be verified from the repository; the owner confirms it.
- [ ] Owner actions 1 and 3 affect the Windows app that SignPath would sign; decide them before applying. Owner actions 2 and 4 affect Android and iOS distribution.
- [ ] Windows signing integration, after approval: [`CODE_SIGNING_INTEGRATION_PLAN.md`](CODE_SIGNING_INTEGRATION_PLAN.md).
- [ ] Re-read SignPath Foundation's current conditions before applying (see the note at the top).
