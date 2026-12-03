// Browser tests for the Control Center page (control-center/web). The real
// page and the vendored supabase-js run in Chromium; only the network is
// faked. Supabase Auth and orvix-admin are answered locally with responses
// built by the real runAction on the shared database fixtures (payload.ts),
// and any other host fails the test.
//
//   node control-center/e2e/control_center_e2e.cjs
//
// Needs Node, Deno and Playwright with Chromium (PLAYWRIGHT_MODULE points
// at the playwright package if it is not resolvable; CHROMIUM_PATH at a
// Chromium binary).
"use strict";

const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || "playwright");

const here = __dirname;
const webDir = path.join(here, "..", "web");
const origin = "https://orvix-cc.test";
const base = `${origin}/orvix/console/`;
const project = "https://kpjuisxofwqxhbnnsyzf.supabase.co";
const publishableKey = "sb_publishable_HmqvNavX_iovenN3YRgpmA_cgxQdG9y";

const { responses } = JSON.parse(execFileSync(
  process.env.DENO || "deno",
  ["run", "--allow-read", "--no-remote", path.join(here, "payload.ts")],
  { encoding: "utf8", cwd: path.join(here, "..", "..") },
));
const types = { ".html": "text/html", ".js": "application/javascript", ".css": "text/css" };
const I1 = "00000000-0000-4000-8000-000000000001";

function fakeJwt() {
  const part = (v) => Buffer.from(JSON.stringify(v)).toString("base64url");
  const exp = Math.floor(Date.now() / 1000) + 3600;
  return `${part({ alg: "HS256", typ: "JWT" })}.${part({ sub: "u1", role: "authenticated", exp })}.sig`;
}

function session() {
  const exp = Math.floor(Date.now() / 1000) + 3600;
  return {
    access_token: fakeJwt(), token_type: "bearer", expires_in: 3600, expires_at: exp, refresh_token: "refresh-token",
    user: { id: "u1", aud: "authenticated", role: "authenticated", email: "owner@example.com" },
  };
}

/// Which fixture answers a request.
function responseKey({ action, params }) {
  switch (action) {
    case "audience": return `audience:${params.days ?? 30}`;
    case "usage": return `usage:${params.days ?? 30}`;
    case "installation": return params.id === I1 ? "installation" : "installation:missing";
    default: return action;
  }
}

function backend() {
  return {
    login: "ok", //            ok | invalid | network
    reply: null, //            null | 401 | 403 | 500 | "unknown_action" | "malformed" | "contract"
    variant: {}, //            action -> fixture key (e.g. overview -> overview:partial)
    vendor: "ok", //           ok | missing
    requests: [], //           API request bodies
    foreign: [],
  };
}

