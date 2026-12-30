import { test } from "node:test";
import assert from "node:assert/strict";

import type { ApplicationRecord } from "./application-records.ts";
import {
  LINE_COLOURS,
  assignLines,
  dateLabel,
  daysUntil,
  lineCode,
  actionTitle,
  agentActions,
  nextSentence,
  overviewOf,
  whoOf,
} from "./overview.ts";

const TODAY = "2026-11-20";

function record(id: string, fields: Partial<ApplicationRecord> = {}): ApplicationRecord {
  return {
    id,
    programId: null,
    school: `学校 ${id}`,
    name: "MSc",
    round: null,
    status: "applying",
    deadline: null,
    sourceUrl: null,
    checkedAt: null,
    deadlineOrigin: null,
    materialsReady: false,
    materialNotes: "",
    materials: [],
    materialsExtracted: false,
    customMaterials: [],
    materialsDone: 0,
    materialsTotal: 0,
    version: "v1",
    ...fields,
  };
}

test("daysUntil counts calendar days and is negative once the date has passed", () => {
  assert.equal(daysUntil("2026-11-20", TODAY), 0);
  assert.equal(daysUntil("2026-12-15", TODAY), 25);
  assert.equal(daysUntil("2026-11-19", TODAY), -1);
  // A timestamp is read by its date.
  assert.equal(daysUntil("2026-12-15T00:00:00Z", TODAY), 25);
});

test("lineCode gives a listed school the short name Chinese applicants use", () => {
  assert.equal(lineCode("墨尔本大学"), "墨大");
  assert.equal(lineCode("香港大學"), "港大");
  assert.equal(lineCode("香港大学"), "港大");
  assert.equal(lineCode("香港科技大学"), "港科大");
  assert.equal(lineCode("澳門科技大學"), "澳科大");
  assert.equal(lineCode("麻省理工学院"), "麻省理工");
  assert.equal(lineCode("伦敦大学学院"), "UCL");
  assert.equal(lineCode("杜伦大学"), "杜伦");
  // The English name of a listed school gives the same code.
  assert.equal(lineCode("The University of Hong Kong"), "港大");
  assert.equal(lineCode("Massachusetts Institute of Technology (MIT)"), "麻省理工");
  assert.equal(lineCode("Durham University"), "杜伦");
  assert.equal(lineCode("University College London"), "UCL");
  assert.equal(lineCode("King's College London"), "KCL");
});

test("lineCode takes an unlisted Chinese name's stem, at most three characters", () => {
  assert.equal(lineCode("麦考瑞大学"), "麦考瑞");
  assert.equal(lineCode("澳門理工大學"), "澳門理");
  assert.equal(lineCode("新加坡科技设计大学"), "新加坡");
  assert.equal(lineCode("纽卡斯尔大学（澳大利亚）"), "纽卡斯");
  // A name that is only the suffix keeps its own characters.
  assert.equal(lineCode("大学"), "大学");
});

test("lineCode reads an unlisted Latin name's own abbreviation or its initials", () => {
  assert.equal(lineCode("Hamad Bin Khalifa University (HBKU)"), "HBKU");
  assert.equal(lineCode("Universiti Teknologi PETRONAS"), "UTP");
  assert.equal(lineCode("Macquarie University"), "MU");
  assert.equal(lineCode("Stanford"), "STA");
  // An apostrophe is part of its word.
  assert.equal(lineCode("Queen’s University Belfast"), "QUB");
  assert.equal(lineCode("Taylor's University"), "TU");
  assert.equal(lineCode("  "), "?");
});

test("assignLines gives each application its own colour while colours last", () => {
  const ids = ["catalog:a", "catalog:b", "p-1", "p-2", "p-3"];
  const lines = assignLines(ids);
  assert.equal(new Set(lines.values()).size, 5);
  // Up to five applications stay on the five original line colours.
  for (const colour of lines.values()) assert.ok(LINE_COLOURS.indexOf(colour) < 5, colour);
});

test("assignLines depends on the set of ids only, not on the order they arrive in", () => {
  const ids = Array.from({ length: 7 }, (_, i) => `record-${i}`);
  const forward = assignLines(ids);
  const backward = assignLines([...ids].reverse());
  for (const id of ids) assert.equal(forward.get(id), backward.get(id));
  assert.equal(new Set(forward.values()).size, 7);
});

