"use client";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";

import { ProjectChecklist } from "@/components/materials/ProjectChecklist";
import { useMaterialEdits } from "@/components/materials/useMaterialEdits";
import { Icon } from "@/components/shell/Icon";
import type { ApplicationRecord } from "@/lib/application-records";

/** Side-by-side when there is space. On narrow screens the same checklist is a modal sheet. */
export function ProjectInspector({ record, close, ask }: {
  record: ApplicationRecord;
  close: () => void;
  ask: () => void;
}) {
  const { busy, problem, actions } = useMaterialEdits();
  const [narrow, setNarrow] = useState(false);
  const dialog = useRef<HTMLDialogElement>(null);
  const dismiss = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    const media = matchMedia("(max-width: 1080px)");
    const read = () => setNarrow(media.matches);
    read();
    media.addEventListener("change", read);
    return () => media.removeEventListener("change", read);
  }, []);

  useEffect(() => {
    const sheet = dialog.current;
    if (narrow) sheet?.showModal();
    else dismiss.current?.focus({ preventScroll: true });
    return () => sheet?.close();
  }, [narrow, record.id]);

  const body = (
    <>
      <header className="inspector-bar">
        <h2 id="inspector-title"><Icon name="applications" />申请详情</h2>
        <Link className="btn-quiet" href="/materials">全部材料<Icon name="expand" /></Link>
        <button type="button" className="icon-button" aria-label="关闭申请详情" title="关闭（Esc）" ref={dismiss} onClick={close}>
          <Icon name="close" />
        </button>
      </header>
      <ProjectChecklist record={record} busy={busy} problem={problem} actions={actions} ask={ask} />
    </>
  );
  if (narrow) return (
    <dialog
      className="project-inspector is-sheet"
      aria-labelledby="inspector-title"
      ref={dialog}
      onCancel={event => { event.preventDefault(); close(); }}
      onClick={event => { if (event.target === event.currentTarget) close(); }}
    >
      <div>{body}</div>
    </dialog>
  );
  return (
    <aside
      className="project-inspector"
      aria-labelledby="inspector-title"
      onKeyDown={event => {
        if (event.key === "Escape" && !event.nativeEvent.isComposing && !event.defaultPrevented) {
          event.preventDefault();
          close();
        }
      }}
    >
      {body}
    </aside>
  );
}
