import { desktopStatus } from "./advisor-run.ts";

export interface DesktopReceipt {
  id: string;
  updatedAt: string;
  waiting: boolean;
  label: string;
  result?: string;
}

/** Never render a launch card, instructions or a different account's late response on the Web. */
export function readDesktopReceipts(payload: unknown, owner: string): DesktopReceipt[] {
  const data = payload as { accountId?: unknown; items?: unknown } | null;
  if (!owner || data?.accountId !== owner || !Array.isArray(data.items)) return [];
  const receipts: DesktopReceipt[] = [];
  for (const row of data.items) {
    if (!row || typeof row.delegationId !== "string" || typeof row.updatedAt !== "string" || !Number.isFinite(Date.parse(row.updatedAt))) continue;
    const waiting = row.status === "awaiting_result";
    if (!waiting && row.status !== "result_received") continue;
    const receipt: DesktopReceipt = {
      id: row.delegationId,
      updatedAt: row.updatedAt,
      waiting,
      label: desktopStatus(row.status, row.outcome),
    };
    if (!waiting && typeof row.result === "string") receipt.result = row.result;
    receipts.push(receipt);
  }
  return receipts;
}
