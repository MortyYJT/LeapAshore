// Characterisation tests for the roadmap builder.
//
// The builder shipped in T3 before any test existed. Every assertion passes an explicit `now` so the
// result is deterministic; the default argument would make these tests depend on the wall clock.

import { test } from "node:test";
import assert from "node:assert/strict";

import { buildRoadmap, intakeAnchor, PHASE_DEFS } from "./roadmap.ts";
import { timelineOf } from "./roadmap-timeline.ts";
import type { Profile, RoadmapDefinition } from "./types.ts";

const BASE: Profile = {
  educationLevel: "本科",
  schoolOrigin: "国内",
  schoolName: "北京邮电大学",
  domesticTier: "211",
  overseasBand: null,
  major: "软件工程",
  gpaScore: 82,
  gpaScale: 100,
  targetDegree: "授课型硕士",
  targetField: "计算机与数据",
  englishScore: "IELTS 6.5",
  annualBudgetCny: 300000,
  intake: "2027 S1",
};

const NOW = new Date("2026-10-05T00:00:00Z");
const build = (overrides: Partial<Profile> = {}, done: string[] = [], now = NOW) =>
  buildRoadmap({ ...BASE, ...overrides }, done, now);

test("parses the two Australian intake terms", () => {
  assert.equal(intakeAnchor("2027 S1")?.toISOString().slice(0, 10), "2027-02-15");
  assert.equal(intakeAnchor("2027 S2")?.toISOString().slice(0, 10), "2027-07-15");
});

// Spec application-roadmap: with no intake the page must not assume one. The old fallback dated every
// phase from a term the applicant never chose.
test("an intake that cannot be read has no anchor rather than an assumed term", () => {
  assert.equal(intakeAnchor("说不清"), null);
  assert.equal(intakeAnchor(""), null);
});

test("a profile without an intake yields undated phases that still carry their tasks", () => {
  const roadmap = build({ intake: "" });
  assert.equal(roadmap.anchorAt, null);
  assert.ok(roadmap.phases.length > 0);
  for (const phase of roadmap.phases) {
    assert.equal(phase.suggestedAt, null, phase.id);
    // An undated phase cannot be late, so nothing is marked overdue on a date that does not exist.
    assert.notEqual(phase.status, "overdue", phase.id);
    for (const task of phase.tasks) assert.equal(task.dueAt, null, task.materialId);
  }
  assert.ok(roadmap.phases.some((phase) => phase.tasks.length > 0));
});

test("produces the six defined phases in order", () => {
  const roadmap = build();
  assert.equal(roadmap.phases.length, 6);
  assert.deepEqual(
    roadmap.phases.map((p) => p.id),
    PHASE_DEFS.map((p) => p.id),
  );
});

test("counts backwards from the intake date", () => {
  const roadmap = build();
  assert.equal(roadmap.anchorAt, "2027-02-15");
  assert.equal(roadmap.phases[0].suggestedAt, "2026-03-22");
  assert.equal(roadmap.phases[5].suggestedAt, "2026-12-17");
});

test("marks phases whose suggested date has passed as overdue", () => {
  const roadmap = build();
  assert.deepEqual(
    roadmap.phases.map((p) => p.status),
    ["overdue", "overdue", "overdue", "overdue", "overdue", "pending"],
  );
});

test("marks every phase pending before the earliest suggested date", () => {
  const roadmap = build({}, [], new Date("2026-01-01T00:00:00Z"));
  assert.ok(roadmap.phases.every((p) => p.status === "pending"));
});

test("marks every phase overdue once the intake date has passed", () => {
  const roadmap = build({}, [], new Date("2027-03-01T00:00:00Z"));
  assert.ok(roadmap.phases.every((p) => p.status === "overdue"));
});

test("ships every date as a system suggestion, never as an official deadline", () => {
  const tasks = build().phases.flatMap((p) => p.tasks);
  assert.ok(tasks.length > 0);
  for (const task of tasks) {
    assert.equal(task.scheduleOrigin, "suggested");
  }
});

// The honesty rule from CLAUDE.md: the official deadline is left empty and rendered as pending
// verification rather than filled with an invented date.
test("leaves official deadlines empty", () => {
  const tasks = build().phases.flatMap((p) => p.tasks);
  for (const task of tasks) {
    assert.equal(task.deadlineSourceUrl, null);
  }
});

