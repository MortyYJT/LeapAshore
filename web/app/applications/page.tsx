"use client";
import { beijingToday } from "@/lib/deadlines";
import Link from "next/link";
import { useEffect, useLayoutEffect, useRef, useState, type FormEvent } from "react";
import { RequireAccount } from "@/components/auth/AuthProvider";
import { ApplicationCards, ApplicationsBody } from "@/components/shell/RouteSkeleton";
import { useAddProgram } from "@/components/shell/AddProgram";
import { useApplicationRecords } from "@/components/shell/ApplicationRecords";
import { arrivalOf } from "@/lib/add-program";
import { Icon } from "@/components/shell/Icon";
import { ConflictNotice, Notice } from "@/components/ui";
import {
  activeRecord,
  differsFromForm,
  writeApplicationRecord,
  RECORD_STATUSES,
  deadlineLabel,
  type ApplicationRecord,
} from "@/lib/application-records";
import { MaterialChecklist } from "@/components/materials/MaterialChecklist";
import { materialsSummary, sameCustom, tickChanges, type CustomMaterial } from "@/lib/materials";
import { StaleVersionError, changedFields, newIdempotencyKey, resolveStaleField } from "@/lib/sync-conflict";
export default function ApplicationsPage() {
  return (
    <main className="page personal-applications">
      <h1>我的申请</h1>
      <RequireAccount what="你的申请" pending={<ApplicationsBody />}>
        <Applications />
      </RequireAccount>
    </main>
  );
}
function Applications() {
  // Shared with the rail and the overview, so a change saved here is what they show next.
  const records = useApplicationRecords();
  const [editor, setEditor] = useState<{ record: ApplicationRecord | null; key: number; open: boolean } | null>(null);
  const [filter, setFilter] = useState("all");
  const [deleting, setDeleting] = useState<string | null>(null);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const dialog = useRef<HTMLDialogElement>(null);
  function openEditor(record: ApplicationRecord | null) {
    setEditor((previous) => ({ record, key: (previous?.key ?? 0) + 1, open: true }));
  }

  function closeEditor(key: number) {
    setEditor((previous) => previous?.key === key ? { ...previous, open: false } : previous);
  }

  useEffect(() => {
    if (new URLSearchParams(location.search).has("add")) openEditor(null);
  }, []);

  // `?edit=<id>` (the overview's links) opens that record's form once the records are here. It is
  // read once: closing the form must not open it again.
  const editParam = useRef<string | null | undefined>(undefined);
  useEffect(() => {
    if (editParam.current === undefined) editParam.current = new URLSearchParams(location.search).get("edit");
    if (!editParam.current || !records.data) return;
    const record = records.data.find((r) => r.id === editParam.current);
    editParam.current = null;
    if (record) openEditor(record);
  }, [records.data]);

  // The record this visit was opened for (`?record=`, the add's 去看看 and 已加入 links): once it is
  // listed, the page scrolls to it and marks it. Read once from the address; 去看看 pressed while the
  // page is already open says it through `arrival` instead.
  const { arrival, arrive } = useAddProgram();
  const wanted = useRef<string | null | undefined>(undefined);
  const [arrived, setArrived] = useState<string | null>(null);
  useEffect(() => {
    if (wanted.current === undefined) wanted.current = arrivalOf(location.search);
    const id = arrival ?? wanted.current;
    if (!id || !records.data?.some((r) => r.id === id)) return;
    wanted.current = null;
    if (arrival) arrive(null);
    setFilter("all");
    setArrived(id);
  }, [records.data, arrival, arrive]);
  useLayoutEffect(() => {
    if (!arrived) return;
    const card = document.querySelector<HTMLElement>(`[data-record="${CSS.escape(arrived)}"]`);
    if (!card) return;
    const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
    card.scrollIntoView({ block: "center", behavior: reduced ? "auto" : "smooth" });
    card.focus({ preventScroll: true });
  }, [arrived]);

  useEffect(() => {
    if (editor?.open) dialog.current?.showModal();
    else dialog.current?.close();
  }, [editor?.open, editor?.key]);
  async function remove(record: ApplicationRecord) {
    setBusy(true);
    setError("");
    try {
      await writeApplicationRecord(record.id, undefined, { baseVersion: record.version });
      setDeleting(null);
      records.reload();
    } catch (e) {
      if (e instanceof StaleVersionError) {
        // The record was edited on another device after this list was read. Nothing was removed; the
        // list is read again so the applicant sees that edit before deciding to remove it.
        setDeleting(null);
        records.reload();
        setError("这条申请已在其他设备上修改，没有移除。列表已更新，确认后可以再次移除。");
      } else setError(e instanceof Error ? e.message : "删除失败");
    } finally {
      setBusy(false);
    }
  }
  const rows = (records.data ?? [])
    .filter((r) => filter === "all" || r.status === filter)
    // Records of the same date keep one order whatever order a read served them in, so the card
    // scrolled to on arrival stays where it is when the list is read again.
    .sort((a, b) => (a.deadline ?? "9999").localeCompare(b.deadline ?? "9999") || a.id.localeCompare(b.id));
  return (
    <>
      <div className="application-toolbar section">
        <div className="toolbar">
          <button className="btn btn-primary" onClick={() => openEditor(null)}>
            添加申请项目
          </button>
          <Link className="btn btn-secondary" href="/portfolio">
            管理选校组合
          </Link>
        </div>
        <select
          className="select"
          style={{ width: 140 }}
          aria-label="筛选申请状态"
          value={filter}
          onChange={(e) => setFilter(e.target.value)}
        >
          <option value="all">全部状态</option>
          {RECORD_STATUSES.map(([value, label]) => (
            <option key={value} value={value}>
              {label}
            </option>
          ))}
        </select>
      </div>
      {error && <Notice error>{error}</Notice>}
      {records.error && <Notice error>{records.error}</Notice>}
      {records.loading && !records.data ? (
        <ApplicationCards />
      ) : (
        <div className="application-list section">
          {rows.length === 0 ? (
            <section className="panel panel-pad">
              <h2>
                {records.data?.length
                  ? "当前筛选下没有申请"
                  : "从第一份申请开始"}
              </h2>
              {records.data?.length ? (
                <button className="btn btn-text" type="button" onClick={() => setFilter("all")}>显示全部申请</button>
              ) : (
                <Link className="link" href="/schools">浏览学校和项目</Link>
              )}
            </section>
          ) : (
            rows.map((record) => (
              <article
                className={`panel application-card${arrived === record.id ? " is-arrived" : ""}`}
                key={record.id}
                data-record={record.id}
                tabIndex={arrived === record.id ? -1 : undefined}
              >
                <div className="application-card-heading">
                  <div>
                    <div className="small muted">
                      {record.school}
                      {record.round ? ` · ${record.round}` : ""}
                    </div>
                    <h2>{record.name}</h2>
                  </div>
                  <StatusPicker record={record} />
                </div>
                <div className="application-card-details">
                  <div>
                    <div>{deadlineLabel(record)}</div>
                    <div className="small muted">
                      {record.checkedAt
                        ? `已自行核对 · ${beijingToday(new Date(record.checkedAt))}`
                        : record.deadlineOrigin === "collected"
                          ? "学校库采集 · 请复核"
                          : "待自行核对"}
                      {record.sourceUrl && (
                        <>
                          {" "}
                          ·{" "}
                          <a
                            href={record.sourceUrl}
                            target="_blank"
                            rel="noreferrer"
                          >
                            查看来源
                          </a>
                        </>
                      )}
                    </div>
                  </div>
                  <span className="muted">{materialsSummary(record)}</span>
                </div>
                {record.materialNotes && (
                  <p className="application-notes muted">
                    {record.materialNotes}
                  </p>
                )}
                <div className="application-card-actions">
                  <button
                    className="btn btn-secondary btn-small"
                    onClick={() => openEditor(record)}
                  >
                    编辑申请
                  </button>
                  {record.programId && (
                    <Link
                      className="btn btn-text btn-small"
                      href={`/programs/${encodeURIComponent(record.programId)}`}
                    >
                      项目详情
                    </Link>
                  )}
                  {activeRecord(record) && (
                    <Link className="btn btn-text btn-small" href={`/materials?record=${encodeURIComponent(record.id)}`}>
                      材料清单
                    </Link>
                  )}
                  {deleting === record.id ? (
                    <>
                      <button
                        disabled={busy}
                        className="btn btn-text btn-small negative"
                        onClick={() => void remove(record)}
                      >
                        确认移除
                      </button>
                      <button
                        className="btn btn-text btn-small"
                        onClick={() => setDeleting(null)}
                      >
                        取消
                      </button>
                    </>
                  ) : (
                    <button
                      className="btn btn-text btn-small muted"
                      onClick={() => setDeleting(record.id)}
                    >
                      移除
                    </button>
                  )}
                </div>
              </article>
            ))
          )}
        </div>
      )}
      <dialog
        ref={dialog}
        className="dialog application-dialog"
        aria-labelledby="application-dialog-title"
        onCancel={() => editor && closeEditor(editor.key)}
      >
        {editor && (
          <ApplicationForm
            key={editor.key}
            record={editor.record}
            onClose={() => closeEditor(editor.key)}
            onSaved={() => {
              closeEditor(editor.key);
              records.reload();
            }}
          />
        )}
      </dialog>
    </>
  );
}
function statusLabel(status: string): string {
  return RECORD_STATUSES.find(([value]) => value === status)?.[1] ?? status;
}

