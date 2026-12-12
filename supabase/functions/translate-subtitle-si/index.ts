import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { handleTranslateSubtitle } from "./handler.ts";
import { productionV2Deps } from "./production.ts";

// v1 (`segments`/`text`) is unchanged; `v: 2` bodies go to Orvix Managed v2.
// See README.md.
Deno.serve((req: Request) =>
  handleTranslateSubtitle(req, {
    geminiApiKey: () => Deno.env.get("GEMINI_API_KEY"),
    v2: () => productionV2Deps((name) => Deno.env.get(name)),
  })
);