test("assignLines reuses colours evenly once there are more applications than colours", () => {
  const ids = Array.from({ length: 19 }, (_, i) => `r${i}`);
  const counts = new Map<string, number>();
  for (const colour of assignLines(ids).values()) counts.set(colour, (counts.get(colour) ?? 0) + 1);
  assert.equal(counts.size, LINE_COLOURS.length);
  assert.ok(Math.max(...counts.values()) - Math.min(...counts.values()) <= 1, JSON.stringify([...counts]));
});

test("dateLabel adds the year only when the date is far enough to be ambiguous", () => {
  assert.equal(dateLabel("2026-12-15", TODAY), "12/15");
  assert.equal(dateLabel("2027-10-15", TODAY), "10/15");
  assert.equal(dateLabel("2027-12-15", TODAY), "2027/12/15");
  assert.equal(dateLabel("2025-10-01", TODAY), "2025/10/01");
});

test("overviewOf orders rows: unknown dates, then by date, then submitted", () => {
  const model = overviewOf(
    [
      record("late", { deadline: "2027-03-31" }),
      record("sent", { deadline: "2026-12-01", status: "submitted" }),
      record("unknown"),
      record("soon", { deadline: "2026-11-30", status: "considering" }),
      record("offer", { status: "offered", deadline: "2026-10-01" }),
      record("dropped", { status: "excluded" }),
    ],
    TODAY,
  );
  assert.deepEqual(model.rows.map((row) => row.record.id), ["unknown", "soon", "late", "sent"]);
  assert.equal(model.closed, 2);
  assert.equal(model.total, 6);
  const soon = model.rows[1];
  assert.equal(soon.days, 10);
  assert.equal(soon.soon, true);
  assert.equal(model.rows[2].soon, false);
  // A submitted application is not counted down, however near its date is.
  assert.equal(model.rows[3].soon, false);
  assert.equal(model.rows[3].sent, true);
});

test("overviewOf keeps one linear scale from today to past the last deadline", () => {
  const model = overviewOf([record("a", { deadline: "2027-03-31" }), record("b", { deadline: "2026-12-15" })], TODAY);
  assert.equal(model.horizon, 131 + 5);
  const [a, b] = [model.rows.find((r) => r.record.id === "a")!, model.rows.find((r) => r.record.id === "b")!];
  assert.equal(a.position, 131 / 136);
  assert.equal(b.position, 25 / 136);
  assert.equal(model.soonPosition, 14 / 136);
  // One tick per month start inside the scale.
  assert.deepEqual(model.ticks.map((tick) => tick.date), ["2026-12-01", "2027-01-01", "2027-02-01", "2027-03-01", "2027-04-01"]);
  assert.equal(model.ticks[0].position, 11 / 136);
});

test("overviewOf never shortens the scale below 90 days and gives no position without a date", () => {
  const model = overviewOf([record("a", { deadline: "2026-11-25" }), record("b"), record("c", { deadline: "2026-11-01" })], TODAY);
  assert.equal(model.horizon, 95);
  assert.equal(model.rows.find((r) => r.record.id === "b")!.position, null);
  // A passed date has no length on an axis that starts today.
  const passed = model.rows.find((r) => r.record.id === "c")!;
  assert.equal(passed.days, -19);
  assert.equal(passed.position, null);
  assert.equal(passed.soon, false);
});

test("overviewOf stops the scale at two years; a later deadline runs off its end", () => {
  const model = overviewOf([record("far", { deadline: "9999-12-31" }), record("near", { deadline: "2026-12-15" })], TODAY);
  assert.equal(model.horizon, 730 + 5);
  const [near, far] = model.rows;
  assert.equal(near.position, 25 / 735);
  assert.equal(near.beyond, false);
  assert.equal(far.position, 1);
  assert.equal(far.beyond, true);
  // A long scale is ticked by quarter, and labelled less often still.
  assert.deepEqual(model.ticks.map((tick) => tick.date.slice(0, 7)), ["2027-01", "2027-04", "2027-07", "2027-10", "2028-01", "2028-04", "2028-07", "2028-10"]);
  assert.deepEqual(model.ticks.map((tick) => tick.label).filter(Boolean), ["27 年 7 月", "28 年 1 月", "7 月"]);
});

test("overviewOf reads a date it cannot parse as unknown", () => {
  const model = overviewOf([record("odd", { deadline: "not a date" })], TODAY);
  assert.equal(model.rows[0].days, null);
  assert.equal(model.rows[0].position, null);
  assert.equal(model.horizon, 95);
});