async function open(browser, state, { context = null, hash = "", viewport = null } = {}) {
  context = context ?? await browser.newContext(viewport ? { viewport } : {});
  context.setDefaultTimeout(8000);
  const page = await context.newPage();
  const problems = [];
  page.on("pageerror", (e) => problems.push(`pageerror: ${e.message}`));
  page.on("console", (m) => {
    const text = m.text();
    if (/Content Security Policy|Refused to/i.test(text)) problems.push(`csp: ${text}`);
  });
  await context.route("**/*", async (route) => {
    const request = route.request();
    const url = new URL(request.url());
    if (url.origin === origin && url.pathname.startsWith("/orvix/console/")) {
      const rel = url.pathname.slice("/orvix/console/".length) || "index.html";
      if (state.vendor === "missing" && rel.startsWith("vendor/")) return route.fulfill({ status: 404, body: "" });
      const file = path.join(webDir, rel);
      if (!file.startsWith(webDir) || !fs.existsSync(file)) return route.fulfill({ status: 404, body: "" });
      return route.fulfill({ status: 200, contentType: types[path.extname(file)] ?? "text/plain", body: fs.readFileSync(file) });
    }
    if (url.origin === project) {
      const headers = { "access-control-allow-origin": "*", "access-control-allow-headers": "*" };
      if (request.method() === "OPTIONS") return route.fulfill({ status: 200, headers });
      if (url.pathname === "/auth/v1/token") {
        if (state.login === "network") return route.abort("failed");
        if (state.login === "invalid") {
          return route.fulfill({ status: 400, headers, contentType: "application/json", body: JSON.stringify({ code: 400, error_code: "invalid_credentials", msg: "Invalid login credentials" }) });
        }
        return route.fulfill({ status: 200, headers, contentType: "application/json", body: JSON.stringify(session()) });
      }
      if (url.pathname === "/auth/v1/logout") return route.fulfill({ status: 204, headers });
      if (url.pathname === "/functions/v1/orvix-admin") {
        assert.match(request.headers()["authorization"] ?? "", /^Bearer ey/, "API request carries the session token");
        assert.equal(request.headers()["apikey"], publishableKey);
        const body = JSON.parse(request.postData() ?? "{}");
        state.requests.push(body);
        const json = (status, value) => route.fulfill({ status, headers, contentType: "application/json", body: JSON.stringify(value) });
        if (state.reply === 401) return json(401, { error: "Not signed in" });
        if (state.reply === 403) return json(403, { error: "Not authorized for Orvix Control Center" });
        if (state.reply === 500) return json(500, { error: "Control Center data unavailable" });
        if (state.reply === "unknown_action") return json(400, { error: "Unknown action" });
        if (state.reply === "malformed") return json(200, { hello: "world" });
        const key = state.variant[body.action] ?? responseKey(body);
        const response = responses[key];
        assert.ok(response, `fixture for ${key}`);
        if (state.reply === "contract") return json(200, { ...response, contract: 1 });
        return json(200, response);
      }
      return route.fulfill({ status: 404, headers, body: "" });
    }
    state.foreign.push(url.href);
    return route.abort("blockedbyclient");
  });
  await page.goto(base + hash);
  return { page, context, problems };
}

async function signIn(page) {
  await page.fill("input[type=email]", "owner@example.com");
  await page.fill("input[type=password]", "secret");
  await page.click("button[type=submit]");
}

async function signedIn(browser, state, options = {}) {
  const opened = await open(browser, state, options);
  await signIn(opened.page);
  await opened.page.waitForSelector(".sidebar");
  return opened;
}

const kpi = (page, label) =>
  page.locator(".kpi", { has: page.locator(".kpi-label", { hasText: new RegExp(`^${label}`) }) }).first();
const kpiValue = async (page, label) => (await kpi(page, label).locator(".kpi-value").textContent()).trim();
const settled = (page) => page.waitForFunction(() => !document.querySelector("[aria-busy=true]") && !/Loading/.test(document.querySelector(".status")?.textContent ?? ""));
const panel = (page, title) => page.locator(".panel", { has: page.locator("h2", { hasText: title }) }).first();
const last = (state) => state.requests[state.requests.length - 1];
/// Waits until the newest API request matches (an action name or a test).
async function requested(page, state, match) {
  const ok = typeof match === "string" ? (r) => r?.action === match : (r) => !!r && match(r);
  for (let i = 0; i < 100 && !ok(last(state)); i++) await page.waitForTimeout(50);
  await settled(page);
}

