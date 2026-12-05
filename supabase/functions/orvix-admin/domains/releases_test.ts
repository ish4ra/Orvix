// deno test --allow-read supabase/functions/orvix-admin/
import { releaseChannelIndex, summarizeReleases } from "./releases.ts";
import { assertEquals } from "../test_assert.ts";

// Real asset names and public counts of nine Orvix releases, including a
// draft, a stream-server component release, Pikora-era Windows files, a DMG,
// the Compat APK and both iOS IPA generations.
const fixture = JSON.parse(
  await Deno.readTextFile(new URL("../fixtures/github_releases.json", import.meta.url)),
);

Deno.test("public totals add up per platform with no asset counted twice", () => {
  const { totals } = summarizeReleases(fixture);
  assertEquals(totals.by_platform, {
    "Android Mobile": 87,
    "Android TV": 22,
    "Windows": 18,
    "macOS": 5,
    "iOS": 2,
    "Other": 0,
  });
  assertEquals(totals.public_app_downloads, 134);
  const platformSum = Object.values(totals.by_platform).reduce((a, b) => a + b, 0);
  assertEquals(platformSum, totals.public_app_downloads, "platform split equals total");
  assertEquals(totals.by_channel, { stable: 58, prerelease: 76 });
  assertEquals(totals.public_app_releases, 7);
  assertEquals(totals.stable_releases, 2);
  assertEquals(totals.prerelease_releases, 5);
});

Deno.test("drafts are excluded from totals but listed as drafts", () => {
  const withDraftDownloads = fixture.map((r: any) =>
    r.draft ? { ...r, assets: r.assets.map((a: any) => ({ ...a, download_count: 50 })) } : r
  );
  const { releases, totals } = summarizeReleases(withDraftDownloads);
  assertEquals(totals.public_app_downloads, 134);
  assertEquals(totals.draft, { releases: 1, downloads: 250 });
  const draft = releases.find((r) => r.tag === "v0.7.10-beta.3")!;
  assertEquals(draft.channel, "draft");
  assertEquals(draft.total_downloads, 250);
});

Deno.test("stream-server downloads are a component, not Windows", () => {
  const { releases, totals } = summarizeReleases(fixture);
  assertEquals(totals.component_downloads, 84);
  assertEquals(totals.by_platform.Windows, 18);
  const component = releases.find((r) => r.tag.startsWith("stream-server"))!;
  assertEquals(component.release_kind, "component");
  assertEquals(component.total_downloads, 0);
  assertEquals(component.version, null);
});

Deno.test("Windows installer and ZIP are reported separately and summed once", () => {
  const { totals, releases } = summarizeReleases(fixture);
  const windows = totals.by_variant.filter((v) => v.platform === "Windows");
  assertEquals(windows, [
    { platform: "Windows", variant: "Installer", downloads: 11 },
    { platform: "Windows", variant: "Portable ZIP", downloads: 7 },
  ]);
  const beta4 = releases.find((r) => r.tag === "v0.7.10-beta.4")!;
  assertEquals(beta4.downloads_by_platform.Windows, 5);
  assertEquals(beta4.downloads_by_platform.iOS, 2);
  assertEquals(beta4.total_downloads, 39);
});

Deno.test("Android Mobile includes universal and per-ABI APKs; TV stays separate", () => {
  const { releases } = summarizeReleases(fixture);
  const stable = releases.find((r) => r.tag === "v0.7.9")!;
  assertEquals(stable.downloads_by_platform["Android Mobile"], 32);
  assertEquals(stable.downloads_by_platform["Android TV"], 13);
});

Deno.test("releases are ordered newest version first, components last", () => {
  const { releases } = summarizeReleases(fixture);
  assertEquals(releases.map((r) => r.tag), [
    "v0.7.10-beta.4",
    "v0.7.10-beta.3",
    "v0.7.9",
    "v0.7.9-beta.69",
    "v0.7.9-beta.68",
    "v0.7.4-alpha.01",
    "v0.7.3-alpha.9",
    "v0.3.2",
    "stream-server-orvix-v0.1.8.3",
  ]);
});

Deno.test("duplicate assets inside a release are counted once", () => {
  const release = fixture.find((r: any) => r.tag_name === "v0.7.9");
  const duplicated = { ...release, assets: [...release.assets, release.assets[0]] };
  const { totals } = summarizeReleases([duplicated]);
  assertEquals(totals.public_app_downloads, 53);
});

Deno.test("empty and malformed release lists produce zero totals", () => {
  const { releases, totals } = summarizeReleases([]);
  assertEquals(releases, []);
  assertEquals(totals.public_app_downloads, 0);
  const odd = summarizeReleases([{ tag_name: "v1.0.0", assets: [{ name: "Orvix-v1.0.0-Android-TV.apk", download_count: "x" }] }]);
  assertEquals(odd.totals.public_app_downloads, 0);
});

Deno.test("release channel index prefers a public release over a draft", () => {
  const { releases } = summarizeReleases([
    ...fixture,
    { id: 1, tag_name: "v0.7.9", draft: true, prerelease: false, assets: [] },
  ]);
  const index = releaseChannelIndex(releases);
  assertEquals(index.get("0.7.9"), "stable");
  assertEquals(index.get("0.7.10-beta.4"), "prerelease");
  assertEquals(index.get("0.7.10-beta.3"), "draft");
  assertEquals(index.has("0.1.8.3"), false);
});

