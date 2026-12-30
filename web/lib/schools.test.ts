import { test } from "node:test";
import assert from "node:assert/strict";
import { DOMESTIC_TIER_OPTIONS, OVERSEAS_BAND_OPTIONS } from "./schools.ts";

test("offers exactly the four supported domestic tiers", () => {
  assert.deepEqual(
    DOMESTIC_TIER_OPTIONS.map((o) => o.value),
    ["985", "211", "双非", "专科"],
  );
});

test("offers a QS band for overseas institutions, which are never detected automatically", () => {
  assert.equal(OVERSEAS_BAND_OPTIONS.length, 6);
  assert.ok(OVERSEAS_BAND_OPTIONS.some((o) => o.value === "不确定"));
});