test("overviewOf labels months sparsely and names the year when the scale is about a year or longer", () => {
  const short = overviewOf([record("a", { deadline: "2027-03-31" })], TODAY);
  assert.deepEqual(short.ticks.map((tick) => tick.label), [null, "1 月", "2 月", "3 月", "4 月"]);
  const long = overviewOf([record("a", { deadline: "2028-02-01" })], TODAY);
  const labels = long.ticks.map((tick) => tick.label).filter(Boolean);
  // The first label and the first one of each later year carry the year; the others do not.
  assert.deepEqual(labels, ["27 年 4 月", "7 月", "10 月", "28 年 1 月"]);
  // A label with a year is wider, so labels on a long scale keep more distance.
  const labelled = long.ticks.filter((tick) => tick.label);
  for (let i = 1; i < labelled.length; i++) assert.ok(labelled[i].position - labelled[i - 1].position > 0.15);
});

test("overviewOf lists what to do next: unknown dates first, then the nearest, three at most", () => {
  const model = overviewOf(
    [
      record("ready", { deadline: "2027-01-15", materialsReady: true }),
      record("unknown"),
      record("lacking", { deadline: "2026-12-15" }),
      record("passed", { deadline: "2026-11-01" }),
      record("far", { deadline: "2027-06-01" }),
      record("sent", { status: "submitted", deadline: "2026-11-25" }),
    ],
    TODAY,
  );
  assert.deepEqual(
    model.next.map((action) => [action.row.record.id, action.kind]),
    [["unknown", "confirm"], ["passed", "passed"], ["lacking", "materials"]],
  );
  assert.equal(nextSentence(model.next[0]), "截止日期还没确认。");
  assert.equal(nextSentence(model.next[1]), "11 月 1 日的截止日期已过。");
  assert.equal(nextSentence(model.next[2]), "还有 25 天，材料还没备齐。");
});

test("nextSentence says when the materials are ready and when the date is today", () => {
  const model = overviewOf(
    [record("ready", { deadline: "2027-01-15", materialsReady: true }), record("today", { deadline: TODAY })],
    TODAY,
  );
  assert.deepEqual(model.next.map((action) => action.kind), ["materials", "submit"]);
  assert.equal(nextSentence(model.next[0]), "今天截止，材料还没备齐。");
  assert.equal(nextSentence(model.next[1]), "还有 56 天，材料已就绪，还没提交。");
});

test("nextSentence does not call a program ready when only the applicant's own lines are ticked", () => {
  const own = { materialsReady: true, materialsDone: 2, materialsTotal: 2, deadline: "2027-01-15" };
  const model = overviewOf(
    [
      // Not read for materials, and read with a page that lists no documents: the catalogue holds no requirement.
      record("unread", { ...own, programId: "p1", materialsExtracted: false }),
      record("silent", { ...own, programId: "p2", materialsExtracted: true, materials: [] }),
      // Added by hand: the applicant's list is the only list there is.
      record("manual", { ...own }),
    ],
    TODAY,
  );
  assert.deepEqual(model.next.map((action) => [action.row.record.id, nextSentence(action)]), [
    ["manual", "还有 56 天，材料已就绪，还没提交。"],
    ["silent", "还有 56 天，自列材料已勾完，还没提交。"],
    ["unread", "还有 56 天，自列材料已勾完，还没提交。"],
  ]);
});

test("overviewOf names the nearest open deadline and the applications without one", () => {
  const model = overviewOf(
    [
      record("a", { school: "甲大学", deadline: "2026-12-15" }),
      record("b", { school: "乙大学" }),
      record("c", { school: "丙大学", deadline: "2026-11-01" }),
      record("d", { school: "丁大学", deadline: "2026-11-22", status: "submitted" }),
    ],
    TODAY,
  );
  // Neither a passed date nor a submitted application is "the nearest deadline".
  assert.equal(model.nearest?.record.id, "a");
  assert.deepEqual(model.unknown.map((row) => row.record.id), ["b"]);
  assert.deepEqual(model.rows.filter((row) => !row.sent && row.days !== null).map((row) => row.record.id), ["c", "a"]);
  assert.equal(model.sentCount, 1);
});

test("overviewOf of no records is empty but still has a scale", () => {
  const model = overviewOf([], TODAY);
  assert.deepEqual(model.rows, []);
  assert.equal(model.horizon, 95);
  assert.equal(model.nearest, null);
  assert.equal(model.ticks.length, 3);
});

