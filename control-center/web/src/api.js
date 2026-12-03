// The only code that talks to the backend. Every failure becomes an
// ApiError with a kind the UI can act on; nothing is turned into empty data.

import { CONTRACT } from "./config.js";

export class ApiError extends Error {
  /// kind: "auth" (no session), "forbidden" (not the owner), "outdated"
  /// (backend and page disagree), "bad_request", "server", "network",
  /// "timeout", "malformed".
  constructor(kind, message, status = null) {
    super(message);
    this.kind = kind;
    this.status = status;
  }
}

export function createApi({ endpoint, publishableKey, getToken, fetchImpl = fetch, timeoutMs = 30000 }) {
  async function call(action, params = {}) {
    const token = await getToken();
    if (!token) throw new ApiError("auth", "Not signed in");
    let response;
    try {
      response = await fetchImpl(endpoint, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: "Bearer " + token, apikey: publishableKey },
        body: JSON.stringify({ action, params }),
        signal: AbortSignal.timeout(timeoutMs),
      });
    } catch (error) {
      if (error?.name === "TimeoutError" || error?.name === "AbortError") {
        throw new ApiError("timeout", "The Control Center backend did not answer in time.");
      }
      throw new ApiError("network", "The Control Center backend could not be reached.");
    }
    const payload = await response.json().catch(() => null);
    const message = payload && typeof payload.error === "string" ? payload.error : null;
    if (response.status === 401) throw new ApiError("auth", message || "Session expired", 401);
    if (response.status === 403) throw new ApiError("forbidden", message || "This account is not authorized for the Control Center.", 403);
    if (response.status === 400 && message === "Unknown action") {
      throw new ApiError("outdated", "The orvix-admin function is older than this page. Deploy the V2 function and apply its migration.", 400);
    }
    if (response.status === 400) throw new ApiError("bad_request", message || "Bad request", 400);
    if (!response.ok) throw new ApiError("server", (message || "Request failed") + ` (HTTP ${response.status})`, response.status);
    if (!payload || typeof payload !== "object" || typeof payload.sections !== "object" || payload.sections === null) {
      throw new ApiError("malformed", "The backend answered with data this page does not understand.");
    }
    if (payload.contract !== CONTRACT) {
      throw new ApiError("outdated", `The backend speaks contract ${payload.contract}, this page expects ${CONTRACT}. Deploy matching versions.`);
    }
    return payload;
  }
  return { call };
}
