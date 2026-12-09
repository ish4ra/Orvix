// deno test --allow-read control-center/
// Guards the Control Center page (web/): scripts and styles only from its
// own origin, a pinned and integrity-checked supabase-js copy, a CSP that
// keeps it that way, no HTML injection points, and no secrets.
import { assert, assertEquals } from "../supabase/functions/orvix-admin/test_assert.ts";

const web = new URL("./web/", import.meta.url);
const read = (path: string) => Deno.readTextFile(new URL(path, web));
const bytes = async (path: string): Promise<BufferSource> =>
  new Uint8Array(await Deno.readFile(new URL(path, web))).buffer;

async function digest(algorithm: "SHA-256" | "SHA-384", data: BufferSource) {
  return new Uint8Array(await crypto.subtle.digest(algorithm, data));
}
const hex = (data: Uint8Array) => [...data].map((b) => b.toString(16).padStart(2, "0")).join("");
const base64 = (data: Uint8Array) => btoa(String.fromCharCode(...data));

async function sources(dir: URL, prefix = ""): Promise<Map<string, string>> {
  const out = new Map<string, string>();
  for await (const entry of Deno.readDir(dir)) {
    const rel = prefix + entry.name;
    if (entry.isDirectory) {
      for (const [k, v] of await sources(new URL(entry.name + "/", dir), rel + "/")) out.set(k, v);
    } else if (entry.name.endsWith(".js")) {
      out.set(rel, await Deno.readTextFile(new URL(entry.name, dir)));
    }
  }
  return out;
}

const html = await read("index.html");
const css = await read("styles.css");
const modules = await sources(new URL("src/", web), "src/");
const vendorScript = await Deno.readTextFile(new URL("../tools/vendor_supabase_js.sh", import.meta.url));
const version = /^VERSION="([^"]+)"$/m.exec(vendorScript)?.[1] ?? "";

Deno.test("the page loads scripts and styles only from its own origin", () => {
  const scripts = [...html.matchAll(/<script\b[^>]*\bsrc="([^"]+)"/g)].map((m) => m[1]);
  assertEquals(scripts, [`vendor/supabase-js/${version}/supabase.js`, "src/app.js"]);
  assertEquals(html.match(/<script\b[^>]*>\s*[^<\s]/g), null, "no inline script bodies");
  assertEquals([...html.matchAll(/<link\b[^>]*href="([^"]+)"/g)].map((m) => m[1]), ["styles.css"]);
  assert(!/<style\b/.test(html) && !/\sstyle="/.test(html), "no inline styles");
  assert(!/@import|url\(\s*["']?https?:/.test(css), "the stylesheet loads nothing remote");
  for (const [name, text] of [["index.html", html], ...modules] as [string, string][]) {
    for (const host of ["esm.sh", "unpkg.com", "jsdelivr", "cdnjs", "skypack", "googleapis"]) {
      assert(!text.includes(host), `${name}: no ${host} reference`);
    }
  }
});

Deno.test("modules import only sibling modules, never remote or dynamic code", () => {
  assert(modules.size >= 10, "modules found");
  for (const [name, text] of modules) {
    for (const m of text.matchAll(/^\s*import\s[^;]*?from\s+"([^"]+)"/gm)) {
      assert(/^\.\.?\//.test(m[1]) && m[1].endsWith(".js"), `${name}: relative .js import only (${m[1]})`);
      const target = new URL(m[1], new URL(name, web)).href;
      assert(target.startsWith(new URL("src/", web).href), `${name}: import stays inside src/`);
    }
    assert(!/\bimport\s*\(/.test(text), `${name}: no dynamic import`);
    assert(!/\beval\s*\(|new Function\s*\(/.test(text), `${name}: no eval`);
  }
});

Deno.test("no HTML is ever parsed from strings", () => {
  for (const [name, text] of [["index.html", html], ...modules] as [string, string][]) {
    assert(!/\.(innerHTML|outerHTML)\b|insertAdjacentHTML|document\.write|DOMParser/.test(text), `${name}: no HTML injection API`);
    assert(!/setAttribute\(\s*["']style["']/.test(text), `${name}: styles via CSSOM only (CSP style-src 'self')`);
  }
});

Deno.test("the CSP forbids inline and third-party code", () => {
  const csp = /http-equiv="Content-Security-Policy" content="([^"]+)"/.exec(html)?.[1] ?? "";
  const directives = Object.fromEntries(csp.split(";").map((d) => d.trim().split(/\s+/)).map(([k, ...v]) => [k, v]));
  assertEquals(directives["default-src"], ["'none'"]);
  assertEquals(directives["script-src"], ["'self'"]);
  assertEquals(directives["style-src"], ["'self'"]);
  assertEquals(directives["connect-src"], ["https://kpjuisxofwqxhbnnsyzf.supabase.co"]);
  assertEquals(directives["base-uri"], ["'none'"]);
  assertEquals(directives["form-action"], ["'none'"]);
  assert(html.includes('name="robots" content="noindex'), "not indexed");
  assert(html.includes('name="referrer" content="no-referrer"'), "no referrer");
});

Deno.test("the vendored supabase-js matches its checksums and the page's SRI", async () => {
  assert(/^\d+\.\d+\.\d+$/.test(version), `pinned version ${version}`);
  const dir = `vendor/supabase-js/${version}/`;
  const sums = (await read(dir + "SHA256SUMS")).trim().split("\n").map((line) => line.split(/\s+/));
  assertEquals(sums.map(([, file]) => file), ["supabase.js", "591.supabase.js", "LICENSE"]);
  for (const [sum, file] of sums) {
    assertEquals(hex(await digest("SHA-256", await bytes(dir + file))), sum, file);
  }
  const sri = `sha384-${base64(await digest("SHA-384", await bytes(dir + "supabase.js")))}`;
  assert(html.includes(`src="${dir}supabase.js" integrity="${sri}"`), `index.html must pin ${sri}`);
  assert((await read(dir + "LICENSE")).includes("MIT License"), "MIT licence kept");
});

Deno.test("only the publishable key is embedded in the page", () => {
  for (const [name, text] of [["index.html", html], ...modules] as [string, string][]) {
    assert(!/service_role|sb_secret_|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/.test(text), `${name}: no secret keys or JWTs`);
  }
  assert(modules.get("src/config.js")!.includes('"sb_publishable_'), "publishable key present");
});