/**
 * The card's status, changed in place: the field an applicant changes most (考虑中 → 准备中 → 已提交 →
 * the result) no longer needs the whole form. Only the status is sent, on the card's version; a refusal
 * because the record changed elsewhere is settled the way the overview's 标记为已提交 settles it.
 */
function StatusPicker({ record }: { record: ApplicationRecord }) {
  const records = useApplicationRecords();
  const [pending, setPending] = useState<string | null>(null);
  const [failed, setFailed] = useState("");
  const [conflict, setConflict] = useState<{ wanted: string; current: ApplicationRecord } | null>(null);

  function put(saved: ApplicationRecord) {
    records.change((list) => list.map((r) => (r.id === saved.id ? saved : r)));
  }

  async function choose(wanted: string, base: ApplicationRecord = record) {
    setPending(wanted);
    setFailed("");
    setConflict(null);
    try {
      const saved = await writeApplicationRecord(record.id, { status: wanted, baseVersion: base.version });
      if (saved) put(saved);
    } catch (error) {
      if (error instanceof StaleVersionError) {
        const current = error.current as ApplicationRecord;
        const answer = resolveStaleField(record.status, wanted, current.status);
        if (answer === "adopt") put(current);
        else if (answer === "retry") return await choose(wanted, current);
        else setConflict({ wanted, current });
      } else setFailed(error instanceof Error ? error.message : "保存失败");
    } finally {
      setPending(null);
    }
  }

  return (
    <div className="status-picker">
      <select
        className="select"
        aria-label={`申请状态：${record.school} ${record.name}`}
        value={pending ?? record.status}
        disabled={pending !== null}
        onChange={(event) => void choose(event.target.value)}
      >
        {RECORD_STATUSES.map(([value, label]) => (
          <option key={value} value={value}>
            {label}
          </option>
        ))}
      </select>
      {failed && <Notice error>状态没有保存：{failed}</Notice>}
      {conflict && (
        <ConflictNotice
          busy={pending !== null}
          onKeepMine={() => void choose(conflict.wanted, conflict.current)}
          onTakeTheirs={() => {
            setConflict(null);
            put(conflict.current);
          }}
        >
          这个申请已在其他设备上改为「{statusLabel(conflict.current.status)}」，这次没有改成「{statusLabel(conflict.wanted)}」。
        </ConflictNotice>
      )}
    </div>
  );
}