test("two applications at one school are told apart by the program; a school applied to once is its name alone", () => {
  const rows = overviewOf(
    [
      record("a", { school: "格拉斯哥大学", name: "Data Science MSc", deadline: "2026-12-01" }),
      record("b", { school: "格拉斯哥大学", name: "Data Analytics [MSc]", deadline: "2026-12-10" }),
      record("c", { school: "曼彻斯特大学", name: "Artificial Intelligence MSc", deadline: "2027-01-01" }),
      // A closed application at the same school is not on screen, so it does not make another one ambiguous.
      record("d", { school: "曼彻斯特大学", name: "Data Science MSc", status: "withdrawn" }),
      // Spacing and case do not make two schools different.
      record("e", { school: " 格拉斯哥大学", name: "Computing Science MSc", status: "submitted" }),
    ],
    TODAY,
  ).rows;
  const by = (id: string) => rows.find((row) => row.record.id === id)!;
  assert.deepEqual(["a", "b", "e"].map((id) => by(id).shared), [true, true, true]);
  assert.equal(by("c").shared, false);
  assert.equal(whoOf(by("a")), "格拉斯哥大学 Data Science MSc");
  assert.equal(whoOf(by("c")), "曼彻斯特大学");
  // The same program in two rounds: the round says which.
  const rounds = overviewOf(
    [record("r1", { school: "格拉斯哥大学", name: "Data Science MSc", round: "第一轮" }), record("r2", { school: "格拉斯哥大学", name: "Data Science MSc", round: "第二轮" })],
    TODAY,
  ).rows;
  assert.deepEqual(rounds.map(whoOf).sort(), ["格拉斯哥大学 Data Science MSc · 第一轮", "格拉斯哥大学 Data Science MSc · 第二轮"]);
});

test("a deadline still in reach stays actionable even when the axis starts with several unknown and passed dates", () => {
  const model = overviewOf([
    record("unknown1"), record("unknown2"), record("unknown3"),
    record("expired", { deadline: "2026-11-19" }),
    record("sent", { deadline: TODAY, status: "submitted" }),
    record("closed", { deadline: TODAY, status: "withdrawn" }),
    record("last", { deadline: "2026-12-04" }),
    record("ready", { deadline: "2026-11-21", materialsReady: true }),
    record("now", { deadline: TODAY }),
  ], TODAY);
  assert.deepEqual(model.next.map(({ row }) => row.record.id), ["now", "ready", "last"]);
  assert.deepEqual(model.unknown.map(row => row.record.id), ["unknown1", "unknown2", "unknown3"]);
  assert.equal(model.rows[0].record.id, "unknown1");
  assert.equal(model.nearest?.record.id, "now");
});

test("a next action names an unchecked item, flags revised wording and never implies a submission", () => {
  const action = (fields: Partial<ApplicationRecord>) =>
    actionTitle(overviewOf([record("r", { deadline: TODAY, ...fields })], TODAY).next[0]);
  const own = [{ id: "c-a", label: "简历", done: true }, { id: "c-b", label: "个人陈述", done: false }];
  const entry = { key: "r", type: "recommendation", count: 2, note: null, quote: "", sourceUrl: "", digest: "v", ready: false, changed: true };
  assert.equal(action({ customMaterials: own }), "核对个人陈述");
  assert.equal(action({ materials: [entry], customMaterials: own }), "重新核对推荐信 2 封");
  assert.equal(action({ materials: [{ ...entry, ready: true }], customMaterials: own }), "核对个人陈述");
  assert.equal(action({ materialsReady: true }), "确认提交状态");
  assert.equal(action({ programId: "p", materialsExtracted: false }), "核对官网要求");
  assert.equal(action({ deadline: null }), "确认截止日期");
  assert.equal(action({}), "列出申请材料");
});

test("the agent names the round and condenses repeated unknown dates while keeping the nearest urgent actions", () => {
  const missing = [record("u1"), record("u2"), record("u3")];
  assert.equal(agentActions(overviewOf(missing, TODAY)).length, 1);
  const list = agentActions(overviewOf([...missing,
    record("now", { deadline: TODAY, school: "同一所学校", round: "第一轮" }),
    record("next", { deadline: "2026-11-21", school: "同一所学校", round: "第二轮" }),
  ], TODAY));
  assert.deepEqual(list.map(({ id, time, detail }) => [id, time, detail]), [
    ["now", "今天截止", "同一所学校 · MSc · 第一轮"], ["next", "明天截止", "同一所学校 · MSc · 第二轮"],
  ]);
  assert.deepEqual(agentActions(overviewOf([record("sent", { status: "submitted" })], TODAY)), []);
});
