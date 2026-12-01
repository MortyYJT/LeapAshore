"use client";

import { useEffect, useState } from "react";

import { Empty, Loading, Notice, Panel } from "@/components/ui";
import { fetchRunningStatus, outcomeRows, seconds, toolFailureRate, type RunningStatus as Status } from "@/lib/admin";

const REMINDER_LABELS: Record<string, string> = {
  sent: "已发送", failed: "失败", uncertain: "结果不明", retry: "待重试", pending: "待发", sending: "发送中",
  cancelled: "取消", expired: "过期",
};
const ALERT_LABELS: Record<string, string> = { "5xx": "接口连续出错", model_account: "模型账户被拒", reminders: "提醒失败" };

/** The running state (openspec observability, #110): counts only, no message and no address. */
export function RunningStatus() {
  const [status, setStatus] = useState<Status | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    fetchRunningStatus().then(setStatus, (failure: Error) => setError(failure.message));
  }, []);

  return (
    <section className="section" aria-labelledby="status-head">
      <div className="section-head">
        <h2 id="status-head">运行状况</h2>
        <span className="muted">只有计数，不含对话内容和邮箱。顾问记录保留 180 天。</span>
      </div>
      {error && <Notice error>{error}</Notice>}
      {!status && !error && <Loading what="运行状况" />}
      {status && <Figures status={status} />}
    </section>
  );
}

function Figures({ status }: { status: Status }) {
  const { advisor } = status;
  const rate = toolFailureRate(advisor);
  const spent = advisor.costByDay.reduce((sum, day) => sum + day.costCny, 0);
  return (
    <>
      <Panel label="账号与顾问">
        <dl className="status-facts">
          <Fact name="账号" value={`${status.accounts.total}（7 天新增 ${status.accounts.new7d}）`} />
          <Fact name="7 天内来过的客户端" value={status.clientsSeen7d} />
          <Fact name="顾问轮次" value={`24 小时 ${advisor.turns24h} · 7 天 ${advisor.turns7d}`} />
          <Fact
            name="7 天结果"
            value={outcomeRows(advisor.byOutcome7d).map((row) => `${row.label} ${row.count}`).join(" · ") || "—"}
          />
          <Fact
            name="7 天错误"
            value={Object.entries(advisor.errors7d).map(([code, count]) => `${code} ${count}`).join(" · ") || "无"}
          />
          <Fact name="耗时 p50 / p95" value={`${seconds(advisor.latencyMs.p50)} / ${seconds(advisor.latencyMs.p95)}`} />
          <Fact name="工具调用失败" value={rate === null ? "7 天没有工具调用" : `${rate}（${advisor.toolFailures7d} / ${advisor.toolCalls7d}）`} />
          <Fact name="14 天模型花费（估算）" value={`¥${spent.toFixed(3)}，不含申请者自带密钥的轮次`} />
        </dl>
        <table className="status-costs">
          <caption className="muted">每日花费（北京时间）</caption>
          <tbody>
            {advisor.costByDay.map((day) => (
              <tr key={day.day}>
                <th scope="row" className="num">{day.day.slice(5)}</th>
                <td className="num">¥{day.costCny.toFixed(3)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </Panel>
      <Panel label="提醒与采集">
        <dl className="status-facts">
          <Fact name="7 天提醒邮件" value={labelled(status.reminders, REMINDER_LABELS)} />
          <Fact name="采集队列" value={labelled(status.collection, {})} />
        </dl>
      </Panel>
      <Panel label="最近告警">
        {status.alerts.length === 0 ? (
          <Empty>没有告警。</Empty>
        ) : (
          <ul className="rows">
            {status.alerts.map((alert) => (
              <li key={`${alert.at}-${alert.kind}`}>
                <span className="num">{alert.at.replace("T", " ").slice(0, 16)}</span> {ALERT_LABELS[alert.kind] ?? alert.kind}
                {alert.mailed ? "（已发邮件）" : ""}：{alert.summary}
              </li>
            ))}
          </ul>
        )}
      </Panel>
    </>
  );
}

function Fact({ name, value }: { name: string; value: string | number }) {
  return (
    <>
      <dt>{name}</dt>
      <dd className="num">{value}</dd>
    </>
  );
}

function labelled(counts: Record<string, number>, labels: Record<string, string>): string {
  const entries = Object.entries(counts);
  return entries.length ? entries.map(([key, count]) => `${labels[key] ?? key} ${count}`).join(" · ") : "无";
}
