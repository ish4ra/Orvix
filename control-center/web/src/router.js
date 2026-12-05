// Hash routes: #/view/segment?key=value. The route is the whole UI state
// for a view (filters, page, window), so every view is linkable and the
// back button works.

export function parseHash(hash) {
  const raw = String(hash || "").replace(/^#/, "");
  const [pathPart, queryPart = ""] = raw.split("?");
  const segments = pathPart.split("/").filter(Boolean).map(decodeURIComponent);
  const query = {};
  for (const [k, v] of new URLSearchParams(queryPart)) query[k] = v;
  return { view: segments[0] || "overview", segments: segments.slice(1), query };
}

export function href(view, query = {}, segments = []) {
  const path = [view, ...segments].map(encodeURIComponent).join("/");
  const params = new URLSearchParams();
  for (const [k, v] of Object.entries(query)) {
    if (v !== undefined && v !== null && v !== "") params.set(k, String(v));
  }
  const qs = params.toString();
  return "#/" + path + (qs ? "?" + qs : "");
}
