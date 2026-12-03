// Human-readable device names from the privacy-safe fields the app reports.
//
// Inputs: the Orvix build (platform), and on Android only, Build.MANUFACTURER,
// Build.MODEL and a TV/Mobile class from the leanback feature. Other
// platforms report no model at all, so their label names the platform only.
//
// Rules:
// * A marketing name is used only when the model code identifies it
//   unambiguously (`confidence: "exact"`), e.g. SM-S928B -> Galaxy S24 Ultra.
// * Codes that identify a product family but not the exact product keep the
//   code in the label (`confidence: "family"`), e.g. "Xiaomi Mi Box (MIBOX4)".
// * Anything else is shown as reported (`confidence: "reported"`).
// * Nothing is inferred from weak evidence, and the raw values always travel
//   with the label for debugging.
// * No hardware identifier is used or needed.

export type DeviceConfidence = "exact" | "family" | "reported" | "platform" | "unknown";

export type DeviceInput = {
  platform?: unknown;
  manufacturer?: unknown;
  model?: unknown;
  device_type?: unknown;
};

export type Device = {
  label: string;
  confidence: DeviceConfidence;
  /// "TV", "Mobile", "Desktop" or null, as the app reported it.
  form_factor: "TV" | "Mobile" | "Desktop" | null;
  raw: { manufacturer: string | null; model: string | null; device_type: string | null };
};

const clean = (value: unknown): string | null => {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  return trimmed && trimmed.toLowerCase() !== "unknown" ? trimmed : null;
};

const MANUFACTURER_NAMES: Record<string, string> = {
  samsung: "Samsung",
  xiaomi: "Xiaomi",
  redmi: "Redmi",
  poco: "POCO",
  google: "Google",
  oneplus: "OnePlus",
  oppo: "OPPO",
  vivo: "vivo",
  realme: "realme",
  huawei: "HUAWEI",
  honor: "HONOR",
  motorola: "Motorola",
  nokia: "Nokia",
  sony: "Sony",
  lge: "LG",
  lg: "LG",
  amazon: "Amazon",
  nvidia: "NVIDIA",
  tcl: "TCL",
  hisense: "Hisense",
  infinix: "Infinix",
  tecno: "TECNO",
  asus: "ASUS",
  lenovo: "Lenovo",
  zte: "ZTE",
  nothing: "Nothing",
};

export function manufacturerName(value: unknown): string | null {
  const make = clean(value);
  if (!make) return null;
  return MANUFACTURER_NAMES[make.toLowerCase()] ?? make.charAt(0).toUpperCase() + make.slice(1);
}

// Samsung model codes: "SM-" + series letter + three digits identify the
// product; the suffix is the region/carrier (B, U, U1, W, N, 0, E, ...).
const SAMSUNG_EXACT: Record<string, string> = {
  "SM-S938": "Galaxy S25 Ultra",
  "SM-S936": "Galaxy S25+",
  "SM-S931": "Galaxy S25",
  "SM-S928": "Galaxy S24 Ultra",
  "SM-S926": "Galaxy S24+",
  "SM-S921": "Galaxy S24",
  "SM-S918": "Galaxy S23 Ultra",
  "SM-S916": "Galaxy S23+",
  "SM-S911": "Galaxy S23",
  "SM-S711": "Galaxy S23 FE",
  "SM-S908": "Galaxy S22 Ultra",
  "SM-S906": "Galaxy S22+",
  "SM-S901": "Galaxy S22",
  "SM-G998": "Galaxy S21 Ultra",
  "SM-G996": "Galaxy S21+",
  "SM-G991": "Galaxy S21",
  "SM-G990": "Galaxy S21 FE",
  "SM-A556": "Galaxy A55",
  "SM-A546": "Galaxy A54",
  "SM-A536": "Galaxy A53",
  "SM-A356": "Galaxy A35",
  "SM-A346": "Galaxy A34",
  "SM-A256": "Galaxy A25",
  "SM-A156": "Galaxy A15 5G",
  "SM-A155": "Galaxy A15",
  "SM-A146": "Galaxy A14 5G",
  "SM-A145": "Galaxy A14",
};

type FamilyRule = { test: (model: string) => boolean; label: string };

// Product families recognizable from the model code, without the exact model.
const FAMILIES: FamilyRule[] = [
  { test: (m) => /^MIBOX/.test(m) || ["MDZ-16-AB", "MDZ-22-AB", "MDZ-28-AA"].includes(m), label: "Xiaomi Mi Box" },
  { test: (m) => /^AFT[A-Z0-9]+$/.test(m), label: "Amazon Fire TV" },
];

const PLATFORM_LABELS: Record<string, string> = {
  Windows: "Windows PC",
  macOS: "Mac",
  iOS: "iPhone / iPad",
  Linux: "Linux PC",
  "Android TV": "Android TV device",
  "Android Mobile": "Android device",
};

function formFactor(value: string | null): Device["form_factor"] {
  const v = value?.toLowerCase();
  if (v === "tv") return "TV";
  if (v === "mobile") return "Mobile";
  if (v === "desktop") return "Desktop";
  return null;
}

export function describeDevice(input: DeviceInput): Device {
  const manufacturer = clean(input.manufacturer);
  const model = clean(input.model);
  const deviceType = clean(input.device_type);
  const platform = typeof input.platform === "string" ? input.platform : "Unknown";
  const raw = { manufacturer, model, device_type: deviceType };
  const form_factor = formFactor(deviceType);
  const make = manufacturerName(manufacturer);

  if (model) {
    const code = model.toUpperCase();
    const samsung = /^(SM-[A-Z]\d{3})/.exec(code)?.[1];
    if (samsung && SAMSUNG_EXACT[samsung]) {
      return { label: `Samsung ${SAMSUNG_EXACT[samsung]}`, confidence: "exact", form_factor, raw };
    }
    const family = FAMILIES.find((rule) => rule.test(code));
    if (family) {
      return { label: `${family.label} (${model})`, confidence: "family", form_factor, raw };
    }
    if (code === "SHIELD ANDROID TV") {
      return { label: "NVIDIA SHIELD TV", confidence: "exact", form_factor, raw };
    }
    // Models such as "Pixel 8 Pro" already are the product name.
    const label = make && !model.toLowerCase().includes(make.toLowerCase()) ? `${make} ${model}` : model;
    return { label, confidence: "reported", form_factor, raw };
  }

  if (make) {
    return { label: `${make} (model not reported)`, confidence: "reported", form_factor, raw };
  }
  const platformLabel = PLATFORM_LABELS[platform];
  if (platformLabel) return { label: platformLabel, confidence: "platform", form_factor, raw };
  return { label: "Unknown device", confidence: "unknown", form_factor, raw };
}
