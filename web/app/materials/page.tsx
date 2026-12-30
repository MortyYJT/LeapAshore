"use client";

import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { Suspense, useEffect, useMemo, type ReactNode } from "react";

import { RequireAccount, useAuth } from "@/components/auth/AuthProvider";
import { ProjectChecklist } from "@/components/materials/ProjectChecklist";
import { useMaterialEdits } from "@/components/materials/useMaterialEdits";
import { MaterialsBoard } from "@/components/materials/MaterialsBoard";
import { MaterialFiles } from "@/components/profile/MeView";
import { useApplicationRecords } from "@/components/shell/ApplicationRecords";
import { Bar, MaterialsBody } from "@/components/shell/RouteSkeleton";
import { Notice } from "@/components/ui";
import { materialsModel, type MapLine, type MaterialsModel } from "@/lib/materials-map";
import { activeRecord } from "@/lib/application-records";

/**
 * 材料: what each program asks the applicant to send, drawn as a line map and listed under it, then
 * the applicant's own checklists and the files they uploaded.
 *
 * Everything about a program's requirements is what the catalogue collected from its official page;
 * a program whose page has not been read says so, and so does one whose page lists no documents. A signed-out visitor gets the same map for a few
 * catalogue programs when enough of them have been read, and the plain sign-in block otherwise.
 */
export default function MaterialsPage() {
  return (
    <main className="page materials">
      <RequireAccount
        what="你的材料"
        fallback={<SignedOut />}
        pending={
          <Frame finding={<Bar width="16em" />}>
            <MaterialsBody />
          </Frame>
        }
      >
        <Suspense fallback={<MaterialsBody />}>
          <Workspace />
        </Suspense>
      </RequireAccount>
    </main>
  );
}

function Frame({ finding, demo = false, children }: { finding: ReactNode; demo?: boolean; children: ReactNode }) {
  return (
    <>
      <header className={`page-head${demo ? " has-note" : ""}`}>
        <div>
          {demo ? (
            <div className="marked">
              <h1>材料</h1>
              <span className="pill pill-sample">演示</span>
            </div>
          ) : (
            <h1>材料</h1>
          )}
          <p className="finding">{finding}</p>
        </div>
      </header>
      {children}
    </>
  );
}

/** A few programs by name, more than two as a count. */
function named(lines: readonly MapLine[]): string {
  return lines.length > 2 ? `${lines.length} 个项目` : lines.map((line) => line.record.school).join("、");
}

/**
 * The sentence under the title: how much is known, what every program asks for, what only some do,
 * how far along. "准备一份就够" is said only of materials every program asks for in the same form.
 */
function Finding({ model }: { model: MaterialsModel }) {
  const { lines, unread, silent, manual, shared, differing, total, done, closed } = model;
  const same = shared.filter((column) => column.uniform).length;
  // Not uniform: some program's requirement is particular, or the counts vary with no majority among them.
  const particular = shared.filter((column) => column.requirements.some((requirement) => requirement.differs)).length;
  const varied = shared.length - same - particular;
  const mixed = particular + varied;
  // One form for all of them reads as a plain clause; a mix is counted form by form.
  const forms =
    particular === shared.length
      ? "，有的项目另有要求"
      : varied === shared.length
        ? "，各项目要的份数不一样"
        : `：${[
            same > 0 && `${same} 项要求一样，准备一份就够`,
            particular > 0 && `${particular} 项有的项目另有要求`,
            varied > 0 && `${varied} 项份数不一样`,
          ]
            .filter(Boolean)
            .join("；")}`;
  const open = lines.length + unread.length + silent.length + manual.length;
  if (!open) return <>{closed ? `${closed} 个申请都已提交或已有结果，没有要备的材料。` : "还没有申请。"}</>;
  const waiting = named(unread);
  if (!lines.length) {
    // A page that lists nothing is said as that, and never as a program that asks for nothing.
    if (silent.length) {
      return (
        <>
          {unread.length > 0 && `${waiting}的官网要求还没提取。`}
          {named(silent)}的项目页没有列申请材料，要到官网核对。
        </>
      );
    }
    return <>{unread.length ? `${waiting}的官网要求还没提取，先用自己的清单记。` : "手动添加的申请没有学校库的材料清单，用自己的清单记。"}</>;
  }
  return (
    <>
      {lines.length === 1 ? (
        <>
          {lines[0].record.school}的官网要求有 <b>{total} 项</b>，已备好 {done} 项。
        </>
      ) : mixed === 0 ? (
        <>
          {lines.length} 个项目都要、要求也一样的材料有 <b>{shared.length} 项</b>
          {shared.length > 0 && "，准备一份就够"}；要求不一样的有 <b>{differing.length} 项</b>。按项目累计 {total} 项，已备好 {done} 项。
        </>
      ) : (
        <>
          {lines.length} 个项目都要的材料有 <b>{shared.length} 项</b>
          {forms}。
          {differing.length > 0 && (
            <>
              各项目不同的另有 <b>{differing.length} 项</b>。
            </>
          )}
          按项目累计 {total} 项，已备好 {done} 项。
        </>
      )}
      {unread.length > 0 && `${waiting}的官网要求还没提取。`}
      {silent.length > 0 && `${named(silent)}的项目页没有列申请材料，要到官网核对。`}
      {closed > 0 && `另有 ${closed} 个已提交或已有结果的申请没有列出。`}
    </>
  );
}

