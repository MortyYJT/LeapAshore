import assert from "node:assert/strict";
import { test } from "node:test";

import {
  APPLICATION_STATUSES,
  TIER_OF_BAND,
  applicationStatusLabel,
  verifiedMark,
} from "./taxonomy.ts";
import { RECORD_STATUSES, recordStatusLabel } from "./application-records.ts";
import { DOMESTIC_TIER_OPTIONS, OVERSEAS_BAND_OPTIONS } from "./schools.ts";

test("record lists, status menus and labels agree on every known status in order", () => {
  const pairs = [
    ["considering", "考虑中"], ["applying", "准备中"], ["submitted", "已提交"],
    ["offered", "收到录取"], ["rejected", "未录取"], ["excluded", "已放弃"],
  ];
  assert.deepEqual(RECORD_STATUSES, pairs);
  assert.deepEqual(APPLICATION_STATUSES.map(({ value, label }) => [value, label]), pairs);
  for (const [value, label] of pairs) assert.equal(recordStatusLabel(value), label);
  assert.equal(applicationStatusLabel("waitlisted"), "考虑中");
  assert.equal(recordStatusLabel("waitlisted"), "waitlisted");
});

test("the school picker offers four domestic tiers and six overseas bands including uncertain", () => {
  assert.deepEqual(DOMESTIC_TIER_OPTIONS.map((o) => o.value), ["985", "211", "双非", "专科"]);
  assert.equal(OVERSEAS_BAND_OPTIONS.length, 6);
  assert.ok(OVERSEAS_BAND_OPTIONS.some((o) => o.value === "不确定"));
});

test("only a page a person checked carries a mark; the other stored statuses show nothing", () => {
  assert.deepEqual(["待核验", "机器核对", "已核验", "失效", undefined].map(verifiedMark), [null, null, "已核对", null, null]);
});

test("the one-character bands name the full tiers", () => {
  assert.deepEqual(TIER_OF_BAND, { 保: "保底", 稳: "稳妥", 冲: "冲刺" });
});