function ApplicationForm({
  record,
  onClose,
  onSaved,
}: {
  record: ApplicationRecord | null;
  onClose: () => void;
  onSaved: () => void;
}) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  // One key per form: saving a new application again after a failure must not create a second one.
  const createKey = useRef(newIdempotencyKey());
  // A save refused because the record changed on another device: this form's edit and the server's record.
  const [conflict, setConflict] = useState<{ payload: Record<string, unknown>; current: ApplicationRecord; message: string } | null>(null);
  // The checklist as this form shows it: ticks on the catalogue's materials by key, and the own lines.
  const [ticked, setTicked] = useState<Record<string, boolean>>({});
  const [custom, setCustom] = useState<CustomMaterial[]>(record?.customMaterials ?? []);
  async function save(payload: Record<string, unknown>, target: ApplicationRecord | null) {
    setBusy(true);
    setError("");
    try {
      await writeApplicationRecord(
        target?.id ?? null,
        target ? { ...payload, baseVersion: target.version } : payload,
        { idempotencyKey: createKey.current },
      );
      onSaved();
    } catch (e) {
      if (e instanceof StaleVersionError) {
        const current = e.current as ApplicationRecord;
        // The server already holds everything this form says (an earlier attempt landed, or the other
        // device made the same edit): there is nothing to choose, and the save is done.
        if (!differsFromForm(current, payload)) onSaved();
        else setConflict({ payload, current, message: e.message });
      } else setError(e instanceof Error ? e.message : "保存失败");
    } finally {
      setBusy(false);
    }
  }
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const ticks = tickChanges(record?.materials ?? [], ticked);
    const payload = {
      ...(!record?.programId
        ? { school: data.get("school"), name: data.get("name") }
        : {}),
      round: data.get("round") || null,
      status: data.get("status"),
      deadline: data.get("deadline") || null,
      sourceUrl: data.get("sourceUrl") || null,
      confirmDeadline: data.has("confirmDeadline"),
      materialNotes: data.get("materialNotes"),
      // Only what this form changed: ticks by key (with the wording each was ticked for), and the own
      // checklist when it differs. A new application always states its checklist, so a retried create
      // whose first attempt landed is compared with what this form says now, an emptied list included.
      ...(ticks ?? {}),
      ...(record && sameCustom(custom, record.customMaterials ?? []) ? {} : { customMaterials: custom }),
    };
    // After a refused save, saving the form again is the applicant's answer to the server's record.
    const target = conflict?.current ?? record;
    setConflict(null);
    await save(conflict ? editOf(payload) : payload, target);
  }
  // What this form changed on the record it was opened on. A confirmed deadline is confirmed as this
  // form shows it, so the three fields it covers travel with the confirmation.
  function editOf(payload: Record<string, unknown>): Record<string, unknown> {
    const confirmed = payload.confirmDeadline
      ? { round: payload.round, deadline: payload.deadline, sourceUrl: payload.sourceUrl }
      : {};
    const { materialTicks, materialBasis, customMaterials, ...fields } = payload;
    return {
      ...changedFields(fields, record),
      ...(materialTicks ? { materialTicks, materialBasis } : {}),
      ...(customMaterials ? { customMaterials } : {}),
      ...confirmed,
    };
  }
  return (
    <form onSubmit={(event) => void submit(event)}>
      <div className="panel-head">
        <h2 id="application-dialog-title">
          {record ? "编辑申请" : "添加申请项目"}
        </h2>
        <button
          type="button"
          className="icon-button"
          aria-label="关闭申请表单"
          onClick={onClose}
        >
          <Icon name="close" />
        </button>
      </div>
      <div className="application-form panel-pad">
        {!record?.programId ? (
          <>
            <label>
              学校名称
              <input
                className="input"
                name="school"
                required
                maxLength={200}
                defaultValue={record?.school}
              />
            </label>
            <label>
              项目名称
              <input
                className="input"
                name="name"
                required
                maxLength={300}
                defaultValue={record?.name}
              />
            </label>
          </>
        ) : (
          <p>
            {record.school} · {record.name}
          </p>
        )}
        <label>
          申请轮次
          <input
            className="input"
            name="round"
            maxLength={120}
            placeholder="例如：第一轮，或留空"
            defaultValue={record?.round ?? ""}
          />
        </label>
        <label>
          申请状态
          <select
            className="select"
            name="status"
            defaultValue={record?.status ?? "considering"}
          >
            {RECORD_STATUSES.map(([v, l]) => (
              <option value={v} key={v}>
                {l}
              </option>
            ))}
          </select>
        </label>
        <label>
          截止日期
          <input
            className="input"
            type="date"
            name="deadline"
            defaultValue={record?.deadline ?? ""}
          />
        </label>
        <label>
          日期来源链接
          <input
            className="input"
            name="sourceUrl"
            type="url"
            placeholder="https://…"
            maxLength={2000}
            defaultValue={record?.sourceUrl ?? ""}
          />
        </label>
        <label className="check-label">
          <input type="checkbox" name="confirmDeadline" />
          我已自行核对本轮截止日期与来源
        </label>
        <p className="small muted">
          日期或来源未知可以留空。修改日期、轮次或来源后，需要重新核对；这里的自查不会改变学校库的官方核验状态。
        </p>
        <fieldset className="material-fieldset">
          <legend>材料清单</legend>
          <MaterialChecklist
            materials={record?.materials ?? []}
            extracted={record?.materialsExtracted ?? false}
            catalog={Boolean(record?.programId)}
            pageUrl={record?.materialsPageUrl}
            unread={record?.materialsUnread}
            ticked={ticked}
            onTick={(key, ready) => setTicked((previous) => ({ ...previous, [key]: ready }))}
            custom={custom}
            onCustom={setCustom}
            disabled={busy}
          />
        </fieldset>
        <label>
          材料与准备备注
          <textarea
            className="input"
            name="materialNotes"
            maxLength={10000}
            rows={3}
            defaultValue={record?.materialNotes ?? ""}
          />
        </label>
        {error && <Notice error>{error}</Notice>}
        {conflict && (
          <ConflictNotice
            busy={busy}
            onKeepMine={() => void save(editOf(conflict.payload), conflict.current)}
            onTakeTheirs={onSaved}
          >
            {conflict.message}这次没有保存。保留我的修改只写入你在这里改过的内容。
            {serverDifferences(conflict.payload, conflict.current)}
          </ConflictNotice>
        )}
        <div className="toolbar">
          <button disabled={busy} className="btn btn-primary" type="submit">
            {busy ? "正在保存…" : "保存申请"}
          </button>
          <button
            disabled={busy}
            className="btn btn-secondary"
            type="button"
            onClick={onClose}
          >
            取消
          </button>
        </div>
      </div>
    </form>
  );
}

