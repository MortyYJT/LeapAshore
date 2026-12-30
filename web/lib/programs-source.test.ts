import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import {
  UNKNOWN, toApplicationRows, toPortfolioItems, toPortfolioProgram, toProgramLabel,
  toProgramRef, toProgramView, type ServedApplication, type ServedProgram,
} from "./programs-source.ts";
import type { PortfolioItem, Program } from "./types.ts";

// Use captured bodies as the independent contract for names and fields on both routes.
function capture<T>(file: string): T[] {
  const { response } = JSON.parse(readFileSync(new URL(file, import.meta.url), "utf8"));
  assert.ok(Array.isArray(response) && response.length > 0, file);
  return response;
}
const programs = capture<ServedProgram>("./programs-response.fixture.json");
const applications = capture<ServedApplication>("./applications-response.fixture.json");

test("the catalogue keeps its order, English names, requirements and source attribution", () => {
  const before = structuredClone(programs);
  const views: Program[] = programs.map(toProgramView);
  assert.deepEqual(views, programs.map(toProgramView));
  for (const [i, p] of programs.entries()) {
    assert.ok(p.name && p.nameEn && p.name !== p.nameEn, p.slug);
    assert.deepEqual(Object.keys(p.source).sort(), ["status", "title", "url"]);
    for (const key of ["minimum_mark", "english_requirement", "degree_level"]) assert.ok(!(key in p), key);
    assert.deepEqual(views[i], {
      slug: p.slug, name: p.nameEn, university: p.university, universityId: p.universityId,
      country: p.country, city: p.city, degreeLevel: p.degreeLevel, field: p.field, duration: p.duration,
      minimumMark: p.minimumMark, non211MinimumMark: p.non211MinimumMark,
      requiresCognate: p.requiresCognate, prerequisites: p.prerequisites,
      englishRequirement: p.englishRequirement, academicRequirement: p.academicRequirement,
      academicSourceUrl: p.academicSourceUrl, deadlines: p.deadlines, dataStatus: p.dataStatus,
      source: { ...p.source, id: p.slug, excerpt: "", verifiedAt: null },
    }, p.slug);
  }
  assert.deepEqual(programs, before);
});

test("tier choices and saved rows carry the same two fields and prefer the saved English label", () => {
  const before = structuredClone(programs);
  for (const p of programs) {
    const expected = { university: p.university, nameEn: p.nameEn };
    const choice = toPortfolioProgram(toProgramView(p));
    const [saved] = toPortfolioItems([{ ...applications[0], programId: p.slug, program: p }]);
    assert.deepEqual(choice, expected, p.slug);
    assert.deepEqual(saved.program, expected, p.slug);
    assert.equal(toProgramLabel(saved.program, "Another name"), p.nameEn, p.slug);
    assert.equal(toProgramLabel(choice), p.nameEn, p.slug);
  }
  assert.deepEqual(programs, before);
});

test("blank or absent English names use the catalogue, then the unknown marker", () => {
  assert.equal(UNKNOWN, "未知");
  for (const nameEn of [null, "", "  ", "\t", undefined]) {
    const raw = { ...programs[0], nameEn } as ServedProgram;
    if (nameEn === undefined) delete (raw as Partial<ServedProgram>).nameEn;
    const view = toProgramView(raw);
    assert.equal(view.name, null);
    assert.equal(toPortfolioProgram(view).nameEn, null);
    assert.equal(toProgramLabel(raw), null);
    assert.equal(toProgramLabel(raw, "MSc"), "MSc");
    assert.equal(toProgramLabel(raw, "  ") ?? UNKNOWN, "未知");
  }
  assert.deepEqual(toProgramRef({ university: "", nameEn: "" }), { university: null, nameEn: null });
  for (const program of [null, undefined]) {
    const [item] = toPortfolioItems([{ ...applications[0], program } as ServedApplication]);
    assert.equal(item.program, null);
    assert.equal(toProgramLabel(item.program), null);
    assert.equal(toProgramLabel(item.program, "MSc"), "MSc");
  }
});