const tests = {
  async "signed out: login form, supabase-js loaded from this origin, no CSP problems"(browser) {
    const state = backend();
    const { page, problems } = await open(browser, state);
    await page.waitForSelector("#login");
    assert.equal(await page.locator(".sidebar").count(), 0);
    assert.equal(await page.evaluate(() => typeof window.supabase?.createClient), "function");
    assert.deepEqual(state.requests, [], "nothing is requested before sign-in");
    return { state, problems };
  },

  async "wrong password shows the error and re-enables the button"(browser) {
    const state = backend();
    state.login = "invalid";
    const { page, problems } = await open(browser, state);
    await signIn(page);
    await page.waitForFunction(() => document.querySelector(".login-error").textContent.length > 0);
    assert.match(await page.textContent(".login-error"), /Invalid login credentials/);
    assert.equal(await page.isEnabled("button[type=submit]"), true);
    return { state, problems };
  },

  async "network failure during sign-in is reported"(browser) {
    const state = backend();
    state.login = "network";
    const { page, problems } = await open(browser, state);
    await signIn(page);
    await page.waitForFunction(() => document.querySelector(".login-error").textContent.length > 0);
    assert.equal(await page.locator(".sidebar").count(), 0);
    return { state, problems };
  },

  async "overview renders the fixture's numbers; reload keeps the session; sign-out clears it"(browser) {
    const state = backend();
    const { page, problems } = await signedIn(browser, state);
    await settled(page);
    assert.deepEqual(state.requests[0], { action: "overview", params: {} });
    assert.equal(await kpiValue(page, "Online now"), "2");
    assert.equal(await kpiValue(page, "Active 24 h"), "4");
    assert.equal(await kpiValue(page, "Active 7 days"), "5");
    assert.equal(await kpiValue(page, "Active 30 days"), "6");
    assert.equal(await kpiValue(page, "All installations"), "7");
    assert.equal(await kpiValue(page, "Errors 30 days"), "3");
    assert.match(await page.textContent(".status"), /Telemetry live/);
    assert.match(await panel(page, "GitHub download activity").textContent(), /Not users, installs or devices/);
    assert.match(await panel(page, "Platforms").textContent(), /Android TV/);
    assert.equal(await page.locator(".chart svg path.bar").count(), 30, "30 UTC days");
    // Hover shows the tooltip for a day.
    await page.locator(".chart .hit").last().hover();
    assert.match(await page.textContent(".chart .tip"), /today so far, UTC/);
    await page.reload();
    await page.waitForSelector(".sidebar");
    await page.click("text=Sign out");
    await page.waitForSelector("#login");
    return { state, problems };
  },

  async "403 signs out with an explanation"(browser) {
    const state = backend();
    state.reply = 403;
    const { page, problems } = await open(browser, state);
    await signIn(page);
    await page.waitForFunction(() => /not authorized/.test(document.querySelector(".login-error")?.textContent ?? ""));
    return { state, problems };
  },

  async "401 (expired session) returns to sign-in"(browser) {
    const state = backend();
    state.reply = 401;
    const { page, problems } = await open(browser, state);
    await signIn(page);
    await page.waitForFunction(() => /session has ended/.test(document.querySelector(".login-error")?.textContent ?? ""));
    return { state, problems };
  },

  async "server failure keeps the owner signed in, shows the failure and no numbers"(browser) {
    const state = backend();
    state.reply = 500;
    const { page, problems } = await signedIn(browser, state);
    await page.waitForSelector(".callout.tone-critical");
    assert.match(await page.textContent(".banners"), /Control Center data unavailable \(HTTP 500\)/);
    assert.equal(await page.locator(".kpi").count(), 0, "no tiles without data");
    state.reply = null;
    await page.click(".banners button:has-text('Retry')");
    await page.waitForSelector(".kpi-value");
    await settled(page);
    assert.equal(await kpiValue(page, "Online now"), "2");
    assert.equal(await page.locator(".banners .callout").count(), 0);
    return { state, problems };
  },

  async "a V1 backend is reported as out of date"(browser) {
    const state = backend();
    state.reply = "unknown_action";
    const { page, problems } = await signedIn(browser, state);
    await page.waitForSelector(".callout");
    assert.match(await page.textContent(".banners"), /Backend out of date/);
    return { state, problems };
  },

  async "contract mismatch and malformed answers are reported"(browser) {
    const state = backend();
    state.reply = "contract";
    const { page, problems } = await signedIn(browser, state);
    await page.waitForSelector(".callout");
    assert.match(await page.textContent(".banners"), /contract 1, this page expects 2/);
    state.reply = "malformed";
    await page.click("text=Refresh");
    await page.waitForFunction(() => /does not understand/.test(document.querySelector(".banners").textContent));
    return { state, problems };
  },

  async "partial overview: failed sources say why, the rest still shows"(browser) {
    const state = backend();
    state.variant.overview = "overview:partial";
    const { page, problems } = await signedIn(browser, state);
    await settled(page);
    assert.equal(await kpiValue(page, "Active 24 h"), "4", "activity is unaffected");
    const adoption = panel(page, "Version adoption");
    assert.match(await adoption.textContent(), /Partial/);
    assert.match(await adoption.textContent(), /Apply migration 20261203120000_control_center_v2_analytics\.sql/);
    assert.match(await adoption.textContent(), /inferred from version strings/);
    const downloads = panel(page, "GitHub download activity");
    assert.match(await downloads.textContent(), /Unavailable/);
    assert.match(await downloads.textContent(), /rate limit/i);
    return { state, problems };
  },

  async "everything unavailable: dashes and reasons, never zeros"(browser) {
    const state = backend();
    state.variant.overview = "overview:unavailable";
    const { page, problems } = await signedIn(browser, state);
    await settled(page);
    for (const label of ["Online now", "Active 24 h", "All installations", "Errors 30 days"]) {
      assert.equal(await kpiValue(page, label), "—", `${label} is not a number`);
    }
    assert.match(await kpi(page, "Online now").textContent(), /missing\. Apply migration/);
    assert.match(await page.textContent(".banners"), /freshness is unknown/);
    assert.match(await page.textContent(".status"), /Telemetry unknown/);
    const text = await page.textContent(".content");
    assert.doesNotMatch(text, /\b0 observed\b/, "an unavailable source is never shown as 0 observed");
    return { state, problems };
  },

  async "every view loads its own action and renders without errors"(browser) {
    const state = backend();
    const { page, problems } = await signedIn(browser, state);
    const expected = {
      live: { action: "live", params: {} },
      installations: { action: "installations", params: { filter: {}, sort: "last_seen", limit: 50, offset: 0 } },
      audience: { action: "audience", params: { days: 30 } },
      versions: { action: "versions", params: {} },
      usage: { action: "usage", params: { days: 30 } },
      reliability: { action: "reliability", params: { days: 30, filter: {} } },
      accounts: { action: "accounts", params: {} },
      releases: { action: "releases", params: {} },
      health: { action: "health", params: {} },
    };
    for (const [view, request] of Object.entries(expected)) {
      await page.click(`.nav a[data-view=${view}]`);
      await page.waitForFunction((v) => location.hash === `#/${v}`, view);
      await requested(page, state, request.action);
      assert.deepEqual(last(state), request, view);
      assert.equal(await page.locator(".unavailable").count(), 0, `${view} has no unavailable panels`);
      assert.equal(await page.locator(".nav a[aria-current]").getAttribute("data-view"), view);
    }
    await page.goBack();
    await page.waitForFunction(() => location.hash === "#/releases");
    return { state, problems };
  },

  async "installations explorer: filters go to the API, rows open the detail"(browser) {
    const state = backend();
    const { page, problems } = await signedIn(browser, state, { hash: "#/installations" });
    await settled(page);
    assert.match(await page.textContent(".pager"), /1–7 of 7/);
    await page.selectOption("select >> nth=0", "Android TV");
    await requested(page, state, (r) => r.params.filter?.platform === "Android TV");
    assert.deepEqual(last(state).params.filter, { platform: "Android TV" });
    await page.fill("input[aria-label=Version]", "0.7.9");
    await page.fill("input[aria-label='Country code']", "lk");
    await page.click("button:has-text('Apply')");
    await requested(page, state, (r) => r.params.filter?.country === "LK");
    assert.deepEqual(last(state).params.filter, { platform: "Android TV", version: "0.7.9", country: "LK" });
    await page.click("text=Clear all");
    await settled(page);
    await page.locator("tbody tr").first().click();
    await requested(page, state, "installation");
    assert.deepEqual(last(state), { action: "installation", params: { id: I1 } });
    const text = await page.textContent(".content");
    assert.match(text, /Xiaomi Mi Box \(MIBOX4\)/);
    assert.match(text, /Owner/);
    assert.match(text, /app_resumed/);
    return { state, problems };
  },

  async "an unknown installation says so; a hand-edited URL is sanitized"(browser) {
    const state = backend();
    const { page, problems } = await signedIn(browser, state, { hash: "#/installations/00000000-0000-4000-8000-000000000009" });
    await page.waitForSelector("text=No installation with this ID exists.");
    const before = state.requests.length;
    await page.evaluate(() => { location.hash = "#/installations?platform=Foo&active_days=9999&country=Lanka&search=<b>&devices=nope"; });
    await requested(page, state, () => state.requests.length > before);
    assert.deepEqual(last(state).params.filter, {}, "invalid filters never reach the API");
    assert.match(await page.textContent(".content"), /device filter in this link is not valid/);
    return { state, problems };
  },

  async "audience: window switch and device drill-down"(browser) {
    const state = backend();
    const { page, problems } = await signedIn(browser, state, { hash: "#/audience" });
    await settled(page);
    assert.match(await page.textContent(".content"), /Samsung Galaxy S24 Ultra/);
    await page.click(".segmented button:has-text('All time')");
    await requested(page, state, (r) => r.params.days === "all");
    assert.deepEqual(last(state), { action: "audience", params: { days: "all" } });
    await page.click("a:has-text('Samsung Galaxy S24 Ultra')");
    await requested(page, state, "installations");
    assert.deepEqual(last(state).params.filter, { platform: "Android Mobile", devices: [["samsung", "SM-S928B"]] });
    assert.match(await page.textContent(".chips"), /Device: Samsung Galaxy S24 Ultra/);
    return { state, problems };
  },

  async "live: state filter and session details"(browser) {
    const state = backend();
    const { page, problems } = await signedIn(browser, state, { hash: "#/live" });
    await settled(page);
    assert.equal(await kpiValue(page, "Online"), "2");
    assert.equal(await page.locator("tbody tr").count(), 4);
    await page.click(".segmented button:has-text('Lost')");
    await page.waitForFunction(() => document.querySelectorAll("tbody tr").length === 1);
    assert.match(await page.textContent("tbody"), /Lost/);
    return { state, problems };
  },

  async "versions: stacked daily chart has a legend and the gray fold"(browser) {
    const state = backend();
    const { page, problems } = await signedIn(browser, state, { hash: "#/versions" });
    await settled(page);
    const legend = await page.locator(".legend li").allTextContents();
    assert.ok(legend.length >= 2, "legend for several series");
    assert.match(await page.textContent(".content"), /Latest stable/);
    assert.match(await page.textContent(".content"), /0\.7\.10-beta\.4/);
    return { state, problems };
  },

  async "releases: downloads are labelled as downloads; drafts are separate; GitHub failure is unavailable"(browser) {
    const state = backend();
    const { page, problems } = await signedIn(browser, state, { hash: "#/releases" });
    await settled(page);
    assert.match(await page.textContent(".content"), /file downloads, not users, installs or devices/);
    assert.match(await panel(page, "Draft / Private").textContent(), /v0\.7\.10-beta\.3/);
    assert.doesNotMatch(await panel(page, "Public releases").textContent(), /v0\.7\.10-beta\.3/);
    const variants = await panel(page, "Downloads by file variant").textContent();
    for (const v of ["Universal APK", "arm64-v8a APK", "TV APK", "Installer", "Portable ZIP", "DMG", "Modern IPA"]) assert.match(variants, new RegExp(v));
    state.variant.releases = "releases:github_down";
    await page.click("text=Refresh");
    await page.waitForSelector(".unavailable");
    assert.equal(await kpiValue(page, "App downloads, public releases"), "—");
    return { state, problems };
  },

  async "reliability: issue filter and error detail with stack"(browser) {
    const state = backend();
    const { page, problems } = await signedIn(browser, state, { hash: "#/reliability" });
    await settled(page);
    await page.locator(".panel:has(h2:has-text('Issues')) tbody tr").first().click();
    await requested(page, state, (r) => !!r.params.filter?.fingerprint);
    assert.match(JSON.stringify(last(state).params.filter), /fingerprint/);
    await page.evaluate(() => { location.hash = "#/reliability/4"; });
    await requested(page, state, "error");
    assert.deepEqual(last(state), { action: "error", params: { id: 4 } });
    assert.match(await page.textContent(".stack"), /at main\.dart:1/);
    return { state, problems };
  },

  async "accounts: cards expand to installations; focus by account id"(browser) {
    const state = backend();
    const { page, problems } = await signedIn(browser, state, { hash: "#/accounts" });
    await settled(page);
    assert.equal(await page.locator("details.account").count(), 4);
    await page.evaluate(() => { location.hash = "#/accounts?account=10000000-0000-4000-8000-000000000001"; });
    await page.waitForFunction(() => document.querySelectorAll("details.account").length === 1);
    assert.equal(await page.locator("details.account[open]").count(), 1);
    assert.match(await page.textContent("details.account"), /Xiaomi Mi Box/);
    return { state, problems };
  },

  async "phone width: no horizontal scroll on any view; menu opens the navigation"(browser) {
    const state = backend();
    const { page, problems } = await signedIn(browser, state, { viewport: { width: 390, height: 844 } });
    for (const view of ["overview", "live", "installations", "audience", "versions", "usage", "reliability", "accounts", "releases", "health"]) {
      await page.evaluate((v) => { location.hash = `#/${v}`; }, view);
      await page.waitForFunction((v) => location.hash === `#/${v}`, view);
      await settled(page);
      const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
      assert.ok(overflow <= 0, `${view} overflows by ${overflow}px`);
    }
    assert.equal(await page.locator(".sidebar").isVisible(), true, "sidebar exists");
    await page.click("button.menu");
    await page.waitForFunction(() => document.body.classList.contains("nav-open"));
    await page.click(".nav a[data-view=live]");
    await page.waitForFunction(() => !document.body.classList.contains("nav-open"));
    return { state, problems };
  },

  async "missing vendor files are reported instead of failing silently"(browser) {
    const state = backend();
    state.vendor = "missing";
    const { page, problems } = await open(browser, state);
    await page.waitForSelector("text=The Supabase client did not load.");
    // The failed script load is expected here, nothing else.
    return { state, problems: problems.filter((p) => !/Supabase client did not load/.test(p)) };
  },
};

