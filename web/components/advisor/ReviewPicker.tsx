"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { fetchMaterials } from "@/lib/api";
import type { ApplicationRecord } from "@/lib/application-records";
import type { ServedDocument } from "@/lib/materials-source";
import type { MaterialReview } from "@/lib/advisor";

export function ReviewPicker({ records, onReview }: {
  records: ApplicationRecord[];
  onReview: (message: string, selection: MaterialReview) => void;
}) {
  const [open, setOpen] = useState(false);
  const [docs, setDocs] = useState<ServedDocument[] | null>(null);
  const [failed, setFailed] = useState(false);
  const [applicationId, setApplication] = useState("");
  const [ids, setIds] = useState<string[]>([]);
  const selected = records.find((r) => r.id === applicationId);

  useEffect(() => {
    if (!open) return;
    let active = true;
    fetchMaterials().then((items) => {
      if (active) setDocs(items.filter((d) => d.kind !== "passport" &&
        d.currentVersion?.mimeType === "application/pdf" && d.currentVersion.byteSize <= 2 * 1024 * 1024));
    }).catch(() => { if (active) setFailed(true); });
    return () => { active = false; };
  }, [open]);

  return (
    <details className="review-picker" onToggle={(event) => {
      setOpen(event.currentTarget.open);
      setApplication("");
      setIds([]);
      setDocs(null);
      setFailed(false);
    }}>
      <summary>复查申请材料</summary>
      {open && <>
        <select aria-label="复查哪份申请" value={applicationId} onChange={(e) => {
          setApplication(e.target.value);
          setIds([]);
        }}>
          <option value="">选择一份申请</option>
          {records.map((r) => <option key={r.id} value={r.id}>{r.school} · {r.name} · {r.round || "轮次未知"}</option>)}
        </select>
        {failed ? <p role="alert">读取失败，请收起后重试。</p> : !docs ? <p>正在读取材料库…</p> : <>
          <p>从<Link href="/materials">材料库</Link>选 1–3 份文字 PDF，每份最多 2 MB。请勿选择护照等敏感文件。</p>
          {docs.length === 0 && <p>暂无符合条件的文件。</p>}
          {docs.map((doc) => {
            const v = doc.currentVersion!;
            const index = ids.indexOf(v.id);
            return <label key={v.id}>
              <input type="checkbox" checked={index >= 0} disabled={!selected || (index < 0 && ids.length >= 3)}
                onChange={(e) => setIds(e.target.checked ? [...ids, v.id] : ids.filter((id) => id !== v.id))} />
              {index >= 0 && `文件 ${index + 1} · `}{doc.title} · v{v.versionNo}
            </label>;
          })}
          {docs.length > 0 && <>
            <p>本次将把所选申请和每份文件的前 4000 字发送给当前模型。回答保存在对话中，不会修改申请。</p>
            <button type="button" className="btn btn-secondary btn-small" disabled={!selected || !ids.length}
              onClick={() => selected && onReview(
                `帮我看看这个项目还缺什么（${selected.school} · ${selected.name}，复查 ${ids.length} 份文件）`,
                { applicationId, applicationVersion: selected.version, versionIds: ids },
              )}>发送并复查</button>
          </>}
        </>}
      </>}
    </details>
  );
}
