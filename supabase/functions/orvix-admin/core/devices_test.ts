// deno test --allow-read supabase/functions/orvix-admin/
import { describeDevice } from "./devices.ts";
import { assertEquals } from "../test_assert.ts";

const label = (input: Parameters<typeof describeDevice>[0]) => {
  const d = describeDevice(input);
  return [d.label, d.confidence];
};

Deno.test("Samsung codes map to product names for every regional suffix", () => {
  for (const model of ["SM-S928B", "SM-S928U", "SM-S928U1", "sm-s928n", "SM-S9280"]) {
    assertEquals(label({ platform: "Android Mobile", manufacturer: "samsung", model }), ["Samsung Galaxy S24 Ultra", "exact"], model);
  }
  assertEquals(label({ manufacturer: "samsung", model: "SM-A546E" }), ["Samsung Galaxy A54", "exact"]);
});

Deno.test("unknown Samsung codes are shown as reported, never guessed", () => {
  assertEquals(label({ manufacturer: "samsung", model: "SM-X710" }), ["Samsung SM-X710", "reported"]);
  assertEquals(label({ manufacturer: "samsung", model: "SM-S9" }), ["Samsung SM-S9", "reported"]);
});

Deno.test("families keep the model code", () => {
  assertEquals(label({ platform: "Android TV", manufacturer: "Xiaomi", model: "MIBOX4", device_type: "TV" }), ["Xiaomi Mi Box (MIBOX4)", "family"]);
  assertEquals(label({ manufacturer: "Xiaomi", model: "MDZ-22-AB" }), ["Xiaomi Mi Box (MDZ-22-AB)", "family"]);
  assertEquals(label({ manufacturer: "Amazon", model: "AFTMM" }), ["Amazon Fire TV (AFTMM)", "family"]);
  assertEquals(label({ manufacturer: "NVIDIA", model: "SHIELD Android TV" }), ["NVIDIA SHIELD TV", "exact"]);
});

Deno.test("reported names are prettified without duplicating the maker", () => {
  assertEquals(label({ manufacturer: "Google", model: "Pixel 8 Pro" }), ["Google Pixel 8 Pro", "reported"]);
  assertEquals(label({ manufacturer: "OnePlus", model: "OnePlus 12" }), ["OnePlus 12", "reported"]);
  assertEquals(label({ manufacturer: "lge", model: "LM-G900" }), ["LG LM-G900", "reported"]);
  assertEquals(label({ manufacturer: "Google", model: null }), ["Google (model not reported)", "reported"]);
});

Deno.test("platforms without model telemetry name the platform only", () => {
  assertEquals(label({ platform: "Windows", device_type: "Desktop" }), ["Windows PC", "platform"]);
  assertEquals(label({ platform: "macOS" }), ["Mac", "platform"]);
  assertEquals(label({ platform: "iOS", device_type: "Mobile" }), ["iPhone / iPad", "platform"]);
  assertEquals(label({ platform: "Android TV" }), ["Android TV device", "platform"]);
  assertEquals(label({ platform: "Unknown" }), ["Unknown device", "unknown"]);
});

Deno.test("malformed values are ignored and raw values are kept", () => {
  const d = describeDevice({ platform: "Android Mobile", manufacturer: "  ", model: 42, device_type: "unknown" });
  assertEquals([d.label, d.form_factor, d.raw], ["Android device", null, { manufacturer: null, model: null, device_type: null }]);
  const s = describeDevice({ manufacturer: "samsung", model: " SM-S928B ", device_type: "Mobile" });
  assertEquals(s.raw, { manufacturer: "samsung", model: "SM-S928B", device_type: "Mobile" });
  assertEquals(s.form_factor, "Mobile");
});