test("thin and older catalogue rows stay selectable and leave absent values unknown", () => {
  const source = programs[0];
  const nullable = ["city", "degreeLevel", "field", "duration", "englishRequirement",
    "academicRequirement", "academicSourceUrl", "universityId", "country"] as const;
  for (const key of nullable) {
    for (const value of [null, "", undefined]) {
      const view = toProgramView({ ...source, [key]: value });
      assert.equal(view[key], null, key);
      assert.equal(view.slug, source.slug);
    }
  }
  const view = toProgramView({ ...source, minimumMark: null, non211MinimumMark: null, deadlines: undefined });
  assert.equal(view.minimumMark, null);
  assert.equal(view.non211MinimumMark, null);
  assert.deepEqual(view.deadlines, []);
  const sparse: Program = { ...view, name: null, city: null, degreeLevel: null, field: null, duration: null, englishRequirement: null };
  // @ts-expect-error The institution, unlike its location, must be present.
  const invalid: Program = { ...sparse, university: null };
  assert.equal(invalid.slug, source.slug);
});

test("an incomplete identity or citation prevents rendering", () => {
  const p = programs[0];
  assert.throws(() => toProgramView({ ...p, slug: "" }), /条目缺少 slug/);
  assert.throws(() => toProgramView({ ...p, university: "" }), /条目缺少 university/);
  assert.throws(() => toProgramView({ ...p, source: { ...p.source, url: "" } }), /条目缺少 source\.url/);
  assert.throws(() => toProgramView({ ...p, source: { ...p.source, title: "" } }), /条目缺少 source\.title/);
});

test("unrecognised data and source statuses never imply verification", () => {
  const p = programs[0];
  for (const status of ["已核验", "机器核对", "部分核验", ""]) {
    const view = toProgramView({ ...p, dataStatus: status, source: { ...p.source, status } });
    const expected = status === "已核验" || status === "机器核对" ? status : "待核验";
    assert.equal(view.dataStatus, expected);
    assert.equal(view.source.status, expected);
  }
});

test("served applications retain their flags, status, identity and program in order", () => {
  const items: PortfolioItem[] = toPortfolioItems(applications);
  assert.equal(items.length, applications.length);
  for (const [i, row] of applications.entries()) {
    assert.deepEqual(Object.keys(row).sort(), [
      "createdAt", "deadlineSourceUrl", "id", "isPrimary", "needsReview", "officialDeadline",
      "origin", "program", "programId", "status", "tier", "updatedAt",
    ], row.id);
    const p = row.program;
    assert.ok(p && p.nameEn !== p.name, row.id);
    assert.deepEqual(Object.keys(p).sort(), ["city", "dataStatus", "degreeLevel", "name", "nameEn", "slug", "university"]);
    assert.deepEqual(items[i], {
      programSlug: row.programId, rowId: row.id, version: row.version, tier: row.tier,
      confirmed: true, status: row.status, isPrimary: row.isPrimary, needsReview: row.needsReview,
      officialDeadline: row.officialDeadline, deadlineSourceUrl: row.deadlineSourceUrl, collectedDeadlines: [],
      program: { university: p.university, nameEn: p.nameEn },
    }, row.id);
    assert.equal(toProgramLabel(items[i].program), p.nameEn);
  }
});

test("editing round-trips all known statuses and keeps the base version and both deadline sources", () => {
  const deadlines = [{ label: "Term 1", date: "2026-11-30", sourceUrl: "https://example.edu/dates" }];
  const row = {
    ...applications[0], tier: "保", needsReview: true, isPrimary: true, version: 3,
    officialDeadline: "2026-11-24", deadlineSourceUrl: "https://example.edu/special",
    program: { ...applications[0].program!, deadlines },
  };
  for (const status of ["considering", "applying", "submitted", "offered", "rejected", "excluded", "waitlisted"]) {
    const [item] = toPortfolioItems([{ ...row, status }]);
    assert.equal(item.version, 3);
    assert.equal(item.officialDeadline, row.officialDeadline);
    assert.equal(item.deadlineSourceUrl, row.deadlineSourceUrl);
    assert.deepEqual(item.collectedDeadlines, deadlines);
    assert.deepEqual(toApplicationRows([item]), [{
      programId: row.programId, tier: "保", isPrimary: true, needsReview: true,
      status: status === "waitlisted" ? "considering" : status,
    }]);
  }
});

test("PUT only sends writable fields, including defaults and an explicitly empty selection", () => {
  assert.deepEqual(toApplicationRows([
    { programSlug: "first", tier: "冲", confirmed: true, needsReview: false, isPrimary: true },
    { programSlug: "other", tier: "保", confirmed: true },
  ]), [
    { programId: "first", tier: "冲", status: "considering", isPrimary: true, needsReview: false },
    { programId: "other", tier: "保", status: "considering", isPrimary: false, needsReview: false },
  ]);
  assert.deepEqual(toApplicationRows([]), []);
  assert.deepEqual(toPortfolioItems([]), []);
});