test("promotes a phase to completed only when every material is ticked", () => {
  const roadmap = build();
  const selection = roadmap.phases[0];
  const allIds = selection.tasks.map((t) => t.materialId);

  const partial = build({}, allIds.slice(0, 1));
  assert.equal(partial.phases[0].status, "in_progress");

  const done = build({}, allIds);
  assert.equal(done.phases[0].status, "completed");
  assert.equal(timelineOf(done, NOW).phases[0].done, allIds.length);
});

test("counts 29 materials for the taught-master default", () => {
  const { phases } = timelineOf(build(), NOW);
  assert.equal(phases.reduce((sum, p) => sum + p.total, 0), 29);
  assert.ok(phases.every((p) => p.done === 0));
});

test("adds a research proposal and supervisor step for a research degree", () => {
  const ids = build({ targetDegree: "研究型硕士" })
    .phases.find((p) => p.id === "specialized")!
    .tasks.map((t) => t.materialId);
  assert.ok(ids.includes("spe-research"));
  assert.ok(!ids.includes("spe-portfolio"));
});

test("adds a portfolio for design and arts fields", () => {
  const ids = build({ targetField: "传媒艺术与音乐" })
    .phases.find((p) => p.id === "specialized")!
    .tasks.map((t) => t.materialId);
  assert.ok(ids.includes("spe-portfolio"));
  assert.ok(!ids.includes("spe-research"));
});

test("carries the intake term onto the roadmap", () => {
  assert.equal(build({ intake: "2028 S2" }).intake, "2028 S2");
  assert.equal(build({ intake: "2028 S2" }).anchorAt, "2028-07-15");
});

// The definition argument is what makes the phases the server's to change. These two tests pin the
// two halves of that: a definition that differs from the constants is what gets built, and a
// definition that is omitted still builds the constants — the offline path this task has to keep.
test("a served definition is what gets built, not the built-in constants", () => {
  const definition: RoadmapDefinition = {
    phases: [
      { id: "visa", title: "签证与行前", detail: "", offsetDays: 30 },
      { id: "selection", title: "锁定申请组合", detail: "确定申请哪些项目，并标出一个首选。", offsetDays: 330 },
    ],
    materials: {
      visa: [
        { id: "visa-gs-responses", label: "GS 问卷逐题作答", detail: "每题不超过 150 词。", appliesTo: "all" },
      ],
      selection: [
        { id: "sel-goal", label: "明确目标国家与方向", detail: "先锁定国家与专业大类。", appliesTo: "all" },
      ],
    },
  };
  const roadmap = buildRoadmap(BASE, [], NOW, definition);

  // Both the set and the order come from the definition: `visa` lands first because that is the order
  // it arrived in, and the visa phase is one the constants do not carry at all.
  assert.deepEqual(
    roadmap.phases.map((p) => p.id),
    ["visa", "selection"],
  );
  assert.equal(roadmap.phases[0].suggestedAt, "2027-01-16"); // 2027-02-15 minus 30 days
  assert.deepEqual(
    roadmap.phases[0].tasks.map((t) => t.materialId),
    ["visa-gs-responses"],
  );
  // The date arithmetic is still the client's: the definition carries an offset, never a date.
  assert.equal(roadmap.phases[1].suggestedAt, "2026-03-22");
});

test("omitting the definition still builds the built-in copy", () => {
  // The fallback path, asserted on both halves: the constants' six phases, and a phase the served
  // definition has that the constants do not, absent rather than rendered empty.
  const roadmap = buildRoadmap(BASE, [], NOW, undefined);
  assert.deepEqual(
    roadmap.phases.map((p) => p.id),
    PHASE_DEFS.map((p) => p.id),
  );
  assert.ok(!roadmap.phases.some((p) => p.id === "visa"));
});

// A phase the definition lists but supplies no materials for is an empty phase, not a crash. The
// server can add a phase before its materials are written, and the roadmap has to render what it has.
test("a phase with no materials in the definition renders as an empty phase", () => {
  const roadmap = buildRoadmap(BASE, [], NOW, {
    phases: [{ id: "visa", title: "签证与行前", detail: "", offsetDays: 30 }],
    materials: {},
  });
  assert.equal(roadmap.phases.length, 1);
  assert.deepEqual(roadmap.phases[0].tasks, []);
  assert.equal(roadmap.phases[0].status, "pending");
});
