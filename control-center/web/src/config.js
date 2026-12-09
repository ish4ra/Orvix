// Public configuration. The publishable key is the same public key the app
// ships; it grants nothing by itself. The orvix-admin function answers only
// the owner's access token, and that check is the security boundary.
export const PROJECT_URL = "https://kpjuisxofwqxhbnnsyzf.supabase.co";
export const PUBLISHABLE_KEY = "sb_publishable_HmqvNavX_iovenN3YRgpmA_cgxQdG9y";
export const ENDPOINT = PROJECT_URL + "/functions/v1/orvix-admin";
/// The backend response contract this page understands.
export const CONTRACT = 2;
export const REQUEST_TIMEOUT_MS = 30000;
/// Cached answers are reused this long when moving between views.
export const CACHE_TTL_MS = 60000;
/// Views that auto-refresh while visible, and how often.
export const AUTO_REFRESH_MS = { live: 30000, overview: 120000, health: 120000 };
