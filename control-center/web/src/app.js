// Entry point: sign-in, the shell (navigation, freshness, refresh), and
// rendering the current route's view from the cached API answer.

import { AUTO_REFRESH_MS, CACHE_TTL_MS, ENDPOINT, PROJECT_URL, PUBLISHABLE_KEY, REQUEST_TIMEOUT_MS } from "./config.js";
import { ApiError, createApi } from "./api.js";
import { createAuth } from "./auth.js";
import { createCache } from "./cache.js";
import { h, replace } from "./dom.js";
import { ago, dateTime, duration } from "./format.js";
import { href, parseHash } from "./router.js";
import { callout, freshnessPill } from "./components/ui.js";
import { VIEW_BY_ID, VIEWS } from "./views/index.js";

const root = document.getElementById("root");

let auth;
try {
  auth = createAuth({ projectUrl: PROJECT_URL, publishableKey: PUBLISHABLE_KEY });
} catch (error) {
  replace(root, h("main", { class: "login" }, callout("critical", error.message)));
  throw error;
}
const api = createApi({ endpoint: ENDPOINT, publishableKey: PUBLISHABLE_KEY, getToken: () => auth.token(), timeoutMs: REQUEST_TIMEOUT_MS });
const cache = createCache(api, { ttlMs: CACHE_TTL_MS });

let shell = null;
let timer = null;
let renderSeq = 0;

// ---------------------------------------------------------------- sign-in

function showLogin(message = "") {
  shell = null;
  clearInterval(timer);
  cache.clear();
  const email = h("input", { type: "email", autocomplete: "username", placeholder: "Email", "aria-label": "Email", required: true });
  const password = h("input", { type: "password", autocomplete: "current-password", placeholder: "Password", "aria-label": "Password", required: true });
  const error = h("p", { class: "login-error", role: "alert" }, message);
  const button = h("button", { type: "submit", class: "btn wide" }, "Sign in");
  const form = h("form", {
    onSubmit: async (e) => {
      e.preventDefault();
      button.disabled = true;
      error.textContent = "";
      try {
        await auth.signIn(email.value.trim(), password.value);
        start();
      } catch (err) {
        error.textContent = err.message || "Sign-in failed";
        button.disabled = false;
      }
    },
  }, email, password, button);
  replace(root, h("main", { class: "login", id: "login" },
    h("div", { class: "brand" }, h("span", { class: "dot", "aria-hidden": "true" }), "Orvix Control Center"),
    h("p", { class: "muted" }, "Private owner analytics. Sign in with the authorized Orvix account."),
    form, error));
  email.focus();
}

async function signOut(message = "") {
  await auth.signOut();
  showLogin(message);
}

// ---------------------------------------------------------------- shell

function buildShell() {
  const nav = h("nav", { class: "nav", "aria-label": "Views" },
    VIEWS.map((v) => h("a", { href: href(v.id), dataset: { view: v.id } }, v.title)));
  const status = h("div", { class: "status", "aria-live": "polite" });
  const refresh = h("button", { type: "button", class: "btn ghost", onClick: () => render({ force: true }) }, "Refresh");
  const logout = h("button", { type: "button", class: "btn ghost", onClick: () => signOut() }, "Sign out");
  const title = h("h1", null);
  const banner = h("div", { class: "banners" });
  const content = h("div", { class: "content", id: "content" });
  const menu = h("button", { type: "button", class: "btn ghost menu", "aria-expanded": "false", "aria-controls": "sidebar", onClick: () => {
    const open = document.body.classList.toggle("nav-open");
    menu.setAttribute("aria-expanded", String(open));
  } }, "Menu");
  replace(root,
    h("aside", { class: "sidebar", id: "sidebar" },
      h("div", { class: "brand" }, h("span", { class: "dot", "aria-hidden": "true" }), "Orvix", h("span", { class: "muted" }, " Control Center")),
      nav,
      h("p", { class: "sidebar-foot muted" }, "Installations are random IDs per app install, not people. Daily charts use UTC days.")),
    h("div", { class: "main" },
      h("header", { class: "topbar" }, menu, title, h("div", { class: "topbar-right" }, status, refresh, logout)),
      banner,
      h("main", null, content)),
  );
  nav.addEventListener("click", () => document.body.classList.remove("nav-open"));
  return { nav, status, title, banner, content };
}

function age(seconds) {
  return typeof seconds === "number" ? (seconds < 60 ? "just now" : `${duration(seconds)} ago`) : null;
}

