"use client";

import Link from "next/link";
import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";

import { useAuth } from "@/components/auth/AuthProvider";
import { useApplicationRecords } from "@/components/shell/ApplicationRecords";
import { Icon } from "@/components/shell/Icon";
import { Mark } from "@/components/shell/Mark";
import { starterQuestions } from "@/lib/advisor-run";
import { beijingToday } from "@/lib/deadlines";
import { agentActions, overviewOf, programOf, projectQuestion } from "@/lib/overview";

import { useAdvisorChat, useAdvisorDock } from "./AdvisorProvider";
import { DesktopReceipts } from "./DesktopReceipts";
import { ProjectInspector } from "./ProjectInspector";
import { TurnView, type Line } from "./Run";
import { StartActions } from "./StartActions";

const HOW = [
  ["申请进度", "登录后，顾问能看到你的项目、轮次、截止日期和材料。"],
  ["查学校", "只引用已收录的官方页面，查不到会直说。"],
  ["改申请", "修改申请、勾选材料和调整选校组合前，会先请你确认。"],
  ["申请背景", "告诉顾问的成绩和学校会直接记入你的背景资料。"],
];

/** The page and the dock share their conversation, pending confirmations and unsent draft. */
export function Advisor({ variant }: { variant: "dock" | "page" }) {
  const chat = useAdvisorChat();
  const dock = useAdvisorDock();
  const records = useApplicationRecords();
  const { state, gated, requireLogin } = useAuth();
  const thread = useRef<HTMLDivElement>(null);
  const input = useRef<HTMLTextAreaElement>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  const [menu, setMenu] = useState<"about" | "starters" | "projects" | null>(null);
  const opener = useRef<HTMLElement | null>(null);
  const followTail = useRef(true);
  const running = chat.runningTurn !== null;
  const page = variant === "page";
  const empty = chat.turns.length === 0;
  const today = beijingToday();
  const overview = useMemo(() => records.data ? overviewOf(records.data, today) : null, [records.data, today]);
  const starters = useMemo(() => starterQuestions(overview), [overview]);
  const urgent = page && !empty && overview && !records.error ? agentActions(overview)[0] : null;
  const picked = page && overview?.rows.find(row => row.record.id === records.selected)?.record;
  const lines = useMemo(() => {
    const map = new Map<string, Line>();
    for (const row of overview?.rows ?? []) {
      const line = { colour: row.line, code: row.code };
      map.set(row.record.id, line);
      if (row.record.programId) map.set(row.record.programId, line);
    }
    return map;
  }, [overview]);

  useLayoutEffect(() => {
    const element = thread.current;
    if (element && followTail.current) element.scrollTop = element.scrollHeight;
  }, [chat.turns]);

  const focusSeen = useRef(dock.focusRequest);
  useEffect(() => {
    if (dock.focusRequest === focusSeen.current) return;
    focusSeen.current = dock.focusRequest;
    input.current?.focus();
  }, [dock.focusRequest]);

  useEffect(() => {
    if (menu) dialog.current?.showModal();
  }, [menu]);

  function open(id: string) {
    dialog.current?.close();
    if (!picked) opener.current = document.activeElement as HTMLElement | null;
    records.select(id);
  }

  function close() {
    records.select(null);
    requestAnimationFrame(() => {
      (opener.current?.isConnected ? opener.current : input.current)?.focus({ preventScroll: true });
      opener.current = null;
    });
  }

  function insert(question: string) {
    dialog.current?.close();
    chat.insert(question);
    requestAnimationFrame(() => {
      input.current?.focus();
      const length = input.current?.value.length ?? 0;
      input.current?.setSelectionRange(length, length);
    });
  }

  const Heading = page ? "h1" : "h2";
  const submit = () => {
    followTail.current = true;
    void chat.send(chat.draft);
  };

  return (
    <>
      <section className={`advisor advisor-${variant}${empty ? " is-empty" : ""}`} aria-labelledby={`advisor-title-${variant}`}>
        <header className="advisor-head">
          <Heading id={`advisor-title-${variant}`}>AI 顾问</Heading>
          <button type="button" className="icon-button advisor-info" aria-label="了解顾问的能力和权限" title="顾问的能力和权限" onClick={() => setMenu("about")}>
            <Icon name="info" />
          </button>
          <div className="advisor-tools">
            {page && Boolean(overview?.rows.length) && (
              <button type="button" className="btn-quiet" onClick={() => setMenu("projects")} aria-haspopup="dialog">
                <Icon name="applications" />申请项目
              </button>
            )}
            {!empty && (
              <button type="button" className="btn-quiet" onClick={chat.reset} disabled={running}>
                <Icon name="plus" />新对话
              </button>
            )}
            {!page ? (
              <>
                <Link className="icon-button" href="/advisor" aria-label="在整页打开顾问" title="在整页打开">
                  <Icon name="expand" />
                </Link>
                <button type="button" className="icon-button" aria-label="收起顾问" title="收起（⌘/Ctrl J）" onClick={() => {
                  dock.setOpen(false);
                  document.getElementById("advisor-toggle")?.focus();
                }}>
                  <Icon name="close" />
                </button>
              </>
            ) : (
              <Link className="icon-button advisor-redock" href="/overview" aria-label="回到总览，把顾问停在右侧" title="和总览并排" onClick={() => dock.setOpen(true)}>
                <Icon name="dock" />
              </Link>
            )}
          </div>
        </header>

        {state?.account?.id && <DesktopReceipts key={state.account.id} accountId={state.account.id} />}
        {urgent?.soon && (
          <button type="button" className="chat-task" onClick={() => open(urgent.id)} title={urgent.title + " · " + urgent.detail}>
            <Icon name={urgent.icon} />
            <span className="action-copy"><span>{urgent.title}</span><span>{urgent.detail}</span></span>
            <span className="action-time soon">{urgent.time}</span>
            <Icon name="chevron" />
          </button>
        )}
        {!empty && (
          <div
            className="thread" ref={thread} role="log" aria-live="polite" aria-busy={running} tabIndex={0} aria-label="对话"
            onScroll={event => {
              const element = event.currentTarget;
              followTail.current = element.scrollHeight - element.clientHeight - element.scrollTop <= 48;
            }}
          >
            <div className="thread-inner">
              {chat.turns.map((turn, index) => (
                <TurnView
                  key={turn.id} turn={turn} running={chat.runningTurn === turn.id} busy={running}
                  last={index === chat.turns.length - 1} lines={lines} onAnswer={chat.answer} onRetry={chat.retry}
                />
              ))}
            </div>
          </div>
        )}

        <div className={empty ? "hello" : "reply"}>
          <div className="composer-stack">
            {empty && page && <div className="agent-mark" aria-hidden="true"><Mark size={440} /></div>}
            <form className="advisor-composer" onSubmit={event => {
              event.preventDefault();
              if (running) chat.stop();
              else submit();
            }}>
              <div className="composer-field">
                <textarea
                  id="advisor-input" ref={input} rows={1} maxLength={2000} value={chat.draft}
                  placeholder={empty ? "问问选校、截止日期或申请材料…" : "继续提问…"}
                  aria-label="给顾问的消息"
                  onChange={event => chat.setDraft(event.target.value)}
                  onKeyDown={event => {
                    if (event.key === "Enter" && !event.shiftKey && !event.nativeEvent.isComposing && event.keyCode !== 229) {
                      event.preventDefault();
                      if (!running) submit();
                    }
                  }}
                />
                <div className="composer-controls">
                  <button type="button" className="btn-quiet" aria-label="常用提问" title="选择一条问题放入输入框" onClick={() => setMenu("starters")}>
                    <Icon name="plus" />常用提问
                  </button>
                  {gated && (
                    <div className="composer-hint is-gated">
                      <button type="button" onClick={() => void requireLogin()}>登录</button><span>后提问</span>
                    </div>
                  )}
                  {chat.draft.length >= 1800 && <span className="draft-count" role="status">{chat.draft.length}/2000</span>}
                  {running ? (
                    <button type="submit" className="send" aria-label="停止" title="停止（Esc）"><Icon name="stop" /></button>
                  ) : (
                    <button type="submit" className="send" aria-label={gated ? "登录后发送" : "发送"}
                      title={gated ? "登录后发送（Enter）" : "发送（Enter）"} disabled={!chat.draft.trim()}>
                      <Icon name="send" />
                    </button>
                  )}
                </div>
              </div>
              {chat.draftFull && <p role="alert" className="draft-limit">加上这条问题会超过 2,000 字。原来的草稿已保留。</p>}
            </form>
            {empty && (page ? <StartActions overview={overview} open={open} /> : (
              <div className="asks">
                {starters.map(question => (
                  <button key={question} type="button" onClick={() => insert(question)}>
                    <span>{question}</span><Icon name="arrow" />
                  </button>
                ))}
              </div>
            ))}
          </div>
        </div>

        {menu && (
          <dialog className="advisor-menu" ref={dialog} aria-labelledby="advisor-menu-title" onClose={() => setMenu(null)}
            onClick={event => { if (event.target === event.currentTarget) dialog.current?.close(); }}>
            <div>
              <header className="panel-head">
                <h2 id="advisor-menu-title">{menu === "about" ? "顾问的能力和权限" : menu === "projects" ? "申请项目" : "常用提问"}</h2>
                <button type="button" className="icon-button" aria-label="关闭" onClick={() => dialog.current?.close()}><Icon name="close" /></button>
              </header>
              {menu === "about" ? (
                <dl className="how">
                  {HOW.map(([name, what]) => <div key={name}><dt>{name}</dt><dd>{what}</dd></div>)}
                </dl>
              ) : menu === "projects" ? (
                overview?.rows.map(({ record }) => (
                  <button type="button" className="menu-option" key={record.id} onClick={() => open(record.id)}>
                    <Icon name="applications" /><span>{record.school} · {programOf(record)}</span>
                  </button>
                ))
              ) : (
                starters.map(question => (
                  <button type="button" className="menu-option" key={question} onClick={() => insert(question)}>
                    <Icon name="plus" /><span>{question}</span>
                  </button>
                ))
              )}
            </div>
          </dialog>
        )}
      </section>
      {picked && (
        <ProjectInspector
          key={picked.id} record={picked} close={close}
          ask={() => {
            if (matchMedia("(max-width: 1080px)").matches) records.select(null);
            insert(projectQuestion(picked));
          }}
        />
      )}
    </>
  );
}