const FIELD_LABELS: [keyof ApplicationRecord, string][] = [
  ["school", "学校"],
  ["name", "项目"],
  ["round", "轮次"],
  ["status", "状态"],
  ["deadline", "截止日期"],
  ["sourceUrl", "来源链接"],
  ["materialNotes", "备注"],
];

/** The fields where the server's record differs from this form, with the server's value. */
function serverDifferences(payload: Record<string, unknown>, current: ApplicationRecord): string {
  const shown = (key: keyof ApplicationRecord, value: unknown) =>
    key === "status"
      ? (RECORD_STATUSES.find(([v]) => v === value)?.[1] ?? String(value))
      : typeof value === "boolean"
        ? value ? "是" : "否"
        : value ? String(value) : "空";
  const differing = FIELD_LABELS.filter(
    ([key]) => key in payload && (payload[key] ?? "") !== (current[key] ?? ""),
  ).map(([key, label]) => `${label}：${shown(key, current[key])}`);
  // The checklist is a list, not one value: say that it moved and how far along the server's copy is.
  if ("materialTicks" in payload || "customMaterials" in payload) {
    differing.push(`材料清单：已备好 ${current.materialsDone}/${current.materialsTotal} 项`);
  }
  return differing.length ? `服务器上的内容：${differing.join("；")}。` : "";
}