function setStatus(response, entry) {
  const now = Date.now();
  const parts = [];
  if (response) {
    // The age is the server's (telemetry vs. the request clock), so it agrees
    // with the freshness state even if this device's clock is off.
    parts.push(freshnessPill(response.telemetry, age(response.telemetry?.age_seconds)));
    parts.push(h("span", { class: "muted updated", title: dateTime(response.generated_at) }, `Updated ${ago(response.generated_at, now)}`));
  }
  if (entry?.pending) parts.push(h("span", { class: "muted" }, "Loading…"));
  replace(shell.status, parts);
}

function errorCallout(error, hasData) {
  const prefix = hasData ? "Showing the last answer; the refresh failed. " : "";
  const tone = hasData ? "warning" : "critical";
  switch (error.kind) {
    case "outdated":
      return callout(tone, h("strong", null, "Backend out of date. "), prefix, error.message);
    case "network":
    case "timeout":
      return callout(tone, prefix, error.message, " ", h("button", { type: "button", class: "btn ghost", onClick: () => render({ force: true }) }, "Retry"));
    case "malformed":
      return callout(tone, prefix, error.message);
    case "bad_request":
      return callout(tone, prefix, "The backend rejected this view's parameters: ", error.message, ". ", h("a", { href: "#/" + parseHash(location.hash).view }, "Reset the filters"));
    default:
      return callout(tone, prefix, error.message || "The Control Center backend failed.", " ", h("button", { type: "button", class: "btn ghost", onClick: () => render({ force: true }) }, "Retry"));
  }
}

// ---------------------------------------------------------------- render

async function render({ force = false } = {}) {
  if (!shell) return;
  const seq = ++renderSeq;
  const route = parseHash(location.hash);
  const view = VIEW_BY_ID[route.view];
  if (!view) {
    location.replace(href("overview"));
    return;
  }
  for (const a of shell.nav.querySelectorAll("a")) a.toggleAttribute("aria-current", a.dataset.view === view.id);
  shell.title.textContent = pageTitle(view, route);
  document.title = `${view.title} · Orvix Control Center`;

  const { action, params } = view.request(route);
  const draw = () => {
    if (seq !== renderSeq) return;
    const entry = cache.get(action, params);
    const response = entry?.response ?? null;
    setStatus(response, entry);
    replace(shell.banner,
      entry?.error ? errorCallout(entry.error, !!response) : null,
      response?.telemetry?.state === "stale" ? callout("warning", "Telemetry has stopped arriving. Recent counts are probably too low; see Health.") : null,
      response?.telemetry?.state === "unknown" ? callout("warning", "Telemetry freshness is unknown because the health check failed.") : null,
    );
    if (!response && entry?.error) {
      replace(shell.content);
      return;
    }
    const ctx = {
      route,
      query: route.query,
      sections: response?.sections ?? {},
      now: response ? Date.parse(response.generated_at) : Date.now(),
      go: (changes) => {
        const next = { ...route.query, ...changes };
        location.hash = href(route.view, next, route.segments);
      },
      navigate: (target) => { location.hash = target; },
    };
    const scroll = globalThis.scrollY;
    replace(shell.content, view.render(ctx));
    if (!force) globalThis.scrollTo(0, scroll);
  };

  draw();
  try {
    await cache.load(action, params, { force });
  } catch (error) {
    if (error instanceof ApiError && (error.kind === "auth" || error.kind === "forbidden")) {
      await signOut(error.kind === "forbidden" ? "This account is not authorized for the Control Center." : "Your session has ended. Sign in again.");
      return;
    }
  }
  draw();
}

function pageTitle(view, route) {
  if (view.id === "installations" && route.segments[0]) return "Installation";
  if (view.id === "reliability" && route.segments[0]) return "Error";
  return view.title;
}

function scheduleRefresh() {
  clearInterval(timer);
  timer = setInterval(() => {
    if (document.hidden || !shell) return;
    const view = VIEW_BY_ID[parseHash(location.hash).view];
    const every = AUTO_REFRESH_MS[view?.id];
    if (!every) return;
    const { action, params } = view.request(parseHash(location.hash));
    const entry = cache.get(action, params);
    if (!entry?.pending && (!entry?.at || Date.now() - entry.at >= every)) render({ force: true });
  }, 5000);
}

async function start() {
  const session = await auth.session();
  if (!session) {
    showLogin();
    return;
  }
  shell = buildShell();
  scheduleRefresh();
  render();
}

let lastView = null;
globalThis.addEventListener("hashchange", () => {
  const route = parseHash(location.hash);
  const key = route.view + "/" + route.segments.join("/");
  // A filter change keeps the scroll position; a new page starts at the top.
  if (key !== lastView) globalThis.scrollTo(0, 0);
  lastView = key;
  render();
});
document.addEventListener("visibilitychange", () => {
  if (!document.hidden && shell) render();
});
auth.onChange((event) => {
  if (event === "SIGNED_OUT" && shell) showLogin();
});

start();