/// CC_SCREENSHOTS=<dir>: save a screenshot of every view (desktop and
/// phone) instead of running the tests, for a visual check.
async function screenshots(browser, dir) {
  for (const [name, viewport] of [["desktop", { width: 1440, height: 900 }], ["phone", { width: 390, height: 844 }]]) {
    const state = backend();
    const { page } = await signedIn(browser, state, { viewport });
    for (const view of ["overview", "live", "installations", `installations/${I1}`, "audience", "versions", "usage", "reliability", "reliability/4", "accounts", "releases", "health"]) {
      await page.evaluate((v) => { location.hash = `#/${v}`; }, view);
      await requested(page, state, () => true);
      await page.waitForTimeout(150);
      await page.screenshot({ path: path.join(dir, `${name}-${view.replace(/\//g, "_")}.png`), fullPage: true });
    }
  }
}

(async () => {
  if (process.env.CC_SCREENSHOTS) {
    const browser = await chromium.launch();
    await screenshots(browser, process.env.CC_SCREENSHOTS);
    await browser.close();
    return;
  }
  const browser = await chromium.launch(process.env.CHROMIUM_PATH ? { executablePath: process.env.CHROMIUM_PATH } : {});
  const only = process.argv[2] ? new RegExp(process.argv[2]) : null;
  let failed = 0;
  let ran = 0;
  for (const [name, run] of Object.entries(tests)) {
    if (only && !only.test(name)) continue;
    ran++;
    try {
      const { state, problems } = await run(browser);
      assert.deepEqual(state.foreign, [], "no request leaves the page origin and Supabase");
      assert.deepEqual(problems, [], "no page errors or CSP violations");
      console.log(`ok   ${name}`);
    } catch (error) {
      failed++;
      console.log(`FAIL ${name}\n     ${error.stack?.split("\n").slice(0, 14).join("\n     ")}`);
    }
  }
  await browser.close();
  console.log(failed ? `${failed} of ${ran} failed` : `${ran} passed`);
  process.exit(failed ? 1 : 0);
})();
