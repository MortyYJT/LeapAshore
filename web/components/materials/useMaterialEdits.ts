"use client";

import { useRef, useState } from "react";

import { useApplicationRecords } from "@/components/shell/ApplicationRecords";
import { writeApplicationRecord, type ApplicationRecord } from "@/lib/application-records";
import { StaleVersionError } from "@/lib/sync-conflict";

import type { MaterialsActions } from "./MaterialsBoard";

/** Both the cross-program board and one project's checklist use the same versioned writes. */
export function useMaterialEdits() {
  const records = useApplicationRecords();
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const latest = useRef<ApplicationRecord[] | null>(null);
  const queue = useRef<Promise<unknown>>(Promise.resolve());
  const savedVersions = useRef(new Map<string, string>());
  const pending = useRef(0);

  // Saves run one after another, whatever started them: ticking a shared material sends one save per
  // program, and each is based on the version the save before it returned.
  latest.current = records.data;
  function save(record: ApplicationRecord, payload: Record<string, unknown>): Promise<boolean> {
    pending.current += 1;
    setBusy(true);
    setProblem(null);
    const run = queue.current.then(async () => {
      try {
        const stored = latest.current?.find((other) => other.id === record.id) ?? record;
        // Only advance a queued edit onto a version that this queue wrote. A refresh or a 409
        // can bring in a second device's checklist, which an older whole-list edit must never replace.
        const baseVersion = savedVersions.current.get(record.id) === stored.version ? stored.version : record.version;
        const saved = await writeApplicationRecord(record.id, { ...payload, baseVersion });
        if (saved && latest.current) {
          savedVersions.current.set(saved.id, saved.version);
          latest.current = latest.current.map((other) => (other.id === saved.id ? saved : other));
          records.change(rows => rows.map(other => other.id === saved.id ? saved : other));
        }
        return Boolean(saved);
      } catch (error) {
        savedVersions.current.delete(record.id);
        if (error instanceof StaleVersionError) {
          // Changed on another device, or the catalogue's requirement was imported again: nothing was
          // written. Display the stored record now. Pending edits keep their original base until the
          // applicant checks the new state and makes a fresh edit.
          const stored = error.current as ApplicationRecord | null;
          if (stored && latest.current) {
            latest.current = latest.current.map((other) => (other.id === stored.id ? stored : other));
            records.change(rows => rows.map(other => other.id === stored.id ? stored : other));
          } else records.reload();
          setProblem("这条申请在别处改过，或者官网的要求更新了，这次的改动没有保存。页面已经换成最新的内容，请再做一次。");
        } else {
          // Refused for another reason (the catalogue dropped the entry, the network): read again, so
          // the page does not keep showing what the server would refuse.
          records.reload();
          setProblem(error instanceof Error ? error.message : "没有保存，请稍后再试。");
        }
        return false;
      } finally {
        pending.current -= 1;
        if (!pending.current) {
          savedVersions.current.clear();
          setBusy(false);
        }
      }
    });
    queue.current = run;
    return run;
  }
  const actions: MaterialsActions = {
    tick: async (record, entries, ready) => {
      await save(record, {
        materialTicks: Object.fromEntries(entries.map((entry) => [entry.key, ready])),
        ...(ready ? { materialBasis: Object.fromEntries(entries.map((entry) => [entry.key, entry.digest])) } : {}),
      });
    },
    custom: (record, next) => save(record, { customMaterials: next }),
  };
  return { busy, problem, actions };
}
