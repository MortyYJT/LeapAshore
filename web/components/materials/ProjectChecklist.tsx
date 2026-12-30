"use client";

import Link from "next/link";

import { Icon } from "@/components/shell/Icon";
import { Notice } from "@/components/ui";
import { activeRecord, deadlineLabel, RECORD_STATUSES, type ApplicationRecord } from "@/lib/application-records";
import { progressLabel } from "@/lib/materials";
import { programOf } from "@/lib/overview";

import { MaterialChecklist } from "./MaterialChecklist";
import type { MaterialsActions } from "./MaterialsBoard";

/** A single record, including its exact source and version. Never ticks a second application. */
export function ProjectChecklist({
  record, busy, problem, actions, ask,
}: {
  record: ApplicationRecord;
  busy: boolean;
  problem: string | null;
  actions: MaterialsActions;
  ask?: () => void;
}) {
  const active = activeRecord(record);
  const progress = progressLabel(record);
  const status = RECORD_STATUSES.find(([key]) => record.status === key)?.[1];
  return (
    <section className="project-checklist" aria-labelledby="project-name">
      <header>
        <h2 id="project-name">{record.school}</h2>
        <p>{programOf(record)}</p>
      </header>
      <dl>
        <div>
          <dt>申请状态</dt>
          <dd>{status ?? record.status}</dd>
        </div>
        <div>
          <dt>截止日期</dt>
          <dd>
            {record.deadline ? deadlineLabel(record) : "待确认"}
            {record.deadline && !record.checkedAt && <small>待复核</small>}
          </dd>
        </div>
      </dl>
      <div className="project-actions">
        <Link className="btn-quiet" href={`/applications?edit=${encodeURIComponent(record.id)}`}>编辑申请<Icon name="chevron" /></Link>
        {record.sourceUrl && (
          <a className="btn-quiet" href={record.sourceUrl} target="_blank" rel="noreferrer">日期来源<Icon name="external" /></a>
        )}
        {active && ask && <button type="button" className="btn-quiet" onClick={ask}><Icon name="advisor" />问顾问</button>}
      </div>
      {active && (
        <>
          <div className="project-progress">
            <h3>{record.programId && record.materials.length ? "材料清单" : "我的材料清单"}</h3>
            <span role="status">{busy ? "保存中…" : progress ? `已勾选 ${progress}` : "尚未添加"}</span>
          </div>
          {problem && <Notice error>{problem}</Notice>}
          <MaterialChecklist
            materials={record.materials}
            extracted={record.materialsExtracted}
            catalog={Boolean(record.programId)}
            pageUrl={record.materialsPageUrl}
            unread={record.materialsUnread}
            ticked={{}}
            onTick={(key, ready) => {
              const entry = record.materials.find(item => item.key === key);
              if (entry) void actions.tick(record, [entry], ready);
            }}
            custom={record.customMaterials}
            onCustom={next => actions.custom(record, next)}
            disabled={busy}
          />
        </>
      )}
    </section>
  );
}
