"use client";

import Link from "next/link";
import type { ReactNode } from "react";

import { useAuth } from "@/components/auth/AuthProvider";
import { useApplicationRecords } from "@/components/shell/ApplicationRecords";
import { Icon, type IconName } from "@/components/shell/Icon";
import { useNavigation } from "@/components/shell/Navigation";
import { agentActions, type Overview } from "@/lib/overview";

function Action({ icon, label, detail, href, onClick, time }: {
  icon: IconName;
  label: string;
  detail: string;
  href?: string;
  onClick?: () => void;
  time?: ReactNode;
}) {
  const body = (
    <>
      <Icon name={icon} />
      <span className="action-copy">
        <span>{label}</span>
        <span>{detail}</span>
      </span>
      {time ?? <Icon name="chevron" className="action-end" />}
    </>
  );
  const title = `${label} · ${detail}`;
  return href
    ? <Link href={href} title={title}>{body}</Link>
    : <button type="button" onClick={onClick} title={title}>{body}</button>;
}

/** Public browsing first for a guest, real work only once the account's own records have loaded. */
export function StartActions({ overview, open }: { overview: Overview | null; open: (id: string) => void }) {
  const { gated, ready, requireLogin } = useAuth();
  const { push } = useNavigation();
  const { error, reload } = useApplicationRecords();
  const browse = <Action href="/schools" icon="schools" label="查找学校和项目" detail="按专业、地区或排名筛选" />;
  const add = (
    <Action
      icon="plus"
      label="添加申请"
      detail="记录已选项目和截止日期"
      href={gated ? undefined : "/applications?add=1"}
      onClick={() => void requireLogin().then(ok => { if (ok) push("/applications?add=1"); })}
    />
  );
  const focus = overview ? agentActions(overview) : [];
  const waiting = !ready || (!gated && !overview && !error);
  return (
    <div className="start-actions" aria-label="快捷操作" role="group" aria-busy={waiting}>
      {waiting ? (
        <div className="start-loading" role="status">正在读取申请…</div>
      ) : !gated && error ? (
        <>
          <Action icon="retry" onClick={reload} label="重新读取申请" detail="上次同步失败" />
          {browse}
          <Action icon="applications" href="/applications" label="我的申请" detail="查看申请记录" />
        </>
      ) : focus.length ? (
        <>
          {focus.map(action => (
            <Action
              key={action.id}
              icon={action.icon}
              label={action.title}
              detail={action.detail}
              onClick={() => open(action.id)}
              time={action.time ? <span className={action.soon ? "action-time soon" : "action-time"}>{action.time}</span> : null}
            />
          ))}
          {focus.length === 1 && <Action icon="materials" href="/materials" label="整理材料" detail="核对官网要求和自己的清单" />}
          <Action icon="overview" href="/overview" label="查看时间表" detail={overview?.unknown.length ? `${overview.unknown.length} 个项目待确认截止日期` : "查看全部申请和下一步任务"} />
        </>
      ) : overview?.total ? (
        <>
          <Action icon="applications" href="/applications" label="查看申请结果" detail="更新录取和提交状态" />
          {browse}
          {add}
        </>
      ) : (
        <>
          {browse}
          {add}
          {gated
            ? <Action icon="overview" href="/overview" label="查看申请示例" detail="看看如何跟踪进度和截止日期" />
            : <Action icon="profile" href="/me" label="查看申请背景" detail="补充成绩、语言和目标地区" />}
        </>
      )}
    </div>
  );
}
