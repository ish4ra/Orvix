// Request routing for translate-subtitle-si. index.ts wires in the
// environment and the production services; tests call this directly.
//
// A POST whose JSON body has `v === 2` (the number) goes to Orvix Managed v2
// (v2.ts). Every other request, including old clients' `segments` and `text`
// bodies, goes to the original path in v1.ts exactly as before (D2).

import { handleV1 } from "./v1.ts";
import { handleV2, type V2Deps } from "./v2.ts";

export interface TranslateDeps {
  /** The server's Gemini key for v1, read per request. */
  geminiApiKey(): string | undefined;
  /** The v2 services, created only for v2 requests. */
  v2(): V2Deps;
}

/** The parsed body when it is a v2 request; null otherwise. Never consumes `req`'s body. */
async function v2Body(req: Request): Promise<Record<string, unknown> | null> {
  if (req.method !== "POST") return null;
  try {
    const body = await req.clone().json();
    return body && typeof body === "object" && !Array.isArray(body) && body.v === 2
      ? body as Record<string, unknown>
      : null;
  } catch {
    return null;
  }
}

export async function handleTranslateSubtitle(req: Request, deps: TranslateDeps): Promise<Response> {
  const v2 = await v2Body(req);
  if (v2) return handleV2(v2, req, deps.v2());
  return handleV1(req, deps.geminiApiKey());
}