function Workspace() {
  const id = useSearchParams()?.get("record") || null;
  // A failed save or a draft belongs to the current project, even when only the query changes.
  return <MaterialView key={id} id={id} />;
}

function MaterialView({ id }: { id: string | null }) {
  const records = useApplicationRecords();
  const model = useMemo(() => (records.data ? materialsModel(records.data) : null), [records.data]);
  const { busy, problem, actions } = useMaterialEdits();
  const { select } = records;
  useEffect(() => {
    if (id) select(id);
  }, [id, select]);

  if (!model || !records.data) {
    return records.error ? (
      <Frame finding="没能读取你的申请。">
        <Notice error>{records.error}</Notice>
        <p>
          <button type="button" className="btn btn-secondary" onClick={records.reload}>
            重试
          </button>
        </p>
        {/* The uploaded files have their own read, and do not wait for the applications. */}
        <section className="block block-files" aria-label="上传的文件">
          <MaterialFiles />
        </section>
      </Frame>
    ) : (
      <Frame finding={<Bar width="16em" />}>
        <MaterialsBody />
      </Frame>
    );
  }

  if (id) {
    const record = records.data.find(other => other.id === id && activeRecord(other));
    return (
      <div className="focused-materials">
        <div className="page-head">
          <h1>申请材料</h1>
          <Link href="/materials" className="btn btn-secondary" onNavigate={() => select(null)}>全部材料</Link>
        </div>
        {records.error && <Notice error>{records.error}</Notice>}
        {record ? (
          <ProjectChecklist key={record.id} record={record} busy={busy} problem={problem} actions={actions} />
        ) : (
          <Notice>这项申请已不在准备中，或已被移除。<Link className="link" href="/applications">查看我的申请</Link></Notice>
        )}
      </div>
    );
  }

  const drawn = [...model.lines, ...model.unread, ...model.silent, ...model.manual];
  const open = drawn.length;
  // The rail also lists submitted applications, which this screen leaves out: one of those picked
  // must not dim every line here.
  const selected = records.selected && drawn.some((line) => line.record.id === records.selected) ? records.selected : null;

  return (
    <Frame finding={<Finding model={model} />}>
      {records.error && <Notice error>没能更新，下面是上次读到的内容：{records.error}</Notice>}
      {problem && <Notice error>{problem}</Notice>}
      {open > 0 ? (
        <MaterialsBoard model={model} selected={selected} actions={actions} busy={busy} />
      ) : (
        <section className="block" aria-labelledby="h-map">
          <div className="block-head">
            <h2 id="h-map">各项目要什么</h2>
          </div>
          <div className="map-empty">
            <p>
              <b>{model.closed ? "没有在准备的申请" : "先添加申请"}</b>
              每个在准备的申请是一条线，它的官网要什么材料，线就在哪里停。
            </p>
            <Link className="btn btn-primary" href="/applications?add=1">
              添加申请项目
            </Link>
            <Link className="btn btn-secondary" href="/schools">
              浏览学校库
            </Link>
          </div>
        </section>
      )}
      <section className="block block-files" aria-label="上传的文件">
        <MaterialFiles />
      </section>
    </Frame>
  );
}

/**
 * For a visitor: the map for a few catalogue programs, labelled as a demo, when the catalogue has read
 * enough of their pages. Otherwise the plain block: no requirement is ever drawn that was not collected.
 */
function SignedOut() {
  const { requireLogin } = useAuth();
  const { demo, demoMaterials, demoPending, selected } = useApplicationRecords();
  // A program the rail's demo list also shows takes the rail's colour.
  const model = useMemo(
    () => (demoMaterials ? materialsModel(demoMaterials, (demo ?? []).map((record) => record.id)) : null),
    [demo, demoMaterials],
  );
  if (demoPending) {
    return (
      <Frame finding={<Bar width="16em" />}>
        <MaterialsBody />
      </Frame>
    );
  }
  if (!model) {
    return (
      <Frame finding="登录后，每个申请要交的材料在这里画成一张线路图。">
        <section className="block" aria-labelledby="h-map">
          <div className="block-head">
            <h2 id="h-map">各项目要什么</h2>
          </div>
          <div className="map-empty">
            <p>
              <b>登录后查看你的材料</b>
            </p>
            <button type="button" className="btn btn-primary" onClick={() => void requireLogin()}>
              登录
            </button>
            <Link className="btn btn-secondary" href="/schools">
              浏览学校库
            </Link>
          </div>
        </section>
      </Frame>
    );
  }
  const picked = selected && model.lines.some((line) => line.record.id === selected) ? selected : null;
  return (
    <Frame demo finding={<Finding model={model} />}>
      <div className="demo-note" role="note">
        <p>这是演示：项目和材料要求来自学校库，都没有勾选。登录后这里是你自己的申请。</p>
        <button type="button" className="btn btn-primary" onClick={() => void requireLogin()}>
          登录
        </button>
      </div>
      <MaterialsBoard model={model} selected={picked} actions={null} onBlocked={() => void requireLogin()} />
    </Frame>
  );
}
