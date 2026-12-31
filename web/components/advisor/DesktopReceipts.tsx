"use client";

import { useEffect } from "react";

import { readDesktopReceipts } from "@/lib/desktop-receipts";
import { useResource } from "@/lib/hooks/useResource";
import { SESSION_ENDED } from "@/lib/hooks/resource";

const time = new Intl.DateTimeFormat("zh-CN", {
  month: "numeric", day: "numeric", hour: "2-digit", minute: "2-digit",
});

/** Read the last receipts on open, when returning to the tab, or by explicit refresh. No polling. */
export function DesktopReceipts({ accountId }: { accountId: string }) {
  const { data, reload, loading, error } = useResource(async () => {
    const response = await fetch("/api/advisor/desktop", { credentials: "same-origin", cache: "no-store" });
    if (response.status === 401) {
      window.dispatchEvent(new Event(SESSION_ENDED));
      return [];
    }
    if (!response.ok) throw new Error("暂时无法读取 Mac 任务。");
    return readDesktopReceipts(await response.json(), accountId);
  });
  useEffect(() => {
    window.addEventListener("focus", reload);
    return () => window.removeEventListener("focus", reload);
  }, [reload]);
  if (!data?.length && !error) return null;
  const pending = data?.filter((item) => item.waiting).length ?? 0;
  return (
    <details className="desktop-receipts">
      <summary>
        Mac 任务
        <span>{error ? "暂时无法更新" : pending ? `${pending} 项等待结果` : `最近一次 · ${data?.[0].label}`}</span>
      </summary>
      <div className="receipt-intro">
        <span>仅显示原 Mac 最近同步的状态和结果。</span>
        <button type="button" className="btn-quiet" onClick={reload} disabled={loading}>{loading ? "更新中…" : "刷新"}</button>
      </div>
      {data?.map((item) => (
        <article key={item.id}>
          <strong>{item.label}</strong>
          <time dateTime={item.updatedAt}>{time.format(new Date(item.updatedAt))}</time>
          {item.result && <p>{item.result}</p>}
        </article>
      ))}
    </details>
  );
}
