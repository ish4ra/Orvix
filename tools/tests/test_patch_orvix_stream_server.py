"""The Orvix stream-server patch must stay strictly additive.

AI Sinhala V2 (Phase 4, decision D8) adds a progressive subtitle route. These
tests apply the patch to a minimal stand-in for the pinned upstream sources
(only the exact anchors the script relies on) and check that:

- every route and handler the patch already produced is still there,
  unchanged and in the same order;
- the progressive handlers are only appended, and their routes only
  inserted after the existing exact-file route;
- the new route keeps the security conventions (http(s) only, no local or
  private hosts for remote URLs, FFmpeg protocol whitelist, child killed when
  the client goes away);
- the Dart client and the Rust route agree on paths, parameters and headers;
- ci.yml and prerelease.yml treat the patch script the same way.
"""

import importlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "tools" / "patch_orvix_stream_server.py"
sys.path.insert(0, str(ROOT / "tools"))

patch = importlib.import_module("patch_orvix_stream_server")

CI = (ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
PRERELEASE = (ROOT / ".github" / "workflows" / "prerelease.yml").read_text(
    encoding="utf-8"
)
DART_BACKEND = (
    ROOT / "lib" / "ai_subtitles" / "acquire" / "extraction" / "stream_server_backend.dart"
).read_text(encoding="utf-8")

ENGINE_RS = """use std::path::PathBuf;

impl Engine {
    pub async fn find_subtitle_tracks(&self) -> Vec<SubtitleTrack> {
        Vec::new()
    }

    pub async fn get_peer_stats(&self) -> Vec<PeerStat> {
        Vec::new()
    }

    pub async fn extract_embedded_subtitle(&self) {
        let mut cmd = tokio::process::Command::new("ffmpeg");
        cmd.arg("-y");
    }
}

async fn probe_embedded_subtitles(path: &str) {
    let output = tokio::process::Command::new("ffprobe")
        .args([
            "-v",
        ])
        .output()
        .await;
}
"""

FFMPEG_SETUP_RS = """use std::process::Command;

fn command_available(command: &str) -> bool {
    Command::new(command)
        .arg("-version")
        .output()
        .map(|o| o.status.success())
        .unwrap_or(false)
}
"""

SUBTITLES_RS = """use crate::state::AppState;

#[derive(serde::Deserialize)]
pub struct SubtitlesTracksQuery {
    pub upstream: Option<String>,
}

pub async fn subtitles_tracks() {}

pub async fn get_subtitles_vtt() {}

pub async fn proxy_subtitles_vtt() {}
"""

LIB_RS = """use axum::{Router, routing::get};

fn router() -> Router {
    Router::new()
        .route("/proxy", get(routes::proxy::proxy))
        .route(
            "/{infoHash}/{fileIdx}",
            get(routes::stream::stream_video),
        )
        .route(
            "/subtitles.vtt",
            get(routes::subtitles::proxy_subtitles_vtt),
        )
        .route(
            "/{infoHash}/{fileIdx}/subtitles.vtt",
            get(routes::subtitles::get_subtitles_vtt),
        )
        .route("/subtitlesTracks", get(routes::subtitles::subtitles_tracks))
}
"""

EXISTING_ROUTES = [
    '"/proxy"',
    '"/{infoHash}/{fileIdx}"',
    '"/subtitles.vtt"',
    '"/orvix/capabilities"',
    '"/orvix/{infoHash}/resolve-file"',
    '"/orvix/remote/subtitlesTracks"',
    '"/orvix/audio-window"',
    '"/orvix/remote/embedded/{trackId}/subtitles.vtt"',
    '"/{infoHash}/{fileIdx}/embedded/{trackId}/subtitles.vtt"',
    '"/{infoHash}/{fileIdx}/subtitles.vtt"',
    '"/subtitlesTracks"',
]

EXISTING_HANDLERS = [
    "pub async fn subtitles_tracks(",
    "pub async fn orvix_capabilities(",
    "pub async fn orvix_audio_window(",
    "pub async fn orvix_remote_subtitles_tracks(",
    "pub async fn get_remote_embedded_subtitles_vtt(",
    "pub async fn orvix_resolve_file(",
    "pub async fn get_exact_embedded_subtitles_vtt(",
    "pub async fn get_subtitles_vtt(",
    "pub async fn proxy_subtitles_vtt(",
]


def make_checkout(directory: Path) -> Path:
    files = {
        "Cargo.toml": "[workspace]\n",
        "enginefs/src/engine.rs": ENGINE_RS,
        "server/src/ffmpeg_setup.rs": FFMPEG_SETUP_RS,
        "server/src/routes/subtitles.rs": SUBTITLES_RS,
        "server/src/lib.rs": LIB_RS,
    }
    for name, text in files.items():
        path = directory / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
    return directory


def read(root: Path, name: str) -> str:
    return (root / name).read_text(encoding="utf-8")


class PatchFixture(unittest.TestCase):
    def setUp(self) -> None:
        self._temp = tempfile.TemporaryDirectory()
        base = Path(self._temp.name)
        # Before: only the patch steps that existed before Phase 4.
        self.before = make_checkout(base / "before")
        patch.patch_engine(self.before)
        patch.patch_ffmpeg_setup(self.before)
        patch.patch_subtitles_route(self.before)
        patch.patch_router(self.before)
        # After: the full script, as the build runs it.
        self.after = make_checkout(base / "after")
        result = subprocess.run(
            [sys.executable, str(SCRIPT), str(self.after)],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        self.subtitles = read(self.after, "server/src/routes/subtitles.rs")
        self.lib = read(self.after, "server/src/lib.rs")

    def tearDown(self) -> None:
        self._temp.cleanup()


class AdditivePatchTest(PatchFixture):
    def test_engine_and_ffmpeg_setup_are_unchanged_by_phase_4(self) -> None:
        for name in ("enginefs/src/engine.rs", "server/src/ffmpeg_setup.rs"):
            self.assertEqual(read(self.before, name), read(self.after, name))

    def test_progressive_handlers_are_only_appended(self) -> None:
        before = read(self.before, "server/src/routes/subtitles.rs").rstrip("\n")
        self.assertTrue(
            self.subtitles.startswith(before),
            "every existing subtitle handler must be byte-for-byte unchanged",
        )
        appended = self.subtitles[len(before):]
        self.assertIn("get_exact_embedded_subtitles_progressive_srt", appended)
        self.assertIn("get_remote_embedded_subtitles_progressive_srt", appended)
        for handler in EXISTING_HANDLERS:
            self.assertEqual(self.subtitles.count(handler), 1, handler)
            self.assertNotIn(handler, appended)

    def test_routes_are_only_inserted(self) -> None:
        before = read(self.before, "server/src/lib.rs")
        removed = self.lib.replace(patch.PROGRESSIVE_ROUTES, "", 1)
        self.assertEqual(removed, before)
        positions = [self.lib.index(route) for route in EXISTING_ROUTES]
        self.assertEqual(positions, sorted(positions), "existing route order")
        for route in EXISTING_ROUTES:
            self.assertEqual(self.lib.count(route), 1, route)
        exact_vtt = self.lib.index(
            '"/{infoHash}/{fileIdx}/embedded/{trackId}/subtitles.vtt"'
        )
        for route in (
            '"/orvix/remote/embedded/{trackId}/progressive.srt"',
            '"/{infoHash}/{fileIdx}/embedded/{trackId}/progressive.srt"',
        ):
            self.assertEqual(self.lib.count(route), 1, route)
            self.assertGreater(self.lib.index(route), exact_vtt)

    def test_patch_refuses_to_apply_twice(self) -> None:
        with self.assertRaises(SystemExit):
            patch.patch_progressive_subtitles_route(self.after)
        with self.assertRaises(SystemExit):
            patch.patch_progressive_router(self.after)

    def test_verify_requires_the_progressive_route(self) -> None:
        patch.verify(self.after)
        with self.assertRaises(SystemExit):
            patch.verify(self.before)


class ProgressiveRouteSafetyTest(PatchFixture):
    def appended(self) -> str:
        return self.subtitles[self.subtitles.index("OrvixProgressiveQuery") - 200:]

    def test_ffmpeg_is_killed_when_the_client_goes_away(self) -> None:
        code = self.appended()
        self.assertIn("cmd.kill_on_drop(true);", code)
        self.assertIn("Body::from_stream(body)", code)
        self.assertIn("Some(child)", code, "the body owns the child")
        self.assertIn(".stderr(std::process::Stdio::null())", code)
        self.assertIn('"-nostdin"', code)

    def test_ffmpeg_command_streams_srt_from_the_requested_point(self) -> None:
        code = self.appended()
        for needle in (
            '["-ss", &from_seconds]',
            '["-to", &end_seconds]',
            '"-copyts"',
            '"-flush_packets"',
            '"pipe:1"',
            '"0:s:{}"',
        ):
            self.assertIn(needle, code)
        self.assertLess(code.index('"-ss"'), code.index('"-i"'), "input seeking")
        # FFmpeg ignores -t before -i for a converted subtitle and reads the
        # whole file. -to is on the container's clock because of -copyts.
        self.assertGreater(code.index('"-to"'), code.index('"-i"'), "output limit")
        self.assertNotIn('"-t"', code)
        self.assertIn("start_ms.unwrap_or(0) + from_ms + window_ms", code)

    def test_remote_urls_are_validated(self) -> None:
        code = self.appended()
        self.assertIn('matches!(parsed.scheme(), "http" | "https")', code)
        for needle in (
            'domain == "localhost"',
            "ip.is_loopback()",
            "ip.is_private()",
            "ip.is_link_local()",
            "to_ipv4_mapped()",
        ):
            self.assertIn(needle, code)
        self.assertIn('"-protocol_whitelist"', code)
        self.assertIn('ORVIX_PROGRESSIVE_REMOTE_PROTOCOLS: &str = "http,https,tcp,tls"', code)
        self.assertIn('ORVIX_PROGRESSIVE_LOCAL_PROTOCOLS: &str = "http,tcp"', code)

    def test_exact_route_targets_only_this_servers_own_stream(self) -> None:
        code = self.appended()
        self.assertIn("hex::decode(&info_hash).is_err()", code)
        self.assertIn('"http://{}/{}/{}"', code)
        self.assertIn("Ipv4Addr::LOCALHOST", code)
        # 404 means "route missing" to the client; a missing engine is 503.
        self.assertIn("StatusCode::SERVICE_UNAVAILABLE", code)
        self.assertNotIn("StatusCode::NOT_FOUND", code)

    def test_existing_headers_are_not_touched(self) -> None:
        before = read(self.before, "server/src/routes/subtitles.rs")
        for header in ("x-orvix-exact-file", "x-orvix-remote-file", "text/vtt"):
            self.assertEqual(
                before.count(header),
                self.subtitles[: len(before.rstrip("\n"))].count(header),
            )


class ClientContractTest(unittest.TestCase):
    def test_dart_client_and_rust_route_agree(self) -> None:
        rust = patch.PROGRESSIVE_SUBTITLES_RS + patch.PROGRESSIVE_ROUTES
        self.assertIn("/embedded/${track.trackIndex}/progressive.srt", DART_BACKEND)
        self.assertIn("/orvix/remote/embedded/${track.trackIndex}/progressive.srt", DART_BACKEND)
        self.assertIn("/embedded/{trackId}/progressive.srt", rust)
        for name in ("from", "durationMs", "videoUrl"):
            self.assertIn(f"'{name}'", DART_BACKEND)
        self.assertIn('pub from: Option<u64>', rust)
        self.assertIn('#[serde(rename = "durationMs")]', rust)
        self.assertIn('#[serde(rename = "videoUrl")]', rust)
        for header in ("x-orvix-start-time-ms", "x-orvix-duration-ms"):
            self.assertIn(header, DART_BACKEND)
            self.assertIn(f'"{header}"', rust)
        # The client treats 404/405 as "route missing" and falls back.
        self.assertIn("response.statusCode == 404", DART_BACKEND)


class WorkflowParityTest(unittest.TestCase):
    def test_ci_and_prerelease_treat_the_patch_script_alike(self) -> None:
        name = "patch_orvix_stream_server.py"
        self.assertEqual(name in CI, name in PRERELEASE)


if __name__ == "__main__":
    unittest.main()
