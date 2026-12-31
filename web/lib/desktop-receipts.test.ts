import assert from "node:assert/strict";
import { test } from "node:test";

import { readDesktopReceipts } from "./desktop-receipts.ts";

test("only the signed-in account's read-only handoffs and final text are rendered", () => {
  const base = { conversationId: "one", delegationId: "a", updatedAt: "2026-12-31T12:00:00Z" };
  const response = {
    accountId: "alpha",
    items: [
      { ...base, status: "proposed", summary: "本机卡片" },
      { ...base, status: "awaiting_result", result: "迟到的旧结果", summary: "本机任务" },
      { ...base, delegationId: "b", status: "result_received", outcome: "unverified", result: "有待核实。", screenshot: "data:" },
    ],
  };
  assert.deepEqual(readDesktopReceipts(response, "beta"), []);
  assert.deepEqual(readDesktopReceipts(response, "alpha"), [
    { id: "a", updatedAt: base.updatedAt, waiting: true, label: "已委派，等待结果" },
    { id: "b", updatedAt: base.updatedAt, waiting: false, label: "结果待核实", result: "有待核实。" },
  ]);
});
